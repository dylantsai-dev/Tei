import CoreGraphics
import Foundation

/// 长截屏单帧匹配结果。
public enum ScrollMatchResult: Sendable, Equatable {
    /// 处于有效重叠范围内（静止、向上回滚或回滚后仍在已截高度内），应清除任何「滚动过快」提示。
    case noChange
    /// 向下推进突破历史最大高度，产出需要追加的增量像素与固定头尾信息。
    case matched(ScrollStitchDecision)
    /// 与最近可靠锚点完全无重叠（确实滚得太快越过了一整屏）。
    case noOverlap
}

/// 社区实践级三列截尾均值双向长截屏拼接引擎（无第三方依赖、零 Vision 内存开销）：
/// 1. 水平下采样至最多 96 列并拆分为左/中/右 3 列（避开右侧滚动条），仅让高对比度内容行参与匹配，
///    彻底消除纯白/暗黑大背景带来的误判；
/// 2. 误差统计采用「丢弃最差 1/3 行」的截尾均值 + 3 列加权多数投票，天然抗固定顶/底栏、浮动按钮与固定侧边栏；
/// 3. 统一在 `[-85% H, +85% H]` 范围做全向位移估计，配合 `currentPosition` / `maxReachedPosition` 实现无缝回滚与断链恢复。
public final class ScrollImageStitcher: @unchecked Sendable {
    public struct RowSummary: Sendable {
        let mean: Double
        let weightedMean: Double
        let contrast: Int
    }

    public struct Signature: Sendable {
        public let width: Int
        public let height: Int
        let pixels: [UInt8]         // row-major，row 0 为图像顶部
        let rowSummaries: [RowSummary] // height * 3，按 (y * 3 + col) 索引
        let rowEnergy: [Float]      // 每行边缘梯度能量，用于固定顶/底栏剥离
    }

    private let scaleFactor: CGFloat
    private var previousSignature: Signature?
    private var currentPosition: Int = 0
    private var maxReachedPosition: Int = 0
    private var lockedStickyTop: Int?
    private var lockedStickyBottom: Int?

    public init(scaleFactor: CGFloat = 2.0) {
        self.scaleFactor = max(1.0, scaleFactor)
    }

    /// 注入首帧并重置双向位置追踪与固定头尾锁定状态。
    public func seed(with image: CGImage) {
        previousSignature = Self.makeSignature(from: image, scaleFactor: scaleFactor)
        currentPosition = 0
        maxReachedPosition = 0
        lockedStickyTop = nil
        lockedStickyBottom = nil
    }

    /// 将新一帧与最近可靠锚点做全向位移估计；有效匹配时始终推进双向游标，仅在突破历史最大高度时输出追加指令。
    public func match(next image: CGImage) -> ScrollMatchResult {
        guard let curr = Self.makeSignature(from: image, scaleFactor: scaleFactor) else {
            return .noOverlap
        }
        guard let prev = previousSignature,
              prev.width == curr.width,
              prev.height == curr.height,
              curr.height >= 24
        else {
            previousSignature = curr
            currentPosition = 0
            maxReachedPosition = 0
            return .noChange
        }

        // 1. 极速完全相同帧短路
        if prev.pixels == curr.pixels {
            return .noChange
        }

        // 2. 三列截尾均值全向位移估计（-85% H ... +85% H）
        guard let estimated = estimateVerticalOffset(current: curr, previous: prev) else {
            // 保留 previousSignature 锚点，便于用户回滚回 ±85% H 范围后瞬间重新锁定恢复
            return .noOverlap
        }

        let dy = estimated.offset
        let minStep = max(2, Int(scaleFactor.rounded()))

        // 原地微抖 / 仅光标或动画变化（|dy| < minStep）：不移动游标，直接清除过快提示
        if abs(dy) < minStep {
            return .noChange
        }

        // 无论向上回滚还是向下推进，只要匹配成功就更新实时游标与锚点，确保用户自由往返滚动永不丢锁
        let nextPosition = currentPosition + dy
        let growth = nextPosition - maxReachedPosition
        currentPosition = nextPosition

        if growth <= 0 {
            previousSignature = curr
            return .noChange
        }

        // 3. 突破历史最大高度：检测固定顶/底栏并输出精确增量
        let detectedTop = detectStickyTop(prev: prev, curr: curr)
        let detectedBottom = detectStickyBottom(prev: prev, curr: curr)
        let stickyTop = min(lockedStickyTop ?? detectedTop, detectedTop)
        let stickyBottom = min(lockedStickyBottom ?? detectedBottom, detectedBottom)

        if dy >= 8 {
            if lockedStickyTop == nil {
                lockedStickyTop = stickyTop
            }
            if lockedStickyBottom == nil {
                lockedStickyBottom = stickyBottom
            }
        }

        maxReachedPosition = nextPosition
        previousSignature = curr

        let confidence = max(0.0, min(1.0, 1.0 - estimated.error / 25.0))
        return .matched(
            ScrollStitchDecision(
                deltaPixels: growth,
                stickyTopPixels: stickyTop,
                stickyBottomPixels: stickyBottom,
                confidence: confidence
            )
        )
    }

