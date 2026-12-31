import CoreGraphics
import Foundation
import Testing
@testable import TeiCore

@Suite("ScrollImageStitcher Tests")
struct ScrollImageStitcherTests {
    /// 生成高度可辨识的多行富纹理合成页面（用于模拟网页/文档逐帧滚动并验证像素级接缝精度）。
    private static func makeSyntheticDocument(width: Int, height: Int) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // 浅灰白底色
        ctx.setFillColor(CGColor(red: 0.97, green: 0.97, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // 每 24px 绘制独一无二的段落色块、模拟文字条与错位波形，保证任意窗口位置具有唯一垂直签名
        var rowIndex = 0
        var yTop = 8
        while yTop + 16 < height {
            let yCG = height - yTop - 14
            let hueR = CGFloat((rowIndex * 53 + 29) % 210) / 255.0
            let hueG = CGFloat((rowIndex * 97 + 61) % 210) / 255.0
            let hueB = CGFloat((rowIndex * 131 + 17) % 210) / 255.0

            // 左侧头像圆块
            ctx.setFillColor(CGColor(red: hueR, green: hueG, blue: hueB, alpha: 1))
            let xShift = CGFloat((rowIndex * 37) % max(20, width / 5))
            ctx.fill(CGRect(x: 16 + xShift, y: CGFloat(yCG), width: 22, height: 14))

            // 非对称模拟文本行（长度与起止随行号变化）
            ctx.setFillColor(CGColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1))
            let barW = CGFloat(60 + ((rowIndex * 71) % max(40, width - 130)))
            ctx.fill(CGRect(x: 48 + xShift * 0.4, y: CGFloat(yCG + 4), width: min(barW, CGFloat(width - 80)), height: 6))

            // 偶发分隔线
            if rowIndex % 3 == 0 {
                ctx.setFillColor(CGColor(red: 0.72, green: 0.74, blue: 0.78, alpha: 1))
                ctx.fill(CGRect(x: 12, y: CGFloat(yCG - 3), width: CGFloat(width - 40), height: 2))
            }

            rowIndex += 1
            yTop += 24
        }

        return ctx.makeImage()!
    }

    /// 截取合成长图的视窗帧，可选叠加固定顶栏、固定底栏与右侧变化的模拟滚动条。
    private static func makeViewportFrame(
        from doc: CGImage,
        scrollY: Int,
        viewportHeight: Int,
        stickyHeaderHeight: Int = 0,
        stickyFooterHeight: Int = 0,
        scrollbarThumbY: Int? = nil
    ) -> CGImage {
        let width = doc.width
        let bodyHeight = viewportHeight - stickyHeaderHeight - stickyFooterHeight
        let bodySlice = doc.cropping(
            to: CGRect(x: 0, y: scrollY, width: width, height: bodyHeight)
        )!

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: viewportHeight,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // 1. 绘制中间滚动正文
        ctx.draw(
            bodySlice,
            in: CGRect(x: 0, y: stickyFooterHeight, width: width, height: bodyHeight)
        )

        // 2. 可选固定吸顶导航栏（带分割线与按钮色块，具有真实纹理能量）
        if stickyHeaderHeight > 0 {
            let yCG = viewportHeight - stickyHeaderHeight
            ctx.setFillColor(CGColor(red: 0.16, green: 0.20, blue: 0.28, alpha: 1))
            ctx.fill(CGRect(x: 0, y: yCG, width: width, height: stickyHeaderHeight))
            ctx.setFillColor(CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 1))
            ctx.fill(CGRect(x: 20, y: yCG + stickyHeaderHeight / 2 - 5, width: 90, height: 10))
            ctx.setFillColor(CGColor(red: 0.45, green: 0.65, blue: 0.98, alpha: 1))
            ctx.fill(CGRect(x: 0, y: yCG, width: width, height: 3))
        }

        // 3. 可选固定底部栏
        if stickyFooterHeight > 0 {
            ctx.setFillColor(CGColor(red: 0.90, green: 0.91, blue: 0.94, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: stickyFooterHeight))
            ctx.setFillColor(CGColor(red: 0.28, green: 0.30, blue: 0.35, alpha: 1))
            ctx.fill(CGRect(x: 18, y: stickyFooterHeight / 2 - 4, width: 110, height: 8))
            ctx.setFillColor(CGColor(red: 0.55, green: 0.58, blue: 0.64, alpha: 1))
            ctx.fill(CGRect(x: 0, y: stickyFooterHeight - 2, width: width, height: 2))
        }

        // 4. 可选右侧 12px 浮动滚动条（位置随滚屏下移）
        if let thumbY = scrollbarThumbY {
            let thumbH = 56
            let yCG = max(4, viewportHeight - thumbY - thumbH)
            ctx.setFillColor(CGColor(red: 0.25, green: 0.25, blue: 0.28, alpha: 0.85))
            ctx.fill(CGRect(x: width - 11, y: yCG, width: 7, height: thumbH))
        }

