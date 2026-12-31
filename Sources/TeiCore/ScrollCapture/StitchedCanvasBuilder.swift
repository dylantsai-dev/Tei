import CoreGraphics
import Foundation

/// 分块长图构建器：滚动期间仅保存轻量增量切片数组，绝不反复分配巨型整图；
/// 仅在最终完成时一次性合成为单张 CGImage，并提供低分辨率侧边预览图生成。
public final class StitchedCanvasBuilder: @unchecked Sendable {
    public private(set) var width: Int
    public let maxHeightPixels: Int

    private var baseImage: CGImage
    private var baseCommittedHeight: Int
    private var strips: [CGImage] = []
    private var footerImage: CGImage?
    private var committedStripsHeight: Int = 0
    private var appliedFooterTrim = false

    public var totalHeight: Int {
        baseCommittedHeight + committedStripsHeight + (footerImage?.height ?? 0)
    }

    public var hasReachedMaxHeight: Bool {
        totalHeight >= maxHeightPixels
    }

    public init(initialFrame: CGImage, maxHeightPixels: Int = 25_000) {
        self.width = initialFrame.width
        self.maxHeightPixels = max(initialFrame.height, maxHeightPixels)
        self.baseImage = initialFrame
        self.baseCommittedHeight = initialFrame.height
    }

    /// 收到 SCStream 首帧时，若尚未追加任何滚动切片，用实时流首帧无缝重设基准（消除冻结帧与流首帧的 ±1px/色差/焦点差）。
    public func replaceInitialFrameIfUnstitched(_ liveFrame: CGImage) {
        guard strips.isEmpty, footerImage == nil else { return }
        width = liveFrame.width
        baseImage = liveFrame
        baseCommittedHeight = liveFrame.height
    }

    /// 追加新一帧匹配出的增量切片，并在存在固定底栏时自动剥离首帧底部、保留末帧底栏。
    /// 返回实际新增的像素高度（若触及上限则按剩余额度截断）。
    @discardableResult
    public func append(frame: CGImage, decision: ScrollStitchDecision) -> Int {
        guard frame.width == width, decision.deltaPixels > 0 else { return 0 }

        let frameHeight = frame.height
        let footerH = min(max(0, decision.stickyBottomPixels), frameHeight / 3)
        let bodyBottom = frameHeight - footerH

        // 首次识别出固定底栏时，从首帧尾部剥离对应高度，避免底栏在长图中间重复出现
        if footerH > 0, !appliedFooterTrim, strips.isEmpty {
            let trimmedBaseHeight = max(1, baseImage.height - footerH)
            if let croppedBase = baseImage.cropping(
                to: CGRect(x: 0, y: 0, width: width, height: trimmedBaseHeight)
            ) {
                baseImage = croppedBase
                baseCommittedHeight = croppedBase.height
            }
            appliedFooterTrim = true
        }

        // 更新最新末帧底栏
        if footerH > 0 {
            footerImage = frame.cropping(
                to: CGRect(x: 0, y: bodyBottom, width: width, height: footerH)
            )
        }

        let currentBodyHeight = baseCommittedHeight + committedStripsHeight
        let reservedFooterHeight = footerImage?.height ?? 0
        let remainingBudget = maxHeightPixels - currentBodyHeight - reservedFooterHeight
        guard remainingBudget > 0 else { return 0 }

        let appendHeight = min(decision.deltaPixels, remainingBudget, bodyBottom)
        guard appendHeight > 0 else { return 0 }

        let sliceY = bodyBottom - appendHeight
        guard let strip = frame.cropping(
            to: CGRect(x: 0, y: sliceY, width: width, height: appendHeight)
        ) else {
            return 0
        }

        strips.append(strip)
        committedStripsHeight += strip.height
        return strip.height
    }

    /// 生成供侧边预览面板显示的轻量缩略图（限制最大宽度与最大尾部高度，降低内存与绘制开销）。
    public func makePreviewImage(maxPixelWidth: Int = 320, maxPixelHeight: Int = 3600) -> CGImage? {
        let fullH = totalHeight
        guard width > 0, fullH > 0 else { return nil }

        let scale = min(1.0, CGFloat(maxPixelWidth) / CGFloat(width))
        let previewW = max(1, Int((CGFloat(width) * scale).rounded()))
        let rawPreviewH = max(1, Int((CGFloat(fullH) * scale).rounded()))
        let previewH = min(rawPreviewH, maxPixelHeight)

        // 若缩略图超长，优先展示最新拼接的底部区域，便于用户实时核对刚滚过的内容
        let verticalOffset = CGFloat(rawPreviewH - previewH)

        let colorSpace = baseImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: previewW,
            height: previewH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .medium

        drawSlices(into: ctx, targetWidth: CGFloat(previewW), targetFullHeight: CGFloat(rawPreviewH), viewportHeight: CGFloat(previewH), bottomCropShift: verticalOffset, scale: scale)
        return ctx.makeImage()
    }

    /// 一次性合成最终完整长图，并可选应用抗锯齿圆角遮罩。
    public func finalizeImage(cornerRadiusPixels: CGFloat = 0) -> CGImage? {
        let fullH = totalHeight
        guard width > 0, fullH > 0 else { return nil }

        // 仅含首帧且无圆角时零拷贝直接返回
        if strips.isEmpty, footerImage == nil, cornerRadiusPixels <= 0.5 {
            return baseImage
        }

        let colorSpace = baseImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: fullH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        drawSlices(
            into: ctx,
            targetWidth: CGFloat(width),
            targetFullHeight: CGFloat(fullH),
            viewportHeight: CGFloat(fullH),
            bottomCropShift: 0,
            scale: 1.0
        )

        guard let stitched = ctx.makeImage() else { return nil }
        guard cornerRadiusPixels > 0.5 else { return stitched }
        return CoordinateConverter.applyRoundedCornerMask(
            to: stitched,
            pixelCornerRadius: cornerRadiusPixels
        ) ?? stitched
    }

    private func drawSlices(
        into ctx: CGContext,
        targetWidth: CGFloat,
        targetFullHeight: CGFloat,
        viewportHeight: CGFloat,
        bottomCropShift: CGFloat,
        scale: CGFloat
    ) {
        // CoreGraphics 坐标系原点在左下角；从顶向下累计已绘高度，换算为左下 y
        var yFromTop: CGFloat = 0
        var ordered: [CGImage] = [baseImage]
        ordered.append(contentsOf: strips)
        if let footerImage {
            ordered.append(footerImage)
        }

        for slice in ordered {
            let h = CGFloat(slice.height) * scale
            let rectTop = yFromTop
            let rectBottom = yFromTop + h
            yFromTop = rectBottom

            // 仅绘制落入可见窗口内的切片（加速超长图缩略图渲染）
            guard rectBottom >= bottomCropShift, rectTop <= bottomCropShift + viewportHeight else {
                continue
            }

            let yInCG = viewportHeight - (rectBottom - bottomCropShift)
            ctx.draw(slice, in: CGRect(x: 0, y: yInCG, width: targetWidth, height: h))
        }
    }
}
