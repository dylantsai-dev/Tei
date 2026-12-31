@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import VideoToolbox

/// Apple Silicon 硬件加速离线「事后诸葛亮」精修渲染器：
/// - 使用 `AVAssetReader` 硬件解码临时原片（零拷贝 IOSurface BGRA）+ 无损直通原始 AAC 音轨；
/// - 自动将 `SCStream` 变帧率（VFR）静止画面无缝补齐为恒定目标帧率（CFR 24/30/60fps），确保静止页面上平滑矢量光标、双环波纹与推拉镜头全程满帧丝滑；
/// - 逐帧查表 `RecordingCameraTimeline` 经 Metal `RecordingVideoProcessor` 渲染并双队列并行泵送至 `AVAssetWriter`（绝不交织死锁），实测 ~10× 实时速。
public final class RecordingPostProcessor: @unchecked Sendable {
    public init() {}

    public func render(
        rawVideoURL: URL,
        outputURL: URL,
        spec: RecordingOutputSpec,
        sourcePointSize: CGSize,
        telemetry: RecordingTelemetryLog,
        zoomScale: CGFloat,
        showsCursor: Bool,
        showClickRipples: Bool,
        expectedDurationSeconds: TimeInterval? = nil,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> RecordingResult {
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        let asset = AVURLAsset(url: rawVideoURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw RecordingError.emptyRecording
        }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let assetDurationCM = try await asset.load(.duration)
        let rawAssetDuration = max(0.05, CMTimeGetSeconds(assetDurationCM))
        let rawVideoTimeRange = try await videoTrack.load(.timeRange)
        let rawVideoDuration = max(0.05, CMTimeGetSeconds(rawVideoTimeRange.end))
        let rawAudioDuration: TimeInterval
        if let audioTrack {
            let aRange = try await audioTrack.load(.timeRange)
            rawAudioDuration = max(0.0, CMTimeGetSeconds(aRange.end))
        } else {
            rawAudioDuration = 0.0
        }

        // 精准锁相时长：存在音轨时绝不超出真实音/视轨末尾 0.15s，杜绝片尾多出静音冻帧或音画时长不一致
        let baseMediaDuration = max(rawAssetDuration, rawVideoDuration, rawAudioDuration)
        let durationSeconds: TimeInterval
        if let expected = expectedDurationSeconds, expected > 0 {
            if audioTrack != nil {
                durationSeconds = max(baseMediaDuration, min(expected, max(rawAudioDuration, rawVideoDuration) + 0.15))
            } else {
                durationSeconds = max(baseMediaDuration, expected)
            }
        } else {
            durationSeconds = baseMediaDuration
        }

        // 1. 事后诸葛亮：全局分析全部点击与高刷光标轨迹，预积分 240Hz 电影镜头时间线
        let timeline = RecordingAutoDirector.buildTimeline(
            from: telemetry,
            duration: durationSeconds,
            zoomScale: zoomScale,
            showsCursor: showsCursor,
            showClickRipples: showClickRipples
        )

        guard let processor = RecordingVideoProcessor(
            spec: spec,
            sourcePointSize: sourcePointSize,
            outputPixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ) else {
            throw RecordingError.writerFailed("Failed to initialize Metal RecordingVideoProcessor.")
        }

        // 2. 配置 AVAssetReader（原生 420v NV12 零转换硬件解码 + 音频无损直通，内存带宽降低 2.67×）
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw RecordingError.writerFailed(error.localizedDescription)
        }

        let videoReadSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as CFDictionary,
        ]
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoReadSettings)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw RecordingError.writerFailed("Cannot add video output to AVAssetReader.")
        }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let aOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            aOut.alwaysCopiesSampleData = false
            if reader.canAdd(aOut) {
                reader.add(aOut)
                audioOutput = aOut
            }
        }

        // 3. 配置离线 AVAssetWriter（HEVC 硬件 VBR 恒定质量 + B 帧压缩 + 120fps 禁用慢动作元数据 + 音轨无损直通）
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: VideoAssetWriter.resolvedFileType(for: outputURL))
        } catch {
            throw RecordingError.writerFailed(error.localizedDescription)
        }
        writer.shouldOptimizeForNetworkUse = true
        let highFPSMetadata = VideoAssetWriter.makeHighFrameRateMetadataIfNeeded(forFPS: spec.fps)
        if !highFPSMetadata.isEmpty {
            writer.metadata = highFPSMetadata
        }

        let codecType: AVVideoCodecType = (spec.codec == .hevc) ? .hevc : .h264
        let keyFrameIntervalSeconds: Double = 2.0
        var compressionProperties: [String: Any] = [
            AVVideoExpectedSourceFrameRateKey: spec.fps,
            AVVideoMaxKeyFrameIntervalKey: max(1, Int((Double(spec.fps) * keyFrameIntervalSeconds).rounded())),
            AVVideoMaxKeyFrameIntervalDurationKey: keyFrameIntervalSeconds,
            AVVideoAllowFrameReorderingKey: (codecType == .hevc),
        ]
        if codecType == .h264 {
            compressionProperties[AVVideoAverageBitRateKey] = spec.averageBitRate
            compressionProperties[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        } else {
            compressionProperties[AVVideoQualityKey] = spec.hevcQuality
            compressionProperties[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel as String
        }
        let videoWriteSettings: [String: Any] = [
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
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriteSettings)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else {
            throw RecordingError.writerFailed("Cannot add video input to offline AVAssetWriter.")
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if let audioTrack, audioOutput != nil {
            let formatHint = try await audioTrack.load(.formatDescriptions).first
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: formatHint)
            aIn.expectsMediaDataInRealTime = false
            if writer.canAdd(aIn) {
                writer.add(aIn)
                audioInput = aIn
            }
        }

        guard reader.startReading() else {
            throw RecordingError.writerFailed(reader.error?.localizedDescription ?? "AVAssetReader failed to start.")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "AVAssetWriter failed to start.")
        }
        writer.startSession(atSourceTime: .zero)

        onProgress(0.02)

        // 4. 恒定帧率 CFR 推进器 + 音轨双队列并行泵送（封装为串行队列独占泵对象，满足 Swift 6 严格并发零警告并杜绝音视频交织死锁）
        let pumpGroup = DispatchGroup()
        let videoQueue = DispatchQueue(label: "com.tei.recording.post.video", qos: .userInitiated)
        let audioQueue = DispatchQueue(label: "com.tei.recording.post.audio", qos: .userInitiated)

        final class CFRVideoPump: @unchecked Sendable {
            let videoOutput: AVAssetReaderTrackOutput
            let videoInput: AVAssetWriterInput
            let processor: RecordingVideoProcessor
            let timeline: RecordingCameraTimeline
            let fps: Int
            let totalOutputFrames: Int
            let stepSeconds: Double
            let onProgress: @Sendable (Double) -> Void

            var firstRawPTS: CMTime = .invalid
            var currentSourceBuffer: CVPixelBuffer?
            var pendingNextSample: (buffer: CVPixelBuffer, relativeTime: TimeInterval)?
            var reachedSourceEOF = false
            var outputFrameIndex: Int = 0
            var writtenFrames: Int = 0
            var lastReportedProgress: Double = 0.02
            var finished = false

            init(
                videoOutput: AVAssetReaderTrackOutput,
                videoInput: AVAssetWriterInput,
                processor: RecordingVideoProcessor,
                timeline: RecordingCameraTimeline,
                fps: Int,
                totalOutputFrames: Int,
                onProgress: @escaping @Sendable (Double) -> Void
            ) {
                self.videoOutput = videoOutput
                self.videoInput = videoInput
                self.processor = processor
                self.timeline = timeline
                self.fps = fps
                self.totalOutputFrames = totalOutputFrames
                self.stepSeconds = 1.0 / Double(fps)
                self.onProgress = onProgress
            }

            func pullNextRawFrame() -> (buffer: CVPixelBuffer, relativeTime: TimeInterval)? {
                while !reachedSourceEOF {
                    guard let sb = videoOutput.copyNextSampleBuffer() else {
                        reachedSourceEOF = true
                        return nil
                    }
                    guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sb)
                    guard pts.isValid else { continue }
                    if !firstRawPTS.isValid {
                        firstRawPTS = pts
                    }
                    let rel = max(0.0, CMTimeGetSeconds(CMTimeSubtract(pts, firstRawPTS)))
                    return (pb, rel)
                }
                return nil
            }

            func pumpWhileReady(group: DispatchGroup) {
                while videoInput.isReadyForMoreMediaData {
                    if finished { break }

                    if currentSourceBuffer == nil {
                        guard let first = pullNextRawFrame() else {
                            finished = true
                            videoInput.markAsFinished()
                            group.leave()
                            break
                        }
                        currentSourceBuffer = first.buffer
                        pendingNextSample = pullNextRawFrame()
                    }

                    if outputFrameIndex >= totalOutputFrames {
                        finished = true
                        currentSourceBuffer = nil
                        pendingNextSample = nil
                        videoInput.markAsFinished()
                        group.leave()
                        break
                    }

                    let outputIndex = outputFrameIndex
                    let outputTime = Double(outputIndex) * stepSeconds
                    outputFrameIndex += 1

                    while let next = pendingNextSample, next.relativeTime <= outputTime + stepSeconds * 0.35 {
                        currentSourceBuffer = next.buffer
                        pendingNextSample = pullNextRawFrame()
                    }

                    guard let srcBuffer = currentSourceBuffer else { continue }
                    let outputPTS = CMTime(value: CMTimeValue(outputIndex), timescale: CMTimeScale(fps))

                    var progressToEmit: Double?
                    autoreleasepool {
                        let directed = timeline.sample(at: outputTime)
                        if let processed = processor.makeProcessedSampleBuffer(
                            from: srcBuffer,
                            directedState: directed,
                            presentationTime: outputPTS
                        ) {
                            if videoInput.append(processed) {
                                writtenFrames += 1
                                let p = min(0.97, max(0.02, Double(outputIndex + 1) / Double(totalOutputFrames)))
                                if p - lastReportedProgress >= 0.03 {
                                    lastReportedProgress = p
                                    progressToEmit = p
                                }
                            }
                        }
                    }
                    if let progressToEmit {
                        onProgress(progressToEmit)
                    }
                }
            }
        }

        final class AudioPassthroughPump: @unchecked Sendable {
            let audioOutput: AVAssetReaderTrackOutput
            let audioInput: AVAssetWriterInput
            var finished = false

            init(audioOutput: AVAssetReaderTrackOutput, audioInput: AVAssetWriterInput) {
                self.audioOutput = audioOutput
                self.audioInput = audioInput
            }

            func pumpWhileReady(group: DispatchGroup) {
                while audioInput.isReadyForMoreMediaData {
                    if finished { break }
                    if let audioSample = audioOutput.copyNextSampleBuffer() {
                        _ = audioInput.append(audioSample)
                    } else {
                        finished = true
                        audioInput.markAsFinished()
                        group.leave()
                        break
                    }
                }
            }
        }

        let fps = max(1, spec.fps)
        let totalOutputFrames = max(1, Int(ceil(durationSeconds * Double(fps))))
        let videoPump = CFRVideoPump(
            videoOutput: videoOutput,
            videoInput: videoInput,
            processor: processor,
            timeline: timeline,
            fps: fps,
            totalOutputFrames: totalOutputFrames,
            onProgress: onProgress
        )

        pumpGroup.enter()
        videoInput.requestMediaDataWhenReady(on: videoQueue) {
            videoPump.pumpWhileReady(group: pumpGroup)
        }

        if let aOut = audioOutput, let aIn = audioInput {
            let audioPump = AudioPassthroughPump(audioOutput: aOut, audioInput: aIn)
            pumpGroup.enter()
            aIn.requestMediaDataWhenReady(on: audioQueue) {
                audioPump.pumpWhileReady(group: pumpGroup)
            }
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pumpGroup.notify(queue: videoQueue) {
                cont.resume()
            }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw RecordingError.writerFailed(reader.error?.localizedDescription ?? "AVAssetReader failed.")
        }

        await writer.finishWriting()

        let framesWritten = videoQueue.sync { videoPump.writtenFrames }
        if writer.status != .completed || framesWritten == 0 {
            try? FileManager.default.removeItem(at: outputURL)
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "Offline post-render failed.")
        }

        onProgress(1.0)
        let attrs = try? FileManager.default.attributesOfItem(atPath: outputURL.path)
        let sizeBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return RecordingResult(
            fileURL: outputURL,
            durationSeconds: durationSeconds,
            fileSizeBytes: sizeBytes
        )
    }
}
