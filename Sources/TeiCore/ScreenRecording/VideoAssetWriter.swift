@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import VideoToolbox

/// 录屏音频轨组合模式。
public enum RecordingAudioMode: Sendable, Equatable {
    case none
    case microphoneOnly
    case systemAudioOnly
    case systemAndMicrophone

    public var includesAudioTrack: Bool { self != .none }
    public var channelCount: Int {
        switch self {
        case .none: return 0
        case .microphoneOnly: return 1
        case .systemAudioOnly, .systemAndMicrophone: return 2
        }
    }
    public var bitRate: Int {
        switch self {
        case .none: return 0
        case .microphoneOnly: return 96_000
        case .systemAudioOnly, .systemAndMicrophone: return 128_000
        }
    }
}

/// 高效硬件编码 MP4 写入器：
/// - 全部视频/音频帧写入严格串行在专用 `writerQueue`，零主线程卡顿；
/// - 严格以首帧有效视频 PTS 开启会话（丢弃早于首帧的音频样本，杜绝黑屏开场与音画漂移）；
/// - 支持录制中无缝暂停/继续（自动累计暂停时长并平移后续视音频 PTS，生成连贯无停顿单条 MP4）；
/// - 支持单独麦克风、单独系统声或实时双轨混音为统一 AAC 音轨，全平台兼容播放。
public final class VideoAssetWriter: @unchecked Sendable {
    private struct SendableSampleBuffer: @unchecked Sendable {
        let buffer: CMSampleBuffer
    }

    private let writerQueue = DispatchQueue(
        label: "com.tei.recording.assetwriter",
        qos: .userInitiated
    )
    private let outputURL: URL
    private let spec: RecordingOutputSpec
    private let audioMode: RecordingAudioMode
    private let maxInFlightVideoFrames: Int?

    private let assetWriter: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let audioMixer: RealTimeAudioMixer?

    private struct MediaClockSnapshot {
        var sessionStarted = false
        var isPaused = false
        var needsResumeOffsetSync = false
        var firstAdjustedVideoPTS: CMTime = .invalid
        var accumulatedPauseOffset: CMTime = .zero
        var pausedMediaDurationSeconds: TimeInterval? = nil
    }

    private let controlLock = OSAllocatedUnfairLock<(muted: Bool, paused: Bool)>(
        initialState: (false, false)
    )
    private let mediaClockLock = OSAllocatedUnfairLock<MediaClockSnapshot>(
        initialState: MediaClockSnapshot()
    )
    private let inFlightVideoLock = OSAllocatedUnfairLock<Int>(initialState: 0)

    private var sessionStarted = false
    private var firstAdjustedVideoPTS: CMTime = .invalid
    private var lastRawVideoPTS: CMTime = .invalid
    private var lastAdjustedVideoPTS: CMTime = .invalid
    private var lastAdjustedAudioPTS: CMTime = .invalid
    private var lastSystemAudioArrivalPTS: CMTime = .invalid

    private var isWriterPaused = false
    private var needsResumeOffsetSync = false
    private var accumulatedPauseOffset: CMTime = .zero
    private var writtenVideoFrames = 0
    private var isStopped = false

    public var isMicrophoneMuted: Bool {
        get { controlLock.withLock { $0.muted } }
        set { controlLock.withLock { $0.muted = newValue } }
    }

    public var isPaused: Bool {
        controlLock.withLock { $0.paused }
    }

    /// 线程安全地将任意宿主单调时钟（默认为当前 `HostTimeClock`）换算为与已写入 MP4 严格对齐的相对视频时间（秒），
    /// 自动扣除全部暂停空隙；首帧尚未到达或暂停中返回 `nil`。
    public func currentMediaTimeSeconds(
        forHostTime hostTime: CMTime = CMClockGetTime(CMClockGetHostTimeClock())
    ) -> TimeInterval? {
        mediaClockLock.withLock { c in
            guard c.sessionStarted, !c.isPaused, !c.needsResumeOffsetSync,
                  c.firstAdjustedVideoPTS.isValid, hostTime.isValid else {
                return nil
            }
            let adjusted = CMTimeSubtract(hostTime, c.accumulatedPauseOffset)
            let delta = CMTimeSubtract(adjusted, c.firstAdjustedVideoPTS)
            return max(0.0, CMTimeGetSeconds(delta))
        }
    }

