import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal

/// 基于 Metal + CoreImage 的录屏实时 / 离线通用 GPU 帧合成器（专用串行队列调用，零主线程开销）：
/// - 对高分 Retina 源帧执行硬件加速 Lanczos 裁剪缩放（`CILanczosScaleTransform`），放大 2× 依然文字锐利；
/// - 离线「事后诸葛亮」模式下支持：极轻微推镜方向运动模糊（静止即归 0px 绝不糊字）+ 缓存零分配的超清 macOS 箭头矢量光标（带点击微按压动效）；
/// - 将活跃点击波纹按当前虚拟镜头视口实时投影叠加（双层高对比光环，深浅界面均清晰醒目）；
/// - 复用 IOSurface 支撑的 `CVPixelBufferPool`（32BGRA + ITU-R BT.709 色彩标签），零 CPU 拷贝、零内存抖动。
public final class RecordingVideoProcessor: @unchecked Sendable {
    public let outputWidth: Int
    public let outputHeight: Int
    public let outputPixelFormat: OSType
    private let sourcePointWidth: CGFloat
    private let fps: Int
    private let frameDuration: CMTime

    private let ciContext: CIContext
    private let colorSpace: CGColorSpace
    private let pixelBufferPool: CVPixelBufferPool
    private var cachedFormatDescription: CMVideoFormatDescription?

    // 预缓存单枚高 DPI 矢量光标纹理（整个视频只需绘制 1 次，点击按压时走纯 GPU 矩阵缩放零位图分配）
    private struct CachedCursorSprite {
        let pixelScaleKey: Int
        let image: CIImage
        let tipInImage: CGPoint
    }
    private var cachedCursorSprite: CachedCursorSprite?

