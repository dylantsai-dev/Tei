import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
@preconcurrency import ScreenCaptureKit

/// 基于 `ScreenCaptureKit` 的屏幕 + 麦克风/系统声同步录屏采集流：
/// 1. 通过自身 PID 排除全部 `Tei` 窗口（录制边框与液态玻璃控制条绝不入镜）；
/// 2. 开启 `RecordingCameraEngine` 时，按原生 Retina 物理分辨率超采样（上限 3840px）抓取 `32BGRA` 帧，
///    通过 Metal/CoreImage `RecordingVideoProcessor` 实时完成丝滑弹簧缩放与点击波纹叠加，再送入硬件 HEVC 编码；
/// 3. 内置静态画面动画补偿定时器：仅当镜头正在推拉或点击波纹播放中且屏幕静止未推新帧时按目标帧率补帧，保证静止页面上推拉镜头与波纹同样 60fps 丝滑；
/// 4. macOS 15+ 直接在同源 `SCStream` 上开启 `.microphone` / `.audio` 回调，零音画漂移。
public final class ScreenRecordStreamService: NSObject, @unchecked Sendable {
    /// 必须使用静态常驻 `CGColor` 赋给 `SCStreamConfiguration.backgroundColor`（Objective-C `assign` 非强引用属性，避免悬空指针），
    /// 且确保单窗口圆角/留边区域始终为纯黑 `#000000` 而非默认透明发灰。
    private static let pureBlackBackgroundColor: CGColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

    private let videoQueue = DispatchQueue(
        label: "com.tei.recording.stream.video",
        qos: .userInitiated
    )
    private let audioQueue = DispatchQueue(
        label: "com.tei.recording.stream.audio",
        qos: .userInitiated
    )

    private var stream: SCStream?
    private var writer: VideoAssetWriter?
    private var onStreamError: (@Sendable (Error) -> Void)?

    // 实时虚拟镜头与 GPU 合成状态（严格仅在 videoQueue 上读写）
    private var cameraEngine: RecordingCameraEngine?
    private var videoProcessor: RecordingVideoProcessor?
    private var captureRectInScreen: CGRect = .zero
    private var primaryDisplayHeight: CGFloat = 0
    private var targetFPS: Int = 30
    private var isPausedOnVideoQueue = false
    private var lastSourcePixelBuffer: CVPixelBuffer?
    private var lastOutputClock: TimeInterval = 0
    private var lastOutputPTS: CMTime = .invalid
    private var animationPacerTimer: DispatchSourceTimer?

    public override init() {
        super.init()
    }

    public func start(
        request: RecordingRequest,
        spec: RecordingOutputSpec,
        writer: VideoAssetWriter,
        microphoneEnabled: Bool,
        microphoneDeviceID: String?,
        captureSystemAudio: Bool = false,
        cameraEngine: RecordingCameraEngine? = nil,
        captureRectInScreen: CGRect? = nil,
        hideSystemCursorForPostRender: Bool = false,
        onError: @escaping @Sendable (Error) -> Void
    ) async throws {
        await stopStreamOnly()

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            if Self.isPermissionDenied(error) {
                throw RecordingError.screenPermissionDenied
            }
            throw RecordingError.writerFailed(error.localizedDescription)
        }

        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        switch request.mode {
        case .window(let windowTarget):
            guard let scWindow = content.windows.first(where: { $0.windowID == windowTarget.windowID }) else {
                throw RecordingError.windowNotFound
            }
            // 原生单窗口独立过滤：其他遮挡窗口、桌面杂物与 Tei 自身面板彻底不入镜
            filter = SCContentFilter(desktopIndependentWindow: scWindow)
            config.sourceRect = .zero
        case .region(let selection):
            guard let display = content.displays.first(where: { $0.displayID == request.displayTarget.displayID })
                ?? content.displays.first
            else {
                throw RecordingError.displayNotFound
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownApps = content.applications.filter { $0.processID == ownPID }
            filter = SCContentFilter(
                display: display,
                excludingApplications: ownApps,
                exceptingWindows: []
            )
            let sel = selection.rectInView.standardized
            let topY = max(0, selection.viewSize.height - sel.maxY)
            let alignedX = floor(max(0, sel.minX))
            let alignedY = floor(max(0, topY))
            let alignedW = max(2, min(round(sel.width), selection.viewSize.width - alignedX))
            let alignedH = max(2, min(round(sel.height), selection.viewSize.height - alignedY))
            config.sourceRect = CGRect(x: alignedX, y: alignedY, width: alignedW, height: alignedH)
        case .fullScreen:
            guard let display = content.displays.first(where: { $0.displayID == request.displayTarget.displayID })
                ?? content.displays.first
            else {
                throw RecordingError.displayNotFound
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownApps = content.applications.filter { $0.processID == ownPID }
            filter = SCContentFilter(
                display: display,
                excludingApplications: ownApps,
                exceptingWindows: []
            )
            config.sourceRect = CGRect(origin: .zero, size: request.displayTarget.frame.size)
        }

        let processor = cameraEngine.flatMap { _ in
            RecordingVideoProcessor(
                spec: spec,
                sourcePointSize: request.sourcePointSize,
                outputPixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            )
        }

        if processor != nil {
            // 超采样抓取原生 Retina 物理像素（上限 3840px 长边），采用原生 420v NV12 + sRGB 传递函数杜绝暗部发灰
            let captureSize = Self.computeSupersampledCaptureSize(
                sourcePointSize: request.sourcePointSize,
                scaleFactor: request.displayTarget.scaleFactor,
                outputSpec: spec
            )
            config.width = captureSize.width
            config.height = captureSize.height
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            config.colorSpaceName = CGColorSpace.sRGB
            config.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2
        } else {
            config.width = spec.pixelWidth
            config.height = spec.pixelHeight
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            config.colorSpaceName = CGColorSpace.sRGB
            config.colorMatrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2
        }

        config.backgroundColor = Self.pureBlackBackgroundColor
        config.scalesToFit = true
        config.showsCursor = hideSystemCursorForPostRender ? false : request.settings.showsCursor
        config.queueDepth = spec.fps >= 120 ? 8 : 6
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(spec.fps))

        if captureSystemAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = 2
        }