    // MARK: - Three-Column Trimmed-Mean Estimator

    private struct EstimatedOffset {
        let offset: Int     // >0 表示向下滚动（画面上移），<0 表示向上回滚，0 表示静止
        let error: Double
    }

    private func estimateVerticalOffset(current: Signature, previous: Signature) -> EstimatedOffset? {
        let height = current.height
        let maxOffset = Int(Double(height) * 0.85)
        guard maxOffset >= 4 else { return nil }

        let weights = columnWeights(current: current, previous: previous)
        let totalWeight = weights.reduce(0, +)
        guard totalWeight > 0 else {
            // 画面完全无纹理（如纯白页）时，检查是否原地静止
            let zeroErr = rawFrameMAD(current, previous)
            return zeroErr <= 4.0 ? EstimatedOffset(offset: 0, error: zeroErr) : nil
        }

        // 阶段一：全范围粗搜（常规高度步长 1px，高分 Retina 大框步长 2px，单帧耗时 < 2ms）
        let coarseStep = height > 900 ? 2 : 1
        var coarseResults: [(offset: Int, errors: [Double])] = []
        coarseResults.reserveCapacity((maxOffset * 2) / coarseStep + 3)

        var off = -maxOffset
        while off <= maxOffset {
            let errs = columnErrors(current: current, previous: previous, offset: off, coarse: true)
            coarseResults.append((off, errs))
            off += coarseStep
        }

        // 每列取误差最小的 Top-4 粗候选并在 ±3px 内展开，且始终强制纳入 offset = 0 作为静止基线
        var candidateSet: Set<Int> = [0]
        for col in 0..<3 where weights[col] > 0 {
            let topForCol = coarseResults
                .filter { $0.errors[col].isFinite }
                .sorted { $0.errors[col] < $1.errors[col] }
                .prefix(4)
            for item in topForCol {
                let lo = max(-maxOffset, item.offset - 3)
                let hi = min(maxOffset, item.offset + 3)
                candidateSet.formUnion(lo...hi)
            }
        }

        // 阶段二：在候选位移上做精确灰度像素截尾均值校验
        let checked: [(offset: Int, errors: [Double])] = candidateSet.map { candidate in
            (candidate, columnErrors(current: current, previous: previous, offset: candidate, coarse: false))
        }

        let minima: [Double] = (0..<3).map { col in
            checked.map { $0.errors[col] }.min() ?? .infinity
        }

        // 容忍 macOS 亚像素字体抗锯齿与轻度 SCStream 采样色差（正常区 6.0，极窄重叠区收紧至 4.5 防止周期排版误匹配）
        let maxPixelError = 6.0
        let requiredWeight = totalWeight / 2
        let reliableCols = (0..<3).filter { weights[$0] > 0 && minima[$0] <= maxPixelError }
        guard reliableCols.reduce(0, { $0 + weights[$1] }) > requiredWeight else {
            return nil
        }

        // 3 列一致性加权投票：容许不同列因亚像素渲染相差 1px，但必须落各自最优值的极近邻域内
        let agreeing: [EstimatedOffset] = checked.compactMap { candidate in
            let candidateLimit = abs(candidate.offset) > Int(Double(height) * 0.65) ? 4.5 : maxPixelError
            let agreeingCols = reliableCols.filter { col in
                candidate.errors[col] <= candidateLimit
                    && checked.contains { neighbor in
                        abs(neighbor.offset - candidate.offset) <= 1
                            && neighbor.errors[col] <= minima[col] + 0.6
                    }
            }
            let weight = agreeingCols.reduce(0) { $0 + weights[$1] }
            guard weight > requiredWeight else { return nil }
            let weightedErr = agreeingCols.reduce(0.0) { acc, col in
                acc + candidate.errors[col] * Double(weights[col])
            } / Double(weight)
            return EstimatedOffset(offset: candidate.offset, error: weightedErr)
        }

        guard let best = agreeing.min(by: { lhs, rhs in
            if abs(lhs.error - rhs.error) < 0.15 {
                return abs(lhs.offset) < abs(rhs.offset)
            }
            return lhs.error < rhs.error
        }) else {
            return nil
        }

        // 峰值唯一性校验（防周期性表格/分割线在完全无重叠跳帧时产生偶然假峰）：
        // 若存在远离最佳位移（|Δ| > 6px）的竞争偏移得分接近，则判定为周期巧合而非真实重叠
        let rivalError = checked
            .filter { abs($0.offset - best.offset) > 6 }
            .compactMap { candidate -> Double? in
                let valid = reliableCols.filter { candidate.errors[$0].isFinite }
                let w = valid.reduce(0) { $0 + weights[$1] }
                guard w > requiredWeight else { return nil }
                return valid.reduce(0.0) { $0 + candidate.errors[$1] * Double(weights[$1]) } / Double(w)
            }
            .min() ?? .infinity

        if best.error > 0.8 && rivalError < best.error * 1.45 {
            return nil
        }

        return best
    }