    /// 返回截至当前时刻（含暂停冻结态）精确的暂停补偿媒体总时长（从首帧到达算起，与视频/音轨时钟完全同源）。
    public func finalMediaDurationSeconds(
        atHostTime hostTime: CMTime = CMClockGetTime(CMClockGetHostTimeClock())
    ) -> TimeInterval? {
        mediaClockLock.withLock { c in
            guard c.sessionStarted, c.firstAdjustedVideoPTS.isValid else { return nil }
            if let frozen = c.pausedMediaDurationSeconds {
                return frozen
            }
            guard hostTime.isValid else { return nil }
            let adjusted = CMTimeSubtract(hostTime, c.accumulatedPauseOffset)
            let delta = CMTimeSubtract(adjusted, c.firstAdjustedVideoPTS)
            return max(0.0, CMTimeGetSeconds(delta))
        }
    }

    /// 构造禁用 QuickTime 120fps 慢动作自动劫持的官方元数据（仅 >= 100fps 且支持 QuickTime `.mov` 元数据时注入）。
    public static func makeHighFrameRateMetadataIfNeeded(forFPS fps: Int) -> [AVMetadataItem] {
        guard fps >= 100 else { return [] }
        if #available(macOS 15.0, *) {
            let item = AVMutableMetadataItem()
            item.keySpace = .quickTimeMetadata
            item.key = AVMetadataKey.quickTimeMetadataKeyFullFrameRatePlaybackIntent as NSString
            item.value = 1 as NSNumber
            return [item]
        }
        return []
    }

    public static func resolvedFileType(for url: URL) -> AVFileType {
        url.pathExtension.lowercased() == "mov" ? .mov : .mp4
    }

    public convenience init(
        outputURL: URL,
        spec: RecordingOutputSpec,
        includeAudio: Bool
    ) throws {
        try self.init(
            outputURL: outputURL,
            spec: spec,
            audioMode: includeAudio ? .microphoneOnly : .none
        )
    }

    public init(
        outputURL: URL,
        spec: RecordingOutputSpec,
        audioMode: RecordingAudioMode,
        maxInFlightVideoFrames: Int? = nil
    ) throws {
        self.outputURL = outputURL
        self.spec = spec
        self.audioMode = audioMode
        self.maxInFlightVideoFrames = maxInFlightVideoFrames

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: Self.resolvedFileType(for: outputURL))
        } catch {
            throw RecordingError.writerFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true
        let highFPSMetadata = Self.makeHighFrameRateMetadataIfNeeded(forFPS: spec.fps)
        if !highFPSMetadata.isEmpty {
            writer.metadata = highFPSMetadata
        }

        let codecType: AVVideoCodecType = (spec.codec == .hevc) ? .hevc : .h264
        let keyFrameIntervalSeconds: Double = 2.0
        var compressionProperties: [String: Any] = [
            AVVideoExpectedSourceFrameRateKey: spec.fps,
            AVVideoMaxKeyFrameIntervalKey: max(1, Int((Double(spec.fps) * keyFrameIntervalSeconds).rounded())),
            AVVideoMaxKeyFrameIntervalDurationKey: keyFrameIntervalSeconds,
            AVVideoAllowFrameReorderingKey: false,
        ]
        if codecType == .h264 {
            compressionProperties[AVVideoAverageBitRateKey] = spec.averageBitRate
            compressionProperties[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        } else {
            // Apple Silicon HEVC 硬件 VBR 恒定质量模式（不叠设 AverageBitRate 避免覆盖质量模式）：
            // 静态屏幕压缩率提升 6-9×，动态与文字依然刀锋锐利，120fps 下不堵塞硬件编码器
            compressionProperties[AVVideoQualityKey] = spec.hevcQuality
            compressionProperties[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel as String
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: spec.pixelWidth,
            AVVideoHeightKey: spec.pixelHeight,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: kCVImageBufferTransferFunction_sRGB as String,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: compressionProperties,
        ]

        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(vInput) else {
            throw RecordingError.writerFailed("Cannot add video input to AVAssetWriter.")
        }
        writer.add(vInput)

        var aInput: AVAssetWriterInput?
        if audioMode.includesAudioTrack {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: audioMode.channelCount,
                AVEncoderBitRateKey: audioMode.bitRate,
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw RecordingError.writerFailed("Cannot add audio input to AVAssetWriter.")
            }
            writer.add(input)
            aInput = input
        }

        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "Failed to start AVAssetWriter.")
        }

        self.assetWriter = writer
        self.videoInput = vInput
        self.audioInput = aInput
        self.audioMixer = (audioMode == .systemAndMicrophone) ? RealTimeAudioMixer() : nil
    }

    /// 暂停或恢复录制（零断流，自动平移恢复后的视音频时间戳以消除暂停空隙）。
    public func setPaused(_ paused: Bool) {
        let nowHost = CMClockGetTime(CMClockGetHostTimeClock())
        controlLock.withLock { $0.paused = paused }
        if paused {
            mediaClockLock.withLock { c in
                c.isPaused = true
                if c.sessionStarted, c.firstAdjustedVideoPTS.isValid, nowHost.isValid {
                    let adjusted = CMTimeSubtract(nowHost, c.accumulatedPauseOffset)
                    c.pausedMediaDurationSeconds = max(0.0, CMTimeGetSeconds(CMTimeSubtract(adjusted, c.firstAdjustedVideoPTS)))
                }
            }
        }
        writerQueue.async { [self] in
            guard !isStopped else { return }
            if paused {
                isWriterPaused = true
                mediaClockLock.withLock { $0.isPaused = true }
                audioMixer?.resetBuffer()
            } else if isWriterPaused {
                isWriterPaused = false
                if sessionStarted {
                    needsResumeOffsetSync = true
                }
                mediaClockLock.withLock {
                    $0.isPaused = false
                    $0.needsResumeOffsetSync = needsResumeOffsetSync
                    $0.pausedMediaDurationSeconds = nil
                }
                audioMixer?.resetBuffer()
            }
        }
    }

    /// 异步写入一帧视频 `CMSampleBuffer`（从 `SCStream` 回调队列调用，不阻塞主线程并限制在途缓冲避免饿死 SCStream IOSurface 池）。
    public func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer),
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil
        else {
            return
        }

        // 背压保护：实时流录制时限制在途未写帧数，避免占满 SCStream 的 IOSurface 缓冲池导致掉帧卡顿
        if let limit = maxInFlightVideoFrames {
            let accepted = inFlightVideoLock.withLock { count -> Bool in
                if count >= limit { return false }
                count += 1
                return true
            }
            guard accepted else { return }
        }

        let box = SendableSampleBuffer(buffer: sampleBuffer)
        let trackInFlight = (maxInFlightVideoFrames != nil)
        writerQueue.async { [self] in
            defer {
                if trackInFlight {
                    inFlightVideoLock.withLock { $0 = max(0, $0 - 1) }
                }
            }
            let sb = box.buffer
            guard !isStopped, !isWriterPaused, assetWriter.status == .writing else { return }

            let rawPTS = CMSampleBufferGetPresentationTimeStamp(sb)
            guard rawPTS.isValid else { return }

            if needsResumeOffsetSync, lastRawVideoPTS.isValid {
                let frameStep = CMTime(value: 1, timescale: CMTimeScale(spec.fps))
                let gap = CMTimeSubtract(CMTimeSubtract(rawPTS, lastRawVideoPTS), frameStep)
                if gap > .zero {
                    accumulatedPauseOffset = CMTimeAdd(accumulatedPauseOffset, gap)
                }
                needsResumeOffsetSync = false
                mediaClockLock.withLock {
                    $0.accumulatedPauseOffset = accumulatedPauseOffset
                    $0.needsResumeOffsetSync = false
                }
            }

            let adjustedPTS = CMTimeSubtract(rawPTS, accumulatedPauseOffset)
            guard adjustedPTS.isValid else { return }

            if !sessionStarted {
                assetWriter.startSession(atSourceTime: adjustedPTS)
                firstAdjustedVideoPTS = adjustedPTS
                sessionStarted = true
                mediaClockLock.withLock {
                    $0.sessionStarted = true
                    $0.firstAdjustedVideoPTS = adjustedPTS
                    $0.accumulatedPauseOffset = accumulatedPauseOffset
                    $0.isPaused = false
                    $0.needsResumeOffsetSync = false
                }
            }

            if lastAdjustedVideoPTS.isValid && adjustedPTS <= lastAdjustedVideoPTS {
                return
            }

            let outputBuffer: CMSampleBuffer
            if accumulatedPauseOffset > .zero {
                guard let shifted = Self.retimedSampleBuffer(sb, subtracting: accumulatedPauseOffset) else {
                    return
                }
                outputBuffer = shifted
            } else {
                outputBuffer = sb
            }

            if videoInput.isReadyForMoreMediaData {
                if videoInput.append(outputBuffer) {
                    lastRawVideoPTS = rawPTS
                    lastAdjustedVideoPTS = adjustedPTS
                    writtenVideoFrames += 1
                }
            }
        }
    }

    /// 兼容旧签名：写入麦克风音频样本。
    public func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        appendMicrophone(sampleBuffer)
    }

    /// 异步写入一帧麦克风音频 `CMSampleBuffer`。
    public func appendMicrophone(_ sampleBuffer: CMSampleBuffer) {
        guard audioMode == .microphoneOnly || audioMode == .systemAndMicrophone,
              !isMicrophoneMuted,
              CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer)
        else {
            return
        }

        let box = SendableSampleBuffer(buffer: sampleBuffer)
        writerQueue.async { [self] in
            let sb = box.buffer
            guard !isStopped, !isWriterPaused, !needsResumeOffsetSync,
                  sessionStarted, assetWriter.status == .writing
            else {
                return
            }

            let rawPTS = CMSampleBufferGetPresentationTimeStamp(sb)
            guard rawPTS.isValid else { return }

            switch audioMode {
            case .microphoneOnly:
                writeAdjustedAudioBuffer(sb, rawPTS: rawPTS)
            case .systemAndMicrophone:
                guard let mixer = audioMixer else { return }
                // 若系统音频停滞超过 80ms（极少数静默空窗），直接写出转换后的麦克风帧，避免人声中断
                let systemStale = !lastSystemAudioArrivalPTS.isValid
                    || CMTimeGetSeconds(CMTimeSubtract(rawPTS, lastSystemAudioArrivalPTS)) > 0.08
                if systemStale {
                    if let converted = mixer.makeConvertedMicrophoneSample(sb) {
                        writeAdjustedAudioBuffer(converted, rawPTS: rawPTS)
                    }
                } else {
                    mixer.pushMicrophone(sb)
                }
            default:
                break
            }
        }
    }

    /// 异步写入一帧系统声音（电脑内录）`CMSampleBuffer`。
    public func appendSystemAudio(_ sampleBuffer: CMSampleBuffer) {
        guard audioMode == .systemAudioOnly || audioMode == .systemAndMicrophone,
              CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer)
        else {
            return
        }

        let box = SendableSampleBuffer(buffer: sampleBuffer)
        writerQueue.async { [self] in
            let sb = box.buffer
            guard !isStopped, !isWriterPaused, !needsResumeOffsetSync,
                  sessionStarted, assetWriter.status == .writing
            else {
                return
            }

            let rawPTS = CMSampleBufferGetPresentationTimeStamp(sb)
            guard rawPTS.isValid else { return }
            lastSystemAudioArrivalPTS = rawPTS

            switch audioMode {
            case .systemAudioOnly:
                writeAdjustedAudioBuffer(sb, rawPTS: rawPTS)
            case .systemAndMicrophone:
                if let mixed = audioMixer?.mixWithSystemAudio(sb) {
                    writeAdjustedAudioBuffer(mixed, rawPTS: rawPTS)
                }
            default:
                break
            }
        }
    }

    private func writeAdjustedAudioBuffer(_ sb: CMSampleBuffer, rawPTS: CMTime) {
        guard let audioInput else { return }
        let adjustedPTS = CMTimeSubtract(rawPTS, accumulatedPauseOffset)
        guard adjustedPTS.isValid, adjustedPTS >= firstAdjustedVideoPTS else { return }
        if lastAdjustedAudioPTS.isValid && adjustedPTS <= lastAdjustedAudioPTS {
            return
        }

        let outputBuffer: CMSampleBuffer
        if accumulatedPauseOffset > .zero {
            guard let shifted = Self.retimedSampleBuffer(sb, subtracting: accumulatedPauseOffset) else {
                return
            }
            outputBuffer = shifted
        } else {
            outputBuffer = sb
        }

        if audioInput.isReadyForMoreMediaData {
            if audioInput.append(outputBuffer) {
                lastAdjustedAudioPTS = adjustedPTS
            }
        }
    }

    private static func retimedSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        subtracting offset: CMTime
    ) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: 0,
            arrayToFill: nil,
            entriesNeededOut: &count
        ) == noErr, count > 0 else {
            return nil
        }

        var timingInfos = [CMSampleTimingInfo](
            repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid),
            count: count
        )
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: count,
            arrayToFill: &timingInfos,
            entriesNeededOut: &count
        ) == noErr else {
            return nil
        }

        for i in 0..<count {
            if timingInfos[i].presentationTimeStamp.isValid {
                timingInfos[i].presentationTimeStamp = CMTimeSubtract(timingInfos[i].presentationTimeStamp, offset)
            }
            if timingInfos[i].decodeTimeStamp.isValid {
                timingInfos[i].decodeTimeStamp = CMTimeSubtract(timingInfos[i].decodeTimeStamp, offset)
            }
        }

        var retimed: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timingInfos,
            sampleBufferOut: &retimed
        )
        return (status == noErr) ? retimed : nil
    }

    /// 排空写队列、封尾 MP4 并返回录制结果；若零帧有效视频则自动清理空文件。
    public func finish() async throws -> RecordingResult {
        let state: (frames: Int, duration: TimeInterval, canFinalize: Bool, statusError: Error?) = await withCheckedContinuation { cont in
            writerQueue.async { [self] in
                if isStopped {
                    cont.resume(returning: (0, 0, false, nil))
                    return
                }
                isStopped = true
                audioMixer?.resetBuffer()

                guard sessionStarted, writtenVideoFrames > 0, assetWriter.status == .writing else {
                    assetWriter.cancelWriting()
                    cont.resume(returning: (writtenVideoFrames, 0, false, assetWriter.error))
                    return
                }

                videoInput.markAsFinished()
                audioInput?.markAsFinished()

                let duration: TimeInterval
                if firstAdjustedVideoPTS.isValid && lastAdjustedVideoPTS.isValid {
                    duration = max(0, CMTimeGetSeconds(CMTimeSubtract(lastAdjustedVideoPTS, firstAdjustedVideoPTS)))
                } else {
                    duration = 0
                }
                cont.resume(returning: (writtenVideoFrames, duration, true, nil))
            }
        }

        guard state.canFinalize else {
            try? FileManager.default.removeItem(at: outputURL)
            if let statusError = state.statusError {
                throw RecordingError.writerFailed(statusError.localizedDescription)
            }
            throw RecordingError.emptyRecording
        }

        await assetWriter.finishWriting()

        if assetWriter.status == .failed {
            try? FileManager.default.removeItem(at: outputURL)
            throw RecordingError.writerFailed(assetWriter.error?.localizedDescription ?? "Unknown writer error")
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: outputURL.path)
        let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return RecordingResult(
            fileURL: outputURL,
            durationSeconds: state.duration,
            fileSizeBytes: sizeBytes
        )
    }

    /// 取消录制并删除未完成的临时文件。
    public func cancel() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writerQueue.async { [self] in
                guard !isStopped else {
                    cont.resume()
                    return
                }
                isStopped = true
                audioMixer?.resetBuffer()
                assetWriter.cancelWriting()
                cont.resume()
            }
        }
        try? FileManager.default.removeItem(at: outputURL)
    }
}
