import CoreGraphics
import Foundation

/// 纯几何路径构造器：实时 GPU 预览与最终 Retina 导出严格共用同一套曲线与箭头算法，确保所见即所得。
public enum AnnotationPathBuilder {
    /// 自由画笔 / 马赛克平滑曲线：采用中点二次贝塞尔拟合，兼顾丝滑手感与零尖角折线；单点绘制为实心圆点。
    public static func smoothStrokePath(points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }

        if points.count == 1 {
            // 微小零长线段配合 lineCap = .round 会由 CoreGraphics/CoreAnimation 自动绘出正圆点
            path.move(to: first)
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
            return path
        }

        if points.count == 2 {
            path.move(to: first)
            path.addLine(to: points[1])
            return path
        }

        path.move(to: first)
        for index in 1..<(points.count - 1) {
            let current = points[index]
            let next = points[index + 1]
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: current)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    /// 对自由画笔原始采样点做带拐角保护的零延迟双向防抖平滑（供高光脊线与钢笔轮廓共享）。
    public static func stabilizedPoints(from samples: [AnnotationBrushSample]) -> [CGPoint] {
        let raw = deduplicatedGeometricPoints(from: samples)
        return stabilizePolyline(raw)
    }

    /// 自然钢笔变宽闭合轮廓路径（直接 `fill` 渲染）：
    /// - 带拐角保护的零延迟双向防抖平滑，过滤鼠标/触控板微抖但不钝化折角；
    /// - 速度驱动的自然墨量变化（克制在 0.78x–1.10x 之间）与「顿笔圆润、快甩出锋」收尾逻辑；
    /// - 严格相切的真圆弧起/落笔封口与弧长窗口法线平滑，杜绝尖刺假尾与急弯拧折。
    public static func fountainPenPath(samples: [AnnotationBrushSample], baseWidth: CGFloat) -> CGPath {
        let clampedWidth = max(1.0, baseWidth)
        let baseRadius = clampedWidth * 0.5
        guard let first = samples.first else { return CGMutablePath() }

        // 剥离尾部纯停顿采样（用于精准感知抬笔停顿），同时保留其时间戳以计算真实收尾速度
        let hasRealTimestamps = (samples.last?.timestamp ?? 0) > first.timestamp + 0.0001
        var trailingDwellSeconds: TimeInterval = 0
        var geoSamples: [AnnotationBrushSample] = []
        geoSamples.reserveCapacity(samples.count)
        for sample in samples {
            if let prev = geoSamples.last {
                let d = hypot(sample.point.x - prev.point.x, sample.point.y - prev.point.y)
                if d < 0.35 {
                    if hasRealTimestamps {
                        trailingDwellSeconds += max(0, sample.timestamp - prev.timestamp)
                    }
                    continue
                }
                trailingDwellSeconds = 0
            }
            geoSamples.append(sample)
        }

        // 单点或极短点按：绘制饱满圆润墨点
        if geoSamples.count <= 1 {
            let r = baseRadius * 1.04
            return CGPath(ellipseIn: CGRect(x: first.point.x - r, y: first.point.y - r, width: r * 2, height: r * 2), transform: nil)
        }

        // 1. 零延迟双向防抖平滑（保留端点与明显折角）
        let smoothedPoints = stabilizePolyline(geoSamples.map(\.point))

        // 2. 计算平滑速度曲线（pt/s）
        var speeds = [CGFloat](repeating: 0, count: geoSamples.count)
        var emaSpeed: CGFloat = 0
        for i in 1..<geoSamples.count {
            let dist = hypot(
                geoSamples[i].point.x - geoSamples[i - 1].point.x,
                geoSamples[i].point.y - geoSamples[i - 1].point.y
            )
            let dt = geoSamples[i].timestamp - geoSamples[i - 1].timestamp
            let rawSpeed: CGFloat
            if hasRealTimestamps {
                if dt >= 0.32 {
                    rawSpeed = 0
                } else if dt > 0.0005 {
                    rawSpeed = dist / CGFloat(dt)
                } else {
                    rawSpeed = emaSpeed
                }
            } else {
                rawSpeed = dist * 36.0
            }
            emaSpeed = (i == 1) ? rawSpeed : (emaSpeed * 0.65 + rawSpeed * 0.35)
            speeds[i] = emaSpeed
        }
        speeds[0] = speeds[1] * 0.85

        // 若抬笔前存在停顿（如画完圈或写完字稳住再松开鼠标），尾部速度平滑衰减至静止
        if trailingDwellSeconds > 0.014 {
            let dwellDecay = max(0, 1.0 - CGFloat((trailingDwellSeconds - 0.014) / 0.055))
            speeds[speeds.count - 1] *= dwellDecay
            if speeds.count >= 2 {
                speeds[speeds.count - 2] *= (0.45 + 0.55 * dwellDecay)
            }
        }
        speeds = smoothScalars(speeds, passes: 1)

        // 3. 对防抖后的中点二次贝塞尔曲线做细腻细分
        var densePoints: [CGPoint] = []
        var denseSpeeds: [CGFloat] = []
        densePoints.reserveCapacity(smoothedPoints.count * 4)
        denseSpeeds.reserveCapacity(smoothedPoints.count * 4)

        func appendSegment(from p0: CGPoint, s0: CGFloat, control pc: CGPoint?, to p1: CGPoint, s1: CGFloat) {
            let chord = hypot(p1.x - p0.x, p1.y - p0.y)
            let steps = max(1, min(16, Int(ceil(chord / 2.2))))
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps)
                let pt: CGPoint
                if let pc {
                    let mt = 1.0 - t
                    pt = CGPoint(
                        x: mt * mt * p0.x + 2 * mt * t * pc.x + t * t * p1.x,
                        y: mt * mt * p0.y + 2 * mt * t * pc.y + t * t * p1.y
                    )
                } else {
                    pt = CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)
                }
                densePoints.append(pt)
                denseSpeeds.append(s0 + (s1 - s0) * t)
            }
        }

        densePoints.append(smoothedPoints[0])
        denseSpeeds.append(speeds[0])

        if smoothedPoints.count == 2 {
            appendSegment(
                from: smoothedPoints[0],
                s0: speeds[0],
                control: nil,
                to: smoothedPoints[1],
                s1: speeds[1]
            )
        } else {
            var segStart = smoothedPoints[0]
            var segStartSpeed = speeds[0]
            for i in 1..<(smoothedPoints.count - 1) {
                let ctrl = smoothedPoints[i]
                let next = smoothedPoints[i + 1]
                let mid = CGPoint(x: (ctrl.x + next.x) * 0.5, y: (ctrl.y + next.y) * 0.5)
                let midSpeed = (speeds[i] + speeds[i + 1]) * 0.5
                appendSegment(from: segStart, s0: segStartSpeed, control: ctrl, to: mid, s1: midSpeed)
                segStart = mid
                segStartSpeed = midSpeed
            }
            let lastIdx = smoothedPoints.count - 1
            appendSegment(
                from: segStart,
                s0: segStartSpeed,
                control: nil,
                to: smoothedPoints[lastIdx],
                s1: speeds[lastIdx]
            )
        }

        // 4. 计算沿路径累积弧长
        let n = densePoints.count
        var cumDist = [CGFloat](repeating: 0, count: n)
        for i in 1..<n {
            cumDist[i] = cumDist[i - 1] + hypot(densePoints[i].x - densePoints[i - 1].x, densePoints[i].y - densePoints[i - 1].y)
        }
        let totalLength = cumDist[n - 1]
        if totalLength < 1.2 {
            let r = baseRadius * 1.04
            return CGPath(ellipseIn: CGRect(x: first.point.x - r, y: first.point.y - r, width: r * 2, height: r * 2), transform: nil)
        }

        // 5. 评估收笔真实滑出速度：顿笔慢停 -> 圆润收尾；快甩扫出 -> 自然出锋
        var tailSpeedSum: CGFloat = 0
        var tailWeightSum: CGFloat = 0
        let tailWindow = min(14.0, totalLength * 0.25)
        for i in stride(from: n - 1, through: 0, by: -1) {
            let distFromEnd = totalLength - cumDist[i]
            if distFromEnd > tailWindow && tailWeightSum > 0 { break }
            let w = 1.0 - (distFromEnd / max(tailWindow, 1.0)) * 0.5
            tailSpeedSum += denseSpeeds[i] * w
            tailWeightSum += w
        }
        var exitSpeed = tailWeightSum > 0 ? (tailSpeedSum / tailWeightSum) : denseSpeeds[n - 1]
        if trailingDwellSeconds > 0.014 {
            let dwellDecay = max(0, 1.0 - CGFloat((trailingDwellSeconds - 0.014) / 0.055))
            exitSpeed *= dwellDecay
        }

        // 只有明确快速甩出（> 320 pt/s）时才逐步触发笔锋收细，慢停/画圈时保持圆润饱满（0.94x）
        let flickFactor = smoothstep(exitSpeed, edge0: 320.0, edge1: 1200.0)
        let taperInLen = min(clampedWidth * 1.35, totalLength * 0.10)
        let taperOutLen = flickFactor > 0.01
            ? min(clampedWidth * (1.2 + 2.4 * flickFactor), totalLength * (0.08 + 0.16 * flickFactor))
            : min(clampedWidth * 0.7, totalLength * 0.05)
        let endMinScale: CGFloat = 0.94 - 0.58 * flickFactor // 顿笔 0.94x（圆润），极速快甩 0.36x（自然笔锋）

        var radii = [CGFloat](repeating: baseRadius, count: n)
        for i in 0..<n {
            let vNorm = smoothstep(denseSpeeds[i], edge0: 120.0, edge1: 1400.0)
            // 克制自然的墨量粗细过渡：慢笔 1.09x -> 快笔 0.78x
            let speedScale: CGFloat = 1.09 - 0.31 * vNorm

            var taperScale: CGFloat = 1.0
            let dStart = cumDist[i]
            if taperInLen > 0.5, dStart < taperInLen {
                let u = dStart / taperInLen
                let s = u * u * (3 - 2 * u)
                taperScale *= (0.86 + 0.14 * s)
            }
            let dEnd = totalLength - cumDist[i]
            if taperOutLen > 0.5, dEnd < taperOutLen {
                let u = dEnd / taperOutLen
                let s = u * u * (3 - 2 * u)
                taperScale *= (endMinScale + (1.0 - endMinScale) * s)
            }

            radii[i] = max(0.55, baseRadius * speedScale * taperScale)
        }
        radii = smoothScalars(radii, passes: 2)

        // 6. 采用弧长对称窗口估计单位法线，防止急弯内侧法线翻转拧折
        var leftPts = [CGPoint]()
        var rightPts = [CGPoint]()
        leftPts.reserveCapacity(n)
        rightPts.reserveCapacity(n)

        let tangentWindow = max(1.6, baseRadius * 0.55)
        var lastValidTangent = CGPoint(x: 1, y: 0)
        var startTangent = CGPoint(x: 1, y: 0)
        var endTangent = CGPoint(x: 1, y: 0)

        for i in 0..<n {
            var backIdx = i
            while backIdx > 0 && (cumDist[i] - cumDist[backIdx]) < tangentWindow {
                backIdx -= 1
            }
            var fwdIdx = i
            while fwdIdx < n - 1 && (cumDist[fwdIdx] - cumDist[i]) < tangentWindow {
                fwdIdx += 1
            }

            let tx = densePoints[fwdIdx].x - densePoints[backIdx].x
            let ty = densePoints[fwdIdx].y - densePoints[backIdx].y
            let len = hypot(tx, ty)
            let tangent: CGPoint
            if len > 1e-4 {
                tangent = CGPoint(x: tx / len, y: ty / len)
                lastValidTangent = tangent
            } else {
                tangent = lastValidTangent
            }

            if i == 0 { startTangent = tangent }
            if i == n - 1 { endTangent = tangent }

            let nx = -tangent.y
            let ny = tangent.x
            let r = radii[i]
            let p = densePoints[i]
            leftPts.append(CGPoint(x: p.x + nx * r, y: p.y + ny * r))
            rightPts.append(CGPoint(x: p.x - nx * r, y: p.y - ny * r))
        }

        // 7. 拼合光滑闭合轮廓（左沿正向 -> 严格相切圆弧尾帽 -> 右沿反向 -> 严格相切圆弧起笔帽）
        let outline = CGMutablePath()
        outline.move(to: leftPts[0])
        if n > 2 {
            for i in 1..<(n - 1) {
                let mid = CGPoint(x: (leftPts[i].x + leftPts[i + 1].x) * 0.5, y: (leftPts[i].y + leftPts[i + 1].y) * 0.5)
                outline.addQuadCurve(to: mid, control: leftPts[i])
            }
        }
        outline.addLine(to: leftPts[n - 1])

        // 尾部真圆弧封口：从左法线角顺时针绕过切线前方到达右法线角
        let endAngle = atan2(endTangent.y, endTangent.x)
        outline.addArc(
            center: densePoints[n - 1],
            radius: radii[n - 1],
            startAngle: endAngle + .pi * 0.5,
            endAngle: endAngle - .pi * 0.5,
            clockwise: true
        )

        if n > 2 {
            for i in stride(from: n - 2, through: 1, by: -1) {
                let mid = CGPoint(x: (rightPts[i].x + rightPts[i - 1].x) * 0.5, y: (rightPts[i].y + rightPts[i - 1].y) * 0.5)
                outline.addQuadCurve(to: mid, control: rightPts[i])
            }
        }
        outline.addLine(to: rightPts[0])

        // 起笔真圆弧封口：从右法线角顺时针绕过切线后方闭合至左法线角
        let startAngle = atan2(startTangent.y, startTangent.x)
        outline.addArc(
            center: densePoints[0],
            radius: radii[0],
            startAngle: startAngle - .pi * 0.5,
            endAngle: startAngle + .pi * 0.5,
            clockwise: true
        )
        outline.closeSubpath()
        return outline
    }

    /// 现代渐粗实心箭头路径（类 Snipaste 风格：尾细头宽 + 利落凹燕尾箭头），直接 fill 渲染。
    public static func filledArrowPath(from start: CGPoint, to end: CGPoint, strokeWidth: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1.5 else { return path }

        let ux = dx / length
        let uy = dy / length
        let nx = -uy
        let ny = ux

        let headLength = min(length * 0.48, max(13.0, strokeWidth * 3.8))
        let headHalfWidth = max(6.5, strokeWidth * 2.1)
        let tailHalfWidth = max(1.1, strokeWidth * 0.34)
        let neckHalfWidth = max(2.2, strokeWidth * 0.82)
        let neckLength = headLength * 0.78

        let baseCenter = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
        let neckCenter = CGPoint(x: end.x - ux * neckLength, y: end.y - uy * neckLength)

        let tailLeft = CGPoint(x: start.x + nx * tailHalfWidth, y: start.y + ny * tailHalfWidth)
        let tailRight = CGPoint(x: start.x - nx * tailHalfWidth, y: start.y - ny * tailHalfWidth)
        let neckLeft = CGPoint(x: neckCenter.x + nx * neckHalfWidth, y: neckCenter.y + ny * neckHalfWidth)
        let neckRight = CGPoint(x: neckCenter.x - nx * neckHalfWidth, y: neckCenter.y - ny * neckHalfWidth)
        let wingLeft = CGPoint(x: baseCenter.x + nx * headHalfWidth, y: baseCenter.y + ny * headHalfWidth)
        let wingRight = CGPoint(x: baseCenter.x - nx * headHalfWidth, y: baseCenter.y - ny * headHalfWidth)

        path.move(to: tailLeft)
        path.addLine(to: neckLeft)
        path.addLine(to: wingLeft)
        path.addLine(to: end)
        path.addLine(to: wingRight)
        path.addLine(to: neckRight)
        path.addLine(to: tailRight)
        path.closeSubpath()
        return path
    }

    public static func rectanglePath(rect: CGRect, cornerRadius: CGFloat = 3.0) -> CGPath {
        let std = rect.standardized
        let r = min(cornerRadius, min(std.width, std.height) * 0.25)
        if r > 0.5 {
            return CGPath(roundedRect: std, cornerWidth: r, cornerHeight: r, transform: nil)
        }
        return CGPath(rect: std, transform: nil)
    }

    /// 荧光笔平滑防抖路径：过滤鼠标微抖同时保持水平/折角利落，配合单层半透明粗笔触形成通透亮带。
    public static func highlighterPath(points: [CGPoint]) -> CGPath {
        guard points.count >= 3 else {
            return smoothStrokePath(points: points)
        }
        return smoothStrokePath(points: stabilizePolyline(points))
    }

    /// 序号标号引线几何参数（`● ──── ①`：目标锚点圆点 + 细直连线 + 序号圆徽章）。
    public struct CounterCalloutMetrics: Sendable, Equatable {
        public let radius: CGFloat
        public let lineWidth: CGFloat
        public let dotRadius: CGFloat
        public let activeTailPoint: CGPoint?

        public var hasTail: Bool { activeTailPoint != nil }
    }

    public static func counterCalloutMetrics(
        center: CGPoint,
        diameter: CGFloat,
        tailPoint: CGPoint?
    ) -> CounterCalloutMetrics {
        let r = max(4.0, diameter * 0.5)
        let lineW = max(2.0, diameter * 0.115)
        let dotR = max(3.2, diameter * 0.17)
        let resolvedTail: CGPoint?
        if let tip = tailPoint, hypot(tip.x - center.x, tip.y - center.y) >= r * 1.18 {
            resolvedTail = tip
        } else {
            resolvedTail = nil
        }
        return CounterCalloutMetrics(
            radius: r,
            lineWidth: lineW,
            dotRadius: dotR,
            activeTailPoint: resolvedTail
        )
    }

    /// 计算序号标号本体及可选引线圆点的未旋转局部包围盒。
    public static func counterBoundingBox(
        center: CGPoint,
        diameter: CGFloat,
        tailPoint: CGPoint?
    ) -> CGRect {
        let m = counterCalloutMetrics(center: center, diameter: diameter, tailPoint: tailPoint)
        var rect = CGRect(
            x: center.x - m.radius,
            y: center.y - m.radius,
            width: m.radius * 2,
            height: m.radius * 2
        )
        if let tip = m.activeTailPoint {
            let dotRect = CGRect(
                x: tip.x - m.dotRadius,
                y: tip.y - m.dotRadius,
                width: m.dotRadius * 2,
                height: m.dotRadius * 2
            )
            rect = rect.union(dotRect)
        }
        return rect
    }

    public static func ellipsePath(rect: CGRect) -> CGPath {
        CGPath(ellipseIn: rect.standardized, transform: nil)
    }

    /// 供导出端按选区裁剪偏移与缩放系数变换视图坐标到目标像素坐标（AppKit CGContext 左下原点）。
    public static func viewToExportTransform(
        selectionInView: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> CGAffineTransform {
        let std = selectionInView.standardized
        return CGAffineTransform(scaleX: scaleX, y: scaleY)
            .translatedBy(x: -std.minX, y: -std.minY)
    }

    // MARK: - 内部几何平滑辅助

    private static func deduplicatedGeometricPoints(from samples: [AnnotationBrushSample]) -> [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(samples.count)
        for sample in samples {
            if let prev = pts.last, hypot(sample.point.x - prev.x, sample.point.y - prev.y) < 0.35 {
                continue
            }
            pts.append(sample.point)
        }
        return pts
    }

    /// 带拐角保护的双向对称平滑：过滤像素级微抖且无光标滞后感，折角（如对勾、数字 7）依然利落。
    private static func stabilizePolyline(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        var current = points
        for _ in 0..<2 {
            var next = current
            for i in 1..<(current.count - 1) {
                let prev = current[i - 1]
                let curr = current[i]
                let after = current[i + 1]

                let v1x = curr.x - prev.x
                let v1y = curr.y - prev.y
                let v2x = after.x - curr.x
                let v2y = after.y - curr.y
                let l1 = hypot(v1x, v1y)
                let l2 = hypot(v2x, v2y)
                guard l1 > 1e-4, l2 > 1e-4 else { continue }

                let cosTheta = (v1x * v2x + v1y * v2y) / (l1 * l2)
                // 顺滑曲线（cosTheta 接近 1）给足防抖权重；急折角（cosTheta <= 0）自动减弱防抖以保留锋利拐点
                let cornerFactor = min(max((cosTheta + 0.15) / 1.15, 0), 1)
                let strength: CGFloat = 0.44 * cornerFactor
                let neighborMidX = (prev.x + after.x) * 0.5
                let neighborMidY = (prev.y + after.y) * 0.5
                next[i] = CGPoint(
                    x: curr.x + (neighborMidX - curr.x) * strength,
                    y: curr.y + (neighborMidY - curr.y) * strength
                )
            }
            current = next
        }
        return current
    }

    private static func smoothScalars(_ values: [CGFloat], passes: Int) -> [CGFloat] {
        guard values.count >= 3, passes > 0 else { return values }
        var current = values
        for _ in 0..<passes {
            var next = current
            for i in 1..<(current.count - 1) {
                next[i] = current[i - 1] * 0.25 + current[i] * 0.50 + current[i + 1] * 0.25
            }
            current = next
        }
        return current
    }

    /// 可选区域放大镜的统一纯几何布局（GPU 实时预览、2x Retina 导出与命中检测 100% 共享）：
    /// - `sourceRect`：用户框选的被放大取景区域；
    /// - `lensRect`：按 `zoom` 等比放大的特写视窗；
    /// - `cornerRatio`：`0.0` 直角矩形 → `0.28` 圆角卡片 → `1.0` 全圆弧（正方即正圆、宽框即椭圆/全圆弧），由悬停取景框滚轮无级调节；
    /// - `connector`：从取景框真实圆弧/边线到特写窗真实圆弧/边线的 C1 连续精确交点连线（两框重合时自动隐去）。
    public struct MagnifierLayout: Sendable, Equatable {
        public let sourceRect: CGRect
        public let lensRect: CGRect
        public let cornerRatio: CGFloat
        public let sourceCornerRadius: CGFloat
        public let lensCornerRadius: CGFloat
        public let connectorStart: CGPoint?
        public let connectorEnd: CGPoint?

        public var isFullRound: Bool { cornerRatio >= 0.995 }
    }

    public static func magnifierPath(
        in rect: CGRect,
        cornerRadius: CGFloat,
        cornerRatio: CGFloat
    ) -> CGPath {
        if cornerRatio >= 0.995 && abs(rect.width - rect.height) <= max(rect.width, rect.height) * 0.01 {
            return CGPath(ellipseIn: rect, transform: nil)
        }
        let cr = min(max(0, cornerRadius), min(rect.width, rect.height) * 0.5)
        if cr <= 0.1 {
            return CGPath(rect: rect, transform: nil)
        }
        return CGPath(roundedRect: rect, cornerWidth: cr, cornerHeight: cr, transform: nil)
    }

    public static func magnifierLayout(
        sourceRect: CGRect,
        lensCenter: CGPoint,
        zoom: CGFloat,
        cornerRatio: CGFloat = AnnotationItem.defaultMagnifierCornerRatio,
        scale: CGFloat = 1.0
    ) -> MagnifierLayout {
        let src = sourceRect.standardized
        let lensW = max(16.0 * scale, src.width * zoom)
        let lensH = max(16.0 * scale, src.height * zoom)
        let lens = CGRect(
            x: lensCenter.x - lensW * 0.5,
            y: lensCenter.y - lensH * 0.5,
            width: lensW,
            height: lensH
        )
        let ratio = min(max(cornerRatio, 0.0), 1.0)
        let srcCR = min(src.width, src.height) * 0.5 * ratio
        let lensCR = min(lens.width, lens.height) * 0.5 * ratio

        var startPt: CGPoint?
        var endPt: CGPoint?
        let srcCenter = CGPoint(x: src.midX, y: src.midY)
        let dx = lensCenter.x - srcCenter.x
        let dy = lensCenter.y - srcCenter.y
        let centerDist = hypot(dx, dy)
        if centerDist > 1.0 {
            let sPt = rayRoundedRectBoundaryPoint(
                fromCenter: srcCenter,
                halfWidth: src.width * 0.5,
                halfHeight: src.height * 0.5,
                cornerRadius: srcCR,
                dx: dx,
                dy: dy
            )
            let ePt = rayRoundedRectBoundaryPoint(
                fromCenter: lensCenter,
                halfWidth: lens.width * 0.5,
                halfHeight: lens.height * 0.5,
                cornerRadius: lensCR,
                dx: -dx,
                dy: -dy
            )
            let srcExtent = hypot(sPt.x - srcCenter.x, sPt.y - srcCenter.y)
            let lensExtent = hypot(ePt.x - lensCenter.x, ePt.y - lensCenter.y)
            if centerDist > srcExtent + lensExtent + 3.0 * scale {
                startPt = sPt
                endPt = ePt
            }
        }

        return MagnifierLayout(
            sourceRect: src,
            lensRect: lens,
            cornerRatio: ratio,
            sourceCornerRadius: srcCR,
            lensCornerRadius: lensCR,
            connectorStart: startPt,
            connectorEnd: endPt
        )
    }

    /// 精确计算从圆角矩形中心出发的射线与外边界（直边或四角圆弧）的交点，在 0% 直角到 100% 满圆间 C1 连续无缝衔接。
    private static func rayRoundedRectBoundaryPoint(
        fromCenter center: CGPoint,
        halfWidth: CGFloat,
        halfHeight: CGFloat,
        cornerRadius: CGFloat,
        dx: CGFloat,
        dy: CGFloat
    ) -> CGPoint {
        let r = min(max(0, cornerRadius), min(halfWidth, halfHeight))
        let tx = abs(dx) > 1e-6 ? (halfWidth / abs(dx)) : .greatestFiniteMagnitude
        let ty = abs(dy) > 1e-6 ? (halfHeight / abs(dy)) : .greatestFiniteMagnitude
        let tBox = min(tx, ty)
        let bx = dx * tBox
        let by = dy * tBox

        guard r > 0.01 else {
            return CGPoint(x: center.x + bx, y: center.y + by)
        }

        let ihw = halfWidth - r
        let ihh = halfHeight - r
        if abs(bx) <= ihw + 1e-4 || abs(by) <= ihh + 1e-4 {
            return CGPoint(x: center.x + bx, y: center.y + by)
        }

        let sx = (dx >= 0 ? ihw : -ihw)
        let sy = (dy >= 0 ? ihh : -ihh)
        let a = dx * dx + dy * dy
        guard a > 1e-9 else { return center }
        let b = -2.0 * (dx * sx + dy * sy)
        let c = sx * sx + sy * sy - r * r
        let disc = max(0.0, b * b - 4.0 * a * c)
        let tArc = (-b + sqrt(disc)) / (2.0 * a)
        return CGPoint(x: center.x + dx * tArc, y: center.y + dy * tArc)
    }

    private static func smoothstep(_ x: CGFloat, edge0: CGFloat, edge1: CGFloat) -> CGFloat {
        guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
