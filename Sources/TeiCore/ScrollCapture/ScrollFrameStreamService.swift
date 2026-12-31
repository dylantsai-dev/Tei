import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

/// 基于 ScreenCaptureKit `SCStream` 的局部区域实时抓帧服务：
/// 1. 仅按 `sourceRect` 硬件裁剪捕获目标选区，静止时零脏帧、低 CPU；
/// 2. 通过 `excludingWindows` 精确排除 Tei 自身的长截屏悬浮边框与预览窗口；
/// 3. 将 `CVPixelBuffer` 立即拷贝为独立 `CGImage`，避免长期持有 IOSurface 导致流池耗尽。
public final class ScrollFrameStreamService: NSObject, @unchecked Sendable {
    private let outputQueue = DispatchQueue(
        label: "com.tei.scrollcapture.stream",
        qos: .userInitiated
    )
    private var stream: SCStream?
    private var onFrame: (@Sendable (CGImage) -> Void)?
    private var onStreamError: (@Sendable (Error) -> Void)?

    public override init() {
        super.init()
    }

    public func start(
        displayTarget: DisplayTarget,
        selection: CaptureSelection,
        excludingWindowIDs: Set<CGWindowID>,
        onFrame: @escaping @Sendable (CGImage) -> Void,
        onError: @escaping @Sendable (Error) -> Void
    ) async throws {
        await stop()

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            if Self.isPermissionDenied(error) {
                throw CaptureError.permissionDenied
            }
            throw CaptureError.imageCaptureFailed(error.localizedDescription)
        }

        guard let display = content.displays.first(where: { $0.displayID == displayTarget.displayID })
            ?? content.displays.first
        else {
            throw CaptureError.displayNotFound
        }

        // 按自身 PID 排除 Tei 全部窗口（悬浮边框/预览条/控制栏），彻底规避新建窗口尚未注册进 WindowServer 的竞态
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == ownPID }
        let filter: SCContentFilter
        if !ownApps.isEmpty {
            filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        } else {
            let excludedWindows = content.windows.filter { excludingWindowIDs.contains($0.windowID) }
            filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        }

        // SCStreamConfiguration.sourceRect 使用显示器局部左上原点整数点坐标，避免亚像素重采样偏移
        let sel = selection.rectInView.standardized
        let topY = max(0, selection.viewSize.height - sel.maxY)
        let alignedX = floor(max(0, sel.minX))
        let alignedY = floor(max(0, topY))
        let alignedW = max(1, min(round(sel.width), selection.viewSize.width - alignedX))
        let alignedH = max(1, min(round(sel.height), selection.viewSize.height - alignedY))
        let sourceRect = CGRect(x: alignedX, y: alignedY, width: alignedW, height: alignedH)

        let scale = displayTarget.scaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = max(1, Int((sourceRect.width * scale).rounded()))
        config.height = max(1, Int((sourceRect.height * scale).rounded()))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.scalesToFit = true
        config.queueDepth = 4
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)

        self.onFrame = onFrame
        self.onStreamError = onError

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
        try await scStream.startCapture()
        self.stream = scStream
    }

    public func stop() async {
        onFrame = nil
        onStreamError = nil
        guard let activeStream = stream else { return }
        stream = nil
        try? await activeStream.stopCapture()
    }

    private static func copyCGImage(from sampleBuffer: CMSampleBuffer) -> CGImage? {
        guard CMSampleBufferIsValid(sampleBuffer),
              let attachments = CMSampleBufferGetSampleAttachmentsArray(
                  sampleBuffer,
                  createIfNecessary: false
              ) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0, bytesPerRow > 0,
              let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer)
        else {
            return nil
        }

        // 拷贝出独立像素缓冲区，函数返回后立刻归还 ScreenCaptureKit IOSurface
        let byteCount = bytesPerRow * height
        let copiedData = Data(bytes: baseAddress, count: byteCount)
        guard let provider = CGDataProvider(data: copiedData as CFData) else { return nil }

        // 优先沿用像素缓冲自带显示色彩空间，保证 Retina P3/sRGB 还原准确
        let colorSpace: CGColorSpace
        if let attachment = CVBufferCopyAttachment(pixelBuffer, kCVImageBufferCGColorSpaceKey, nil),
           CFGetTypeID(attachment) == CGColorSpace.typeID
        {
            colorSpace = (attachment as! CGColorSpace)
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }

        let bitmapInfo = CGBitmapInfo(
            rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain
            && nsError.code == SCStreamError.userDeclined.rawValue
    }
}

extension ScrollFrameStreamService: SCStreamOutput, SCStreamDelegate {
    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, let handler = onFrame else { return }
        guard let image = Self.copyCGImage(from: sampleBuffer) else { return }
        handler(image)
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError?(error)
    }
}