        var attachMicOutput = false
        if #available(macOS 15.0, *) {
            config.captureDynamicRange = .SDR
            if microphoneEnabled {
                config.captureMicrophone = true
                config.microphoneCaptureDeviceID = microphoneDeviceID
                attachMicOutput = true
            }
        }

        let resolvedCaptureRect: CGRect
        if let captureRectInScreen {
            resolvedCaptureRect = captureRectInScreen.standardized
        } else {
            switch request.mode {
            case .region(let sel): resolvedCaptureRect = sel.rectInScreen.standardized
            case .window(let win): resolvedCaptureRect = win.frameInScreen.standardized
            case .fullScreen:      resolvedCaptureRect = request.displayTarget.frame.standardized
            }
        }
        let mainDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height

        videoQueue.sync {
            self.writer = writer
            self.cameraEngine = processor != nil ? cameraEngine : nil
            self.videoProcessor = processor
            self.captureRectInScreen = resolvedCaptureRect
            self.primaryDisplayHeight = mainDisplayHeight
            self.targetFPS = spec.fps
            self.isPausedOnVideoQueue = false
            self.lastSourcePixelBuffer = nil
            self.lastOutputClock = 0
            self.lastOutputPTS = .invalid
        }
        self.onStreamError = onError

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if captureSystemAudio {
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        if #available(macOS 15.0, *), attachMicOutput {
            try scStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: audioQueue)
        }

        try await scStream.startCapture()
        self.stream = scStream

        if processor != nil {
            videoQueue.async { [weak self] in
                self?.startAnimationPacerLocked()
            }
        }
    }

    public func setPaused(_ paused: Bool) {
        videoQueue.async { [self] in
            isPausedOnVideoQueue = paused
            if !paused {
                cameraEngine?.resetClock(to: CACurrentMediaTime())
                lastOutputClock = CACurrentMediaTime()
            }
        }
    }

    /// 仅停止采集流并释放缓冲与动画补偿定时器（由协调器紧接着调用 `writer.finish()` 或 `writer.cancel()`）。
    public func stopStreamOnly() async {
        onStreamError = nil
        if let active = stream {
            stream = nil
            try? await active.stopCapture()
        }
        videoQueue.sync {
            stopAnimationPacerLocked()
            lastSourcePixelBuffer = nil
            lastOutputPTS = .invalid
            lastOutputClock = 0
            isPausedOnVideoQueue = false
            videoProcessor = nil
            cameraEngine = nil
            writer = nil
        }
    }

    private func startAnimationPacerLocked() {
        stopAnimationPacerLocked()
        let intervalUs = max(4_000, Int((1_000_000.0 / Double(max(1, targetFPS))).rounded()))
        let leewayUs = targetFPS >= 120 ? 500 : 2_000
        let timer = DispatchSource.makeTimerSource(queue: videoQueue)
        timer.schedule(
            deadline: .now() + .microseconds(intervalUs),
            repeating: .microseconds(intervalUs),
            leeway: .microseconds(leewayUs)
        )
        timer.setEventHandler { [weak self] in
            self?.handleAnimationPacerTickLocked()
        }
        animationPacerTimer = timer
        timer.resume()
    }

    private func stopAnimationPacerLocked() {
        animationPacerTimer?.setEventHandler {}
        animationPacerTimer?.cancel()
        animationPacerTimer = nil
    }

    /// 静态画面丝滑补帧：仅当弹簧仍在推拉或点击波纹未播完，且距离上一帧已超过 0.85 帧周期时，复绘最新帧推动丝滑动画。
    private func handleAnimationPacerTickLocked() {
        guard !isPausedOnVideoQueue,
              let writer,
              let processor = videoProcessor,
              let camera = cameraEngine,
              let sourceBuffer = lastSourcePixelBuffer,
              lastOutputPTS.isValid
        else {
            return
        }

        let now = CACurrentMediaTime()
        guard camera.needsAnimationTick(at: now) else { return }

        let elapsed = now - lastOutputClock
        let minStep = 0.85 / Double(max(1, targetFPS))
        guard elapsed >= minStep else { return }

        let syntheticPTS = CMTimeAdd(
            lastOutputPTS,
            CMTime(seconds: elapsed, preferredTimescale: 600)
        )
        let cursor = RecordingInputMonitor.liveNormalizedCursor(
            in: captureRectInScreen,
            primaryDisplayHeight: primaryDisplayHeight
        )
        let state = camera.step(at: now, cursorNormalized: cursor)
        if let processed = processor.makeProcessedSampleBuffer(
            from: sourceBuffer,
            state: state,
            presentationTime: syntheticPTS
        ) {
            lastOutputClock = now
            lastOutputPTS = syntheticPTS
            writer.appendVideo(processed)
        }
    }

    public static func computeSupersampledCaptureSize(
        sourcePointSize: CGSize,
        scaleFactor: CGFloat,
        outputSpec: RecordingOutputSpec
    ) -> (width: Int, height: Int) {
        let scale = max(1.0, scaleFactor)
        let nativeW = max(CGFloat(outputSpec.pixelWidth), sourcePointSize.width * scale)
        let nativeH = max(CGFloat(outputSpec.pixelHeight), sourcePointSize.height * scale)
        let maxLongEdge: CGFloat = max(3840.0, CGFloat(max(outputSpec.pixelWidth, outputSpec.pixelHeight)))
        let longEdge = max(nativeW, nativeH)
        let factor = longEdge > maxLongEdge ? (maxLongEdge / longEdge) : 1.0
        let w = max(outputSpec.pixelWidth, (Int((nativeW * factor).rounded()) / 2) * 2)
        let h = max(outputSpec.pixelHeight, (Int((nativeH * factor).rounded()) / 2) * 2)
        return (w, h)
    }

    private static func isCompleteVideoFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard CMSampleBufferIsValid(sampleBuffer),
              let attachments = CMSampleBufferGetSampleAttachmentsArray(
                  sampleBuffer,
                  createIfNecessary: false
              ) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw)
        else {
            return false
        }
        return status == .complete
    }

    private static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == SCStreamErrorDomain
            && nsError.code == SCStreamError.userDeclined.rawValue
    }
}