    private func columnWeights(current: Signature, previous: Signature) -> [Int] {
        let height = current.height
        let minActiveRows = max(4, height / 16)
        return (0..<3).map { col in
            var firstActive: Int?
            var lastActive: Int?
            var activeCount = 0
            for y in 0..<height {
                let c = max(current.rowSummaries[y * 3 + col].contrast, previous.rowSummaries[y * 3 + col].contrast)
                if c >= 18 {
                    if firstActive == nil { firstActive = y }
                    lastActive = y
                    activeCount += 1
                }
            }
            guard activeCount >= minActiveRows, let first = firstActive, let last = lastActive else {
                return 0
            }
            // 以高对比度内容的垂直跨度作为权重：仅含固定顶栏的列跨度小，天然被正文列压过
            return last - first + 1
        }
    }

    private func columnErrors(
        current: Signature,
        previous: Signature,
        offset: Int,
        coarse: Bool
    ) -> [Double] {
        let width = current.width
        let height = current.height
        let overlapHeight = height - abs(offset)
        guard overlapHeight >= 12 else { return Array(repeating: .infinity, count: 3) }

        let currBaseY = max(0, -offset)
        let prevBaseY = max(0, offset)
        let sampleCount = min(coarse ? 36 : 128, overlapHeight)
        var results: [Double] = []
        results.reserveCapacity(3)

        var rowErrors: [Double] = []
        rowErrors.reserveCapacity(sampleCount)

        for col in 0..<3 {
            let range = Self.columnRange(col, width: width)
            let startX = range.lowerBound
            let endX = range.upperBound
            let colWidth = endX - startX
            guard colWidth >= 2 else {
                results.append(.infinity)
                continue
            }

            rowErrors.removeAll(keepingCapacity: true)
            for s in 0..<sampleCount {
                let y = (s * 2 + 1) * overlapHeight / (sampleCount * 2)
                let cy = currBaseY + y
                let py = prevBaseY + y
                let a = current.rowSummaries[cy * 3 + col]
                let b = previous.rowSummaries[py * 3 + col]

                // 跳过纯白/纯黑等无特征平坦背景行
                guard max(a.contrast, b.contrast) >= 18 else { continue }

                if coarse {
                    let err = (abs(a.mean - b.mean) + abs(a.weightedMean - b.weightedMean)) * 0.5
                    rowErrors.append(err)
                } else {
                    let cRow = cy * width
                    let pRow = py * width
                    var diff = 0
                    for x in startX..<endX {
                        diff += abs(Int(current.pixels[cRow + x]) - Int(previous.pixels[pRow + x]))
                    }
                    rowErrors.append(Double(diff) / Double(colWidth))
                }
            }

            guard rowErrors.count >= 4 else {
                results.append(.infinity)
                continue
            }

            rowErrors.sort()
            // 截尾均值：丢弃误差最大的 1/3 行（自动剔除固定顶栏、固定底栏、浮动按钮与光标）
            let keepCount = max(1, (rowErrors.count * 2) / 3)
            var sum = 0.0
            for i in 0..<keepCount {
                sum += rowErrors[i]
            }
            results.append(sum / Double(keepCount))
        }

        return results
    }