        return ctx.makeImage()!
    }

    @Test("纯正文不等步长连续下滚时，每一帧垂直位移匹配误差不超过 1px")
    func matchesContinuousScrollingWithExactDeltas() {
        let doc = Self.makeSyntheticDocument(width: 420, height: 1800)
        let viewportH = 420
        let steps = [85, 140, 63, 190, 112]

        let stitcher = ScrollImageStitcher(scaleFactor: 1.0)
        let first = Self.makeViewportFrame(from: doc, scrollY: 0, viewportHeight: viewportH)
        stitcher.seed(with: first)

        var currentY = 0
        for step in steps {
            currentY += step
            let next = Self.makeViewportFrame(from: doc, scrollY: currentY, viewportHeight: viewportH)
            let result = stitcher.match(next: next)
            if case .matched(let decision) = result {
                #expect(abs(decision.deltaPixels - step) <= 1, "Expected dy≈\(step), got \(decision.deltaPixels)")
                #expect(decision.stickyTopPixels == 0)
                #expect(decision.stickyBottomPixels == 0)
            } else {
                Issue.record("Expected matched for step \(step), got \(result)")
            }
        }
    }

    @Test("存在固定顶栏与固定底栏时自动剥离不重复拼接，且总高度与真实滚动一致")
    func deduplicatesStickyHeaderAndFooter() {
        let doc = Self.makeSyntheticDocument(width: 460, height: 1600)
        let viewportH = 460
        let headerH = 56
        let footerH = 44
        let steps = [110, 130, 95]

        let stitcher = ScrollImageStitcher(scaleFactor: 1.0)
        let frame0 = Self.makeViewportFrame(
            from: doc,
            scrollY: 0,
            viewportHeight: viewportH,
            stickyHeaderHeight: headerH,
            stickyFooterHeight: footerH
        )
        stitcher.seed(with: frame0)
        let builder = StitchedCanvasBuilder(initialFrame: frame0, maxHeightPixels: 10_000)

        var scrollY = 0
        for step in steps {
            scrollY += step
            let frame = Self.makeViewportFrame(
                from: doc,
                scrollY: scrollY,
                viewportHeight: viewportH,
                stickyHeaderHeight: headerH,
                stickyFooterHeight: footerH
            )
            let result = stitcher.match(next: frame)
            if case .matched(let decision) = result {
                #expect(abs(decision.deltaPixels - step) <= 1)
                #expect(decision.stickyTopPixels >= headerH - 4 && decision.stickyTopPixels <= headerH + 4)
                #expect(decision.stickyBottomPixels >= footerH - 4 && decision.stickyBottomPixels <= footerH + 4)
                builder.append(frame: frame, decision: decision)
            } else {
                Issue.record("Expected sticky-aware match for step \(step), got \(result)")
            }
        }

        let expectedHeight = viewportH + steps.reduce(0, +)
        #expect(abs(builder.totalHeight - expectedHeight) <= 3)

        let finalImage = builder.finalizeImage()
        #expect(finalImage?.width == 460)
        #expect(finalImage?.height == builder.totalHeight)
    }

    @Test("右侧 macOS 浮动滚动条移动不干扰正文重叠匹配")
    func ignoresRightEdgeMovingScrollbar() {
        let doc = Self.makeSyntheticDocument(width: 440, height: 1400)
        let viewportH = 400

        let stitcher = ScrollImageStitcher(scaleFactor: 1.0)
        let frame0 = Self.makeViewportFrame(from: doc, scrollY: 0, viewportHeight: viewportH, scrollbarThumbY: 20)
        stitcher.seed(with: frame0)

        let frame1 = Self.makeViewportFrame(from: doc, scrollY: 120, viewportHeight: viewportH, scrollbarThumbY: 160)
        let result = stitcher.match(next: frame1)
        if case .matched(let decision) = result {
            #expect(abs(decision.deltaPixels - 120) <= 1)
        } else {
            Issue.record("Scrollbar movement broke stitch match: \(result)")
        }
    }

    @Test("静止重复帧返回 noChange，无重叠跳帧返回 noOverlap 且不破坏后续正常续拼")
    func filtersDuplicateFramesAndRecoversFromFastScroll() {
        let doc = Self.makeSyntheticDocument(width: 400, height: 1800)
        let viewportH = 360

        let stitcher = ScrollImageStitcher(scaleFactor: 1.0)
        let frame0 = Self.makeViewportFrame(from: doc, scrollY: 0, viewportHeight: viewportH)
        stitcher.seed(with: frame0)

        // 完全相同的帧
        #expect(stitcher.match(next: frame0) == .noChange)

        // 一步跨出整屏，毫无重叠
        let farFrame = Self.makeViewportFrame(from: doc, scrollY: 900, viewportHeight: viewportH)
        #expect(stitcher.match(next: farFrame) == .noOverlap)

        // 用户略微回滚回有效重叠区后仍可无缝续拼
        let validFrame = Self.makeViewportFrame(from: doc, scrollY: 100, viewportHeight: viewportH)
        if case .matched(let decision) = stitcher.match(next: validFrame) {
            #expect(abs(decision.deltaPixels - 100) <= 1)
        } else {
            Issue.record("Stitcher failed to recover after noOverlap frame")
        }
    }

    @Test("原地出现局部微变（光标闪烁/悬停高亮/轻度色差）或向上回滚时均返回 noChange，绝不误报滚动过快")
    func ignoresLocalJitterAndUpwardScrollWithoutFalseTooFast() {
        let doc = Self.makeSyntheticDocument(width: 420, height: 1400)
        let viewportH = 380

        let stitcher = ScrollImageStitcher(scaleFactor: 1.0)
        let frame0 = Self.makeViewportFrame(from: doc, scrollY: 200, viewportHeight: viewportH)
        stitcher.seed(with: frame0)

        // 在同一滚动位置叠加一块局部高亮（模拟光标/悬停按钮/局部动画变化）
        let ctx = CGContext(
            data: nil,
            width: frame0.width,
            height: frame0.height,
            bitsPerComponent: 8,
            bytesPerRow: frame0.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(frame0, in: CGRect(x: 0, y: 0, width: frame0.width, height: frame0.height))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 1.0, alpha: 0.9))
        ctx.fill(CGRect(x: 60, y: 180, width: 90, height: 22))
        let jitteredFrame = ctx.makeImage()!

        #expect(stitcher.match(next: jitteredFrame) == .noChange)

        // 用户向上回滚 90px（游标同步回退到 scrollY = 110，不增加高度也不误报过快）
        let scrolledUp = Self.makeViewportFrame(from: doc, scrollY: 110, viewportHeight: viewportH)
        #expect(stitcher.match(next: scrolledUp) == .noChange)

        // 回滚后再向下滚动 60px（到达 170，仍在历史最大位置 200 之内，不重复追加）
        let scrolledMid = Self.makeViewportFrame(from: doc, scrollY: 170, viewportHeight: viewportH)
        #expect(stitcher.match(next: scrolledMid) == .noChange)

        // 继续向下滚动到 310（超出历史最大位置 200 共 110px，仅追加 110px 新内容）
        let scrolledDown = Self.makeViewportFrame(from: doc, scrollY: 310, viewportHeight: viewportH)
        if case .matched(let decision) = stitcher.match(next: scrolledDown) {
            #expect(abs(decision.deltaPixels - 110) <= 1)
        } else {
            Issue.record("Expected clean downward match after jitter and bidirectional scroll")
        }
    }

    @Test("暗黑模式稀疏文字页与含 30% 固定左侧边栏窗口均可稳定精确拼接")
    func handlesDarkModeAndStaticLeftSidebar() {
        let width = 480
        let height = 1400
        let sidebarW = 140
        let viewportH = 400

        // 构造暗黑模式深灰底 + 细浅色文字条文档
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let docCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        docCtx.setFillColor(CGColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1))
        docCtx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        var row = 0
        var yTop = 12
        while yTop + 16 < height {
            let yCG = height - yTop - 10
            docCtx.setFillColor(CGColor(red: 0.85, green: 0.88, blue: 0.94, alpha: 1))
            let barW = CGFloat(80 + (row * 67) % 190)
            let xOff = CGFloat(sidebarW + 20 + (row * 29) % 45)
            docCtx.fill(CGRect(x: xOff, y: CGFloat(yCG), width: min(barW, CGFloat(width - Int(xOff) - 20)), height: 5))
            row += 1
            yTop += 26
        }
        let darkDoc = docCtx.makeImage()!

        func makeSidebarFrame(scrollY: Int) -> CGImage {
            let slice = darkDoc.cropping(to: CGRect(x: 0, y: scrollY, width: width, height: viewportH))!
            let ctx = CGContext(
                data: nil,
                width: width,
                height: viewportH,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(slice, in: CGRect(x: 0, y: 0, width: width, height: viewportH))
            // 叠加静止的 30% 左侧边栏（带固定条目与分隔线）
            ctx.setFillColor(CGColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: sidebarW, height: viewportH))
            ctx.setFillColor(CGColor(red: 0.65, green: 0.68, blue: 0.74, alpha: 1))
            for i in 0..<6 {
                ctx.fill(CGRect(x: 16, y: viewportH - 40 - i * 48, width: 92, height: 8))
            }
            return ctx.makeImage()!
        }

        let stitcher = ScrollImageStitcher(scaleFactor: 1.0)
        stitcher.seed(with: makeSidebarFrame(scrollY: 0))

        for (nextY, expectedDelta) in [(115, 115), (260, 145), (390, 130)] {
            let result = stitcher.match(next: makeSidebarFrame(scrollY: nextY))
            if case .matched(let decision) = result {
                #expect(abs(decision.deltaPixels - expectedDelta) <= 1, "Expected \(expectedDelta), got \(decision.deltaPixels)")
            } else {
                Issue.record("Failed dark-mode + static-sidebar stitch at scrollY=\(nextY): \(result)")
            }
        }
    }
}