extension ScreenRecordStreamService: SCStreamOutput, SCStreamDelegate {
    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard let writer else { return }
        switch type {
        case .screen:
            guard Self.isCompleteVideoFrame(sampleBuffer) else { return }
            if let processor = videoProcessor,
               let camera = cameraEngine,
               let srcBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                guard rawPTS.isValid else { return }
                let now = CACurrentMediaTime()
                lastSourcePixelBuffer = srcBuffer
                guard !isPausedOnVideoQueue else { return }

                // 确保时间戳相对补帧时钟严格单调递增
                let effectivePTS: CMTime
                if lastOutputPTS.isValid && rawPTS <= lastOutputPTS {
                    effectivePTS = CMTimeAdd(lastOutputPTS, CMTime(value: 1, timescale: 600))
                } else {
                    effectivePTS = rawPTS
                }

                let cursor = RecordingInputMonitor.liveNormalizedCursor(
                    in: captureRectInScreen,
                    primaryDisplayHeight: primaryDisplayHeight
                )
                let state = camera.step(at: now, cursorNormalized: cursor)
                if let processed = processor.makeProcessedSampleBuffer(
                    from: srcBuffer,
                    state: state,
                    presentationTime: effectivePTS
                ) {
                    lastOutputClock = now
                    lastOutputPTS = effectivePTS
                    writer.appendVideo(processed)
                }
            } else {
                writer.appendVideo(sampleBuffer)
            }
        case .audio:
            writer.appendSystemAudio(sampleBuffer)
        case .microphone:
            writer.appendMicrophone(sampleBuffer)
        @unknown default:
            break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError?(error)
    }
}