    // MARK: - Signature Extraction

    public static func makeSignature(from image: CGImage, scaleFactor: CGFloat) -> Signature? {
        let imgW = image.width
        let imgH = image.height
        guard imgW >= 16, imgH >= 16 else { return nil }

        // 排除左侧微边框与右侧 macOS 浮动滚动条区域（约 18pt）
        let leftTrim = min(4, imgW / 24)
        let rightTrim = min(Int((18.0 * scaleFactor).rounded()), imgW / 6)
        let usableW = max(16, imgW - leftTrim - rightTrim)
        let cropRect = CGRect(x: leftTrim, y: 0, width: usableW, height: imgH)
        let source = image.cropping(to: cropRect) ?? image

        let sigW = min(96, usableW)
        var pixels = [UInt8](repeating: 0, count: sigW * imgH)
        let graySpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: sigW,
            height: imgH,
            bitsPerComponent: 8,
            bytesPerRow: sigW,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        // 使用快速邻近/低滤波采样，既提速又保留文字边缘锐度
        ctx.interpolationQuality = .low
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: sigW, height: imgH))

        // 构建每行每列 (mean, weightedMean, contrast) 摘要
        var rawSummaries: [RowSummary] = []
        rawSummaries.reserveCapacity(imgH * 3)
        let colRanges = (0..<3).map { columnRange($0, width: sigW) }

        var rowEnergy = [Float](repeating: 0, count: imgH)
        let invCols = 1.0 / Float(max(1, sigW - 1))

        for y in 0..<imgH {
            let rowOff = y * sigW
            let prevOff = max(0, y - 1) * sigW
            var edgeSum = 0
            for x in 1..<sigW {
                let p = Int(pixels[rowOff + x])
                edgeSum += abs(p - Int(pixels[rowOff + x - 1])) + abs(p - Int(pixels[prevOff + x]))
            }
            rowEnergy[y] = Float(edgeSum) * invCols

            for col in 0..<3 {
                let range = colRanges[col]
                let start = range.lowerBound
                let end = range.upperBound
                var sum = 0
                var weighted = 0
                var weightTotal = 0
                var low = 255
                var high = 0
                for x in start..<end {
                    let v = Int(pixels[rowOff + x])
                    let w = (x - start) % 7 + 1
                    sum += v
                    weighted += v * w
                    weightTotal += w
                    if v < low { low = v }
                    if v > high { high = v }
                }
                let count = max(1, end - start)
                rawSummaries.append(
                    RowSummary(
                        mean: Double(sum) / Double(count),
                        weightedMean: Double(weighted) / Double(max(1, weightTotal)),
                        contrast: high - low
                    )
                )
            }
        }

        // 垂直结构补救：对于横向平坦但纵向有色块/卡片边界的区域，补充纵向对比度
        let radius = max(1, imgH / 20)
        var summaries = rawSummaries
        for y in 0..<imgH {
            let upY = max(0, y - radius)
            let downY = min(imgH - 1, y + radius)
            for col in 0..<3 {
                let idx = y * 3 + col
                let row = rawSummaries[idx]
                guard row.contrast < 18 else { continue }
                let above = rawSummaries[upY * 3 + col]
                let below = rawSummaries[downY * 3 + col]
                guard above.contrast < 18, below.contrast < 18 else { continue }
                let vContrast = max(row.mean, max(above.mean, below.mean))
                    - min(row.mean, min(above.mean, below.mean))
                if vContrast >= 18 {
                    summaries[idx] = RowSummary(
                        mean: row.mean,
                        weightedMean: row.weightedMean,
                        contrast: max(row.contrast, Int(vContrast))
                    )
                }
            }
        }

        return Signature(
            width: sigW,
            height: imgH,
            pixels: pixels,
            rowSummaries: summaries,
            rowEnergy: rowEnergy
        )
    }

    private static func columnRange(_ col: Int, width: Int) -> Range<Int> {
        let margin = min(2, width / 16)
        let rawStart = (col * width) / 3
        let rawEnd = ((col + 1) * width) / 3
        let start = max(margin, rawStart)
        let end = min(width - margin, rawEnd)
        return start..<max(start + 1, end)
    }

    // MARK: - Sticky Header & Footer Detection

    private func detectStickyTop(prev: Signature, curr: Signature) -> Int {
        let maxTop = curr.height / 3
        var staticEnd = 0
        for y in 0..<maxTop {
            if rowMAD(prev, y, curr, y) < 2.4 {
                staticEnd = y + 1
            } else {
                break
            }
        }
        guard staticEnd >= 8 else { return 0 }
        while staticEnd > 0 && max(prev.rowEnergy[staticEnd - 1], curr.rowEnergy[staticEnd - 1]) < 1.2 {
            staticEnd -= 1
        }
        return staticEnd >= 8 ? staticEnd : 0
    }

    private func detectStickyBottom(prev: Signature, curr: Signature) -> Int {
        let height = curr.height
        let maxBottom = height / 3
        var staticCount = 0
        for offset in 0..<maxBottom {
            let y = height - 1 - offset
            if rowMAD(prev, y, curr, y) < 2.4 {
                staticCount = offset + 1
            } else {
                break
            }
        }
        guard staticCount >= 8 else { return 0 }
        while staticCount > 0 {
            let innerY = height - staticCount
            if max(prev.rowEnergy[innerY], curr.rowEnergy[innerY]) < 1.2 {
                staticCount -= 1
            } else {
                break
            }
        }
        return staticCount >= 8 ? staticCount : 0
    }

    private func rowMAD(_ a: Signature, _ yA: Int, _ b: Signature, _ yB: Int) -> Double {
        let w = a.width
        let offA = yA * w
        let offB = yB * w
        var sum = 0
        for x in 0..<w {
            sum += abs(Int(a.pixels[offA + x]) - Int(b.pixels[offB + x]))
        }
        return Double(sum) / Double(w)
    }

    private func rawFrameMAD(_ a: Signature, _ b: Signature) -> Double {
        let w = a.width
        var sum = 0
        var count = 0
        var y = 0
        while y < a.height {
            let off = y * w
            for x in 0..<w {
                sum += abs(Int(a.pixels[off + x]) - Int(b.pixels[off + x]))
            }
            count += w
            y += 2
        }
        return count > 0 ? Double(sum) / Double(count) : 0
    }
}