    public init?(
        spec: RecordingOutputSpec,
        sourcePointSize: CGSize,
        outputPixelFormat: OSType = kCVPixelFormatType_32BGRA
    ) {
        self.outputWidth = spec.pixelWidth
        self.outputHeight = spec.pixelHeight
        self.outputPixelFormat = outputPixelFormat
        self.sourcePointWidth = max(16.0, sourcePointSize.width)
        self.fps = max(1, spec.fps)
        self.frameDuration = CMTime(value: 1, timescale: CMTimeScale(spec.fps))

        // 使用 sRGB (1-13-1) 色彩空间避免 Rec.709 1.96 伽马抬升导致的暗色/纯黑发灰
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        self.colorSpace = cs

        let ciOptions: [CIContextOption: Any] = [
            .cacheIntermediates: false,
            .workingColorSpace: cs,
            .outputColorSpace: cs,
        ]
        if let mtlDevice = MTLCreateSystemDefaultDevice() {
            self.ciContext = CIContext(mtlDevice: mtlDevice, options: ciOptions)
        } else {
            self.ciContext = CIContext(options: ciOptions)
        }

        let poolAttrs: [CFString: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey: 4,
        ]
        let bufferAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: outputPixelFormat,
            kCVPixelBufferWidthKey: spec.pixelWidth,
            kCVPixelBufferHeightKey: spec.pixelHeight,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttrs as CFDictionary,
            bufferAttrs as CFDictionary,
            &pool
        )
        guard status == kCVReturnSuccess, let createdPool = pool else {
            return nil
        }
        self.pixelBufferPool = createdPool
    }

    /// 实时模式入口：将虚拟镜头帧状态渲染并打包为可直接写入 `VideoAssetWriter` 的 `CMSampleBuffer`。
    public func makeProcessedSampleBuffer(
        from sourcePixelBuffer: CVPixelBuffer,
        state: RecordingCameraEngine.FrameState,
        presentationTime: CMTime
    ) -> CMSampleBuffer? {
        let directed = DirectedFrameState(
            viewportNormalized: state.viewportNormalized,
            currentZoom: state.currentZoom,
            cursorNormalized: nil,
            cursorPressScale: 1.0,
            ripples: state.ripples,
            panVelocityNormalized: .zero
        )
        return makeProcessedSampleBuffer(from: sourcePixelBuffer, directedState: directed, presentationTime: presentationTime)
    }

    /// 离线「事后诸葛亮」模式入口：渲染缩放 + 推镜微运动模糊 + 双环波纹 + 超清矢量光标并打包 `CMSampleBuffer`。
    public func makeProcessedSampleBuffer(
        from sourcePixelBuffer: CVPixelBuffer,
        directedState: DirectedFrameState,
        presentationTime: CMTime
    ) -> CMSampleBuffer? {
        guard let outPixelBuffer = renderPixelBuffer(from: sourcePixelBuffer, directedState: directedState) else {
            return nil
        }
        return wrapInSampleBuffer(outPixelBuffer, presentationTime: presentationTime)
    }

    /// 实时模式纯 GPU 渲染至池化 `CVPixelBuffer`（开放供单元测试直接校验像素）。
    public func renderPixelBuffer(
        from sourcePixelBuffer: CVPixelBuffer,
        state: RecordingCameraEngine.FrameState
    ) -> CVPixelBuffer? {
        let directed = DirectedFrameState(
            viewportNormalized: state.viewportNormalized,
            currentZoom: state.currentZoom,
            cursorNormalized: nil,
            cursorPressScale: 1.0,
            ripples: state.ripples,
            panVelocityNormalized: .zero
        )
        return renderPixelBuffer(from: sourcePixelBuffer, directedState: directed)
    }

    /// 统一纯 GPU 渲染核心：裁剪 → 硬件 Lanczos 放大 → 推镜极轻动态模糊 → 点击波纹 → 超清矢量光标。
    public func renderPixelBuffer(
        from sourcePixelBuffer: CVPixelBuffer,
        directedState state: DirectedFrameState
    ) -> CVPixelBuffer? {
        let srcCI = CIImage(cvPixelBuffer: sourcePixelBuffer)
        let srcExtent = srcCI.extent
        guard srcExtent.width >= 2, srcExtent.height >= 2 else { return nil }

        let outW = CGFloat(outputWidth)
        let outH = CGFloat(outputHeight)
        let outBounds = CGRect(x: 0, y: 0, width: outW, height: outH)

        // 1. 按虚拟镜头归一化视口裁剪源帧（严格钳制在源图边界内，杜绝黑边）
        let vp = state.viewportNormalized
        let rawCrop = CGRect(
            x: srcExtent.minX + vp.minX * srcExtent.width,
            y: srcExtent.minY + vp.minY * srcExtent.height,
            width: max(2.0, vp.width * srcExtent.width),
            height: max(2.0, vp.height * srcExtent.height)
        )
        let cropRect = rawCrop.intersection(srcExtent)
        guard !cropRect.isNull, cropRect.width >= 2, cropRect.height >= 2 else { return nil }

        var image = srcCI
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))

        // 2. 高锐度 Lanczos 硬件缩放到输出尺寸（先 clampedToExtent 杜绝卷积核采样越界透明像素导致黑边发灰）
        let scaleX = outW / cropRect.width
        let scaleY = outH / cropRect.height
        if abs(scaleX - 1.0) > 0.001 || abs(scaleY - 1.0) > 0.001 {
            if let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                lanczos.setValue(image.clampedToExtent(), forKey: kCIInputImageKey)
                lanczos.setValue(scaleY, forKey: kCIInputScaleKey)
                lanczos.setValue(scaleX / max(scaleY, 1e-6), forKey: kCIInputAspectRatioKey)
                if let scaled = lanczos.outputImage {
                    image = scaled.cropped(to: outBounds)
                } else {
                    image = image
                        .clampedToExtent()
                        .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                        .cropped(to: outBounds)
                }
            } else {
                image = image
                    .clampedToExtent()
                    .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                    .cropped(to: outBounds)
            }
        } else {
            image = image.cropped(to: outBounds)
        }

        // 3. 仅在镜头快速云台横移瞬间施加极轻（<= 4.5px）方向运动模糊，静止或定焦时严格 0px 保证文字刀锋锐利
        let vxPerFrame = state.panVelocityNormalized.dx * outW / CGFloat(fps)
        let vyPerFrame = state.panVelocityNormalized.dy * outH / CGFloat(fps)
        let speedPx = hypot(vxPerFrame, vyPerFrame)
        if speedPx > 9.0, let motionBlur = CIFilter(name: "CIMotionBlur") {
            let blurRadius = min(4.5, (speedPx - 9.0) * 0.14)
            let blurAngle = atan2(vyPerFrame, vxPerFrame)
            motionBlur.setValue(image.clampedToExtent(), forKey: kCIInputImageKey)
            motionBlur.setValue(blurRadius, forKey: kCIInputRadiusKey)
            motionBlur.setValue(blurAngle, forKey: kCIInputAngleKey)
            if let blurred = motionBlur.outputImage {
                image = blurred.cropped(to: outBounds)
            }
        }

        let basePixelScale = max(1.0, outW / sourcePointWidth)

        // 4. 将活跃点击波纹投影到当前虚拟视口并叠加合成
        if !state.ripples.isEmpty {
            let zoomRippleScale = basePixelScale * min(1.35, sqrt(max(1.0, state.currentZoom)))
            for ripple in state.ripples {
                let relX = (ripple.originNormalized.x - vp.minX) / max(vp.width, 1e-5)
                let relY = (ripple.originNormalized.y - vp.minY) / max(vp.height, 1e-5)
                guard relX >= -0.18, relX <= 1.18, relY >= -0.18, relY <= 1.18 else { continue }
                guard let rippleCI = makeRippleCIImage(
                    progress: ripple.progress,
                    kind: ripple.kind,
                    pixelScale: zoomRippleScale
                ) else {
                    continue
                }
                let halfW = rippleCI.extent.width * 0.5
                let halfH = rippleCI.extent.height * 0.5
                let placed = rippleCI.transformed(
                    by: CGAffineTransform(
                        translationX: relX * outW - halfW,
                        y: relY * outH - halfH
                    )
                )
                image = placed.composited(over: image)
            }
        }

        // 5. 叠加超清 macOS 矢量箭头光标（纯 GPU 复用预渲染纹理，指针尖端精确钉在目标像素点）
        if let cursorNorm = state.cursorNormalized {
            let relX = (cursorNorm.x - vp.minX) / max(vp.width, 1e-5)
            let relY = (cursorNorm.y - vp.minY) / max(vp.height, 1e-5)
            if relX >= -0.08, relX <= 1.08, relY >= -0.08, relY <= 1.08 {
                let cursorVisualScale = basePixelScale * min(1.22, 1.0 + (max(1.0, state.currentZoom) - 1.0) * 0.16)
                if let sprite = resolveCursorSprite(pixelScale: cursorVisualScale) {
                    let outX = relX * outW
                    let outY = relY * outH
                    let press = min(max(state.cursorPressScale, 0.75), 1.05)
                    let transform = CGAffineTransform(translationX: outX, y: outY)
                        .scaledBy(x: press, y: press)
                        .translatedBy(x: -sprite.tipInImage.x, y: -sprite.tipInImage.y)
                    let placedCursor = sprite.image.transformed(by: transform)
                    image = placedCursor.composited(over: image)
                }
            }
        }

        image = image.cropped(to: outBounds)

        // 6. 从预分配池取出 IOSurface BGRA 缓冲并由 Metal GPU 一次性光栅化
        var outputBuffer: CVPixelBuffer?
        let createStatus = CVPixelBufferPoolCreatePixelBuffer(
            kCFAllocatorDefault,
            pixelBufferPool,
            &outputBuffer
        )
        guard createStatus == kCVReturnSuccess, let dstBuffer = outputBuffer else {
            return nil
        }

        CVBufferSetAttachment(
            dstBuffer,
            kCVImageBufferColorPrimariesKey,
            kCVImageBufferColorPrimaries_ITU_R_709_2,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            dstBuffer,
            kCVImageBufferTransferFunctionKey,
            kCVImageBufferTransferFunction_sRGB,
            .shouldPropagate
        )
        if outputPixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || outputPixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
            CVBufferSetAttachment(
                dstBuffer,
                kCVImageBufferYCbCrMatrixKey,
                kCVImageBufferYCbCrMatrix_ITU_R_709_2,
                .shouldPropagate
            )
        }
        CVBufferSetAttachment(
            dstBuffer,
            kCVImageBufferYCbCrMatrixKey,
            kCVImageBufferYCbCrMatrix_ITU_R_709_2,
            .shouldPropagate
        )

        ciContext.render(image, to: dstBuffer, bounds: outBounds, colorSpace: colorSpace)
        return dstBuffer
    }

    private func wrapInSampleBuffer(
        _ pixelBuffer: CVPixelBuffer,
        presentationTime: CMTime
    ) -> CMSampleBuffer? {
        let formatDesc: CMVideoFormatDescription
        if let cached = cachedFormatDescription {
            formatDesc = cached
        } else {
            var created: CMVideoFormatDescription?
            let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescriptionOut: &created
            )
            guard fmtStatus == noErr, let valid = created else { return nil }
            cachedFormatDescription = valid
            formatDesc = valid
        }

        var timing = CMSampleTimingInfo(
            duration: frameDuration,
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        return (status == noErr) ? sampleBuffer : nil
    }

    /// 获取或一次性绘制超清经典 macOS 黑心白边矢量光标精灵（带柔和立体投影，指针尖端即为精确热区）。
    private func resolveCursorSprite(pixelScale: CGFloat) -> CachedCursorSprite? {
        let key = max(10, Int((pixelScale * 20.0).rounded()))
        if let cached = cachedCursorSprite, cached.pixelScaleKey == key {
            return cached
        }

        let s = CGFloat(key) / 20.0
        let pad = ceil(8.0 * s)
        let arrowW = ceil(14.0 * s)
        let arrowH = ceil(21.0 * s)
        let canvasW = max(24, Int(arrowW + pad * 2.0))
        let canvasH = max(28, Int(arrowH + pad * 2.0))

        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        // 指针热区尖端位于画布左上内缩 (pad, canvasH - pad)（CGContext / CIImage 均为左下原点）
        let tip = CGPoint(x: pad, y: CGFloat(canvasH) - pad)
        let rawPoints: [CGPoint] = [
            CGPoint(x: 0.0,  y: 0.0),
            CGPoint(x: 0.0,  y: -17.4),
            CGPoint(x: 4.1,  y: -13.5),
            CGPoint(x: 7.0,  y: -19.8),
            CGPoint(x: 9.7,  y: -18.5),
            CGPoint(x: 6.8,  y: -12.4),
            CGPoint(x: 12.4, y: -12.4),
        ]

        let path = CGMutablePath()
        for (idx, pt) in rawPoints.enumerated() {
            let p = CGPoint(x: tip.x + pt.x * s, y: tip.y + pt.y * s)
            if idx == 0 {
                path.move(to: p)
            } else {
                path.addLine(to: p)
            }
        }
        path.closeSubpath()

        // 柔和立体投影 + 纯白高对比外描边 + 典雅纯黑填充
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0.5 * s, height: -1.6 * s),
            blur: 3.2 * s,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.44)
        )
        ctx.setStrokeColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.98)
        ctx.setLineWidth(max(1.5, 2.5 * s))
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1.0)
        ctx.addPath(path)
        ctx.fillPath()

        guard let cgImg = ctx.makeImage() else { return nil }
        let sprite = CachedCursorSprite(
            pixelScaleKey: key,
            image: CIImage(cgImage: cgImg),
            tipInImage: tip
        )
        cachedCursorSprite = sprite
        return sprite
    }

    /// 绘制高对比抗锯齿双层点击水波纹（仅占局部 ~120×120 像素，耗时 < 0.05ms，深浅底色均清晰通透）。
    private func makeRippleCIImage(
        progress: CGFloat,
        kind: RecordingClickKind,
        pixelScale: CGFloat
    ) -> CIImage? {
        let p = min(max(progress, 0.0), 1.0)
        let eased = 1.0 - pow(1.0 - p, 3.0)
        let maxRadiusPx = 28.0 * pixelScale
        let canvasSide = max(24, Int(ceil((maxRadiusPx + 10.0 * pixelScale) * 2.0)))

        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: canvasSide,
            height: canvasSide,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        let center = CGPoint(x: CGFloat(canvasSide) * 0.5, y: CGFloat(canvasSide) * 0.5)

        let primaryRGB: (CGFloat, CGFloat, CGFloat)
        let highlightRGB: (CGFloat, CGFloat, CGFloat)
        switch kind {
        case .left:
            primaryRGB = (0.18, 0.62, 1.0)
            highlightRGB = (0.92, 0.97, 1.0)
        case .right:
            primaryRGB = (1.0, 0.62, 0.08)
            highlightRGB = (1.0, 0.95, 0.85)
        }

        let fade = pow(max(0.0, 1.0 - p), 1.25)

        if p < 0.36 {
            let coreFade = pow(1.0 - p / 0.36, 1.8)
            let coreR = (4.5 + 8.5 * eased) * pixelScale
            ctx.setFillColor(red: primaryRGB.0, green: primaryRGB.1, blue: primaryRGB.2, alpha: 0.42 * coreFade)
            ctx.fillEllipse(in: CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2))
        }

        let outerR = (7.0 + 20.5 * eased) * pixelScale
        ctx.setStrokeColor(red: primaryRGB.0, green: primaryRGB.1, blue: primaryRGB.2, alpha: 0.34 * fade)
        ctx.setLineWidth(max(2.0, 4.6 * pixelScale * (1.0 - 0.35 * p)))
        ctx.strokeEllipse(in: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2))

        let ringR = (5.5 + 18.5 * eased) * pixelScale
        let ringW = max(1.5, 2.3 * pixelScale * (1.0 - 0.25 * p))
        ctx.setStrokeColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.28 * fade)
        ctx.setLineWidth(ringW + 1.4 * pixelScale)
        ctx.strokeEllipse(in: CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2))

        ctx.setStrokeColor(red: primaryRGB.0, green: primaryRGB.1, blue: primaryRGB.2, alpha: 0.92 * fade)
        ctx.setLineWidth(ringW)
        ctx.strokeEllipse(in: CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2))

        let innerR = max(1.0, ringR - ringW * 0.32)
        ctx.setStrokeColor(red: highlightRGB.0, green: highlightRGB.1, blue: highlightRGB.2, alpha: 0.85 * fade)
        ctx.setLineWidth(max(0.8, 0.9 * pixelScale))
        ctx.strokeEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))

        guard let cgImage = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cgImage)
    }
}
