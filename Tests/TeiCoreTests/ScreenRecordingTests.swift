import AppKit
@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import Testing
@testable import TeiCore

@Suite("ScreenRecording Tests")
struct ScreenRecordingTests {
    private static func makeSampleVideoBuffer(
        width: Int,
        height: Int,
        ptsSeconds: Double,
        lumaFill: UInt8
    ) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary,
            &pixelBuffer
        )
        #expect(status == kCVReturnSuccess)
        let pb = try #require(pixelBuffer)

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        if let yPlane = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            let yBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let yHeight = CVPixelBufferGetHeightOfPlane(pb, 0)
            memset(yPlane, Int32(lumaFill), yBytesPerRow * yHeight)
        }
        if let uvPlane = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            let uvBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            let uvHeight = CVPixelBufferGetHeightOfPlane(pb, 1)
            memset(uvPlane, 128, uvBytesPerRow * uvHeight)
        }

        var formatDesc: CMVideoFormatDescription?
        let descStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescriptionOut: &formatDesc
        )
        #expect(descStatus == noErr)
        let desc = try #require(formatDesc)

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: ptsSeconds, preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: desc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        #expect(sbStatus == noErr)
        return try #require(sampleBuffer)
    }

    @Test("RecordingOutputSpec 保证偶数像素对齐、按画质档位限宽保比例且 HEVC 码率显著低于 H.264")
    func outputSpecComputesEvenDimensionsAndAdaptiveBitrate() {
        // 奇数选区严格偶对齐
        let oddSpec = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 333, height: 217),
            scaleFactor: 1.0,
            quality: .balanced,
            codec: .hevc
        )
        #expect(oddSpec.pixelWidth % 2 == 0)
        #expect(oddSpec.pixelHeight % 2 == 0)
        #expect(oddSpec.pixelWidth == 332)
        #expect(oddSpec.pixelHeight == 216)

        // 5K 屏全屏录制（2560x1440 @2x = 5120x2880）在各档位精准限幅
        let compact = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 2560, height: 1440),
            scaleFactor: 2.0,
            quality: .compact,
            codec: .hevc
        )
        #expect(compact.pixelWidth == 1920)
        #expect(compact.pixelHeight == 1080)
        #expect(compact.fps == 30)

        let balanced = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 2560, height: 1440),
            scaleFactor: 2.0,
            quality: .balanced,
            codec: .hevc
        )
        #expect(balanced.pixelWidth == 2560)
        #expect(balanced.pixelHeight == 1440)
        #expect(balanced.fps == 30)

        let balancedH264 = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 2560, height: 1440),
            scaleFactor: 2.0,
            quality: .balanced,
            codec: .h264
        )
        #expect(balanced.averageBitRate < balancedH264.averageBitRate)

        let high = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 2560, height: 1440),
            scaleFactor: 2.0,
            quality: .original,
            fps: 60,
            codec: .hevc
        )
        #expect(high.pixelWidth == 5120)
        #expect(high.pixelHeight == 2880)
        #expect(high.fps == 60)

        let original30 = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 2560, height: 1440),
            scaleFactor: 2.0,
            quality: .original,
            fps: 30,
            codec: .hevc
        )
        #expect(original30.pixelWidth == 5120)
        #expect(original30.fps == 30)
        #expect(original30.averageBitRate < high.averageBitRate)
    }

    @Test("VideoAssetWriter 暂停/继续自动消除暂停时间空隙，生成无缝连贯的单条 MP4")
    func videoAssetWriterPauseResumeEliminatesTimeGap() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiPauseTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outURL = tempDir.appendingPathComponent("pause-resume.mp4")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let spec = RecordingOutputSpec(
            pixelWidth: 320,
            pixelHeight: 240,
            fps: 30,
            averageBitRate: 900_000,
            codec: .hevc
        )

        let writer = try VideoAssetWriter(outputURL: outURL, spec: spec, audioMode: .none)

        // 第一段：0.00s ~ 0.167s（6 帧）
        for i in 0..<6 {
            let sb = try Self.makeSampleVideoBuffer(width: 320, height: 240, ptsSeconds: Double(i) / 30.0, lumaFill: 60)
            writer.appendVideo(sb)
            try await Task.sleep(for: .milliseconds(8))
        }

        // 暂停期间跳过的帧（1.0s ~ 2.0s）应被彻底忽略
        writer.setPaused(true)
        #expect(writer.isPaused == true)
        for i in 0..<4 {
            let sb = try Self.makeSampleVideoBuffer(width: 320, height: 240, ptsSeconds: 1.0 + Double(i) * 0.25, lumaFill: 120)
            writer.appendVideo(sb)
            try await Task.sleep(for: .milliseconds(5))
        }

        // 恢复录制：原始时钟跳到 5.00s ~ 5.167s（6 帧），输出总时长应约为 ~0.37s 而非 5.17s
        writer.setPaused(false)
        #expect(writer.isPaused == false)
        for i in 0..<6 {
            let sb = try Self.makeSampleVideoBuffer(width: 320, height: 240, ptsSeconds: 5.0 + Double(i) / 30.0, lumaFill: 190)
            writer.appendVideo(sb)
            try await Task.sleep(for: .milliseconds(8))
        }

        let result = try await writer.finish()
        #expect(result.fileSizeBytes > 0)
        #expect(result.durationSeconds > 0.25)
        #expect(result.durationSeconds < 0.80)
    }

    @Test("RealTimeAudioMixer 混音保留正常电平并对高电平软限幅防破音")
    func realTimeAudioMixerMixesAndSoftClipsSafely() {
        let mixed = RealTimeAudioMixer.mixInterleavedSamples(
            system: [0.3, -0.25, 0.85, -0.9],
            mic: [0.4, -0.20, 0.80, -0.9]
        )
        #expect(abs(mixed[0] - 0.7) < 0.001)
        #expect(abs(mixed[1] - (-0.45)) < 0.001)
        #expect(mixed[2] > 0.92 && mixed[2] <= 1.0)
        #expect(mixed[3] < -0.92 && mixed[3] >= -1.0)
    }

    @Test("VideoAssetWriter 真实硬件 HEVC 编码生成可播放 MP4，空录制自动清理临时文件")
    func videoAssetWriterProducesValidHEVCMP4AndCleansUpEmptyRecording() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiRecordingTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outURL = try RecordingFileURLBuilder.makeOutputURL(in: tempDir, prefix: "Tei-Test")
        let spec = RecordingOutputSpec(
            pixelWidth: 320,
            pixelHeight: 240,
            fps: 30,
            averageBitRate: 900_000,
            codec: .hevc
        )

        let writer = try VideoAssetWriter(outputURL: outURL, spec: spec, includeAudio: false)
        for i in 0..<12 {
            let sb = try Self.makeSampleVideoBuffer(
                width: 320,
                height: 240,
                ptsSeconds: Double(i) / 30.0,
                lumaFill: UInt8(40 + i * 15)
            )
            writer.appendVideo(sb)
            try await Task.sleep(for: .milliseconds(10))
        }

        let result = try await writer.finish()
        #expect(FileManager.default.fileExists(atPath: result.fileURL.path))
        #expect(result.fileSizeBytes > 0)
        #expect(result.durationSeconds > 0.30)

        // 通过 AVURLAsset 真实回读视频轨与编码格式
        let asset = AVURLAsset(url: result.fileURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        #expect(videoTracks.count == 1)
        let track = try #require(videoTracks.first)
        let naturalSize = try await track.load(.naturalSize)
        #expect(Int(naturalSize.width) == 320)
        #expect(Int(naturalSize.height) == 240)

        let descriptions = try await track.load(.formatDescriptions)
        let desc = try #require(descriptions.first)
        let codecSubType = CMFormatDescriptionGetMediaSubType(desc)
        #expect(codecSubType == kCMVideoCodecType_HEVC || codecSubType == kCMVideoCodecType_HEVCWithAlpha)

        // 验证同秒防重名追加 -2
        let fixedDate = Date(timeIntervalSince1970: 1_798_000_000)
        let url1 = try RecordingFileURLBuilder.makeOutputURL(in: tempDir, prefix: "Dup", date: fixedDate)
        try Data("x".utf8).write(to: url1)
        let url2 = try RecordingFileURLBuilder.makeOutputURL(in: tempDir, prefix: "Dup", date: fixedDate)
        #expect(url2.lastPathComponent.hasSuffix("-2.mp4"))

        // 验证零帧空录制抛出 emptyRecording 且不残留坏文件
        let emptyURL = tempDir.appendingPathComponent("empty.mp4")
        let emptyWriter = try VideoAssetWriter(outputURL: emptyURL, spec: spec, includeAudio: false)
        do {
            _ = try await emptyWriter.finish()
            Issue.record("Expected emptyRecording error")
        } catch RecordingError.emptyRecording {
            #expect(!FileManager.default.fileExists(atPath: emptyURL.path))
        }
    }

    @Test("旧版缺少 recording 字段与旧 high 档位枚举均向后兼容解码")
    func legacyConfigDecodesDefaultRecordingSettings() throws {
        let legacyJSON = #"{"schemaVersion":1,"general":{"language":"zh-Hans"}}"#
        let decoded = try JSONDecoder().decode(TeiSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.recording == ScreenRecordingSettings.default)
        #expect(decoded.recording.codec == .hevc)
        #expect(decoded.recording.quality == .balanced)
        #expect(decoded.recording.fps == 30)
        #expect(decoded.recording.microphoneEnabled == false)
        #expect(decoded.recording.captureSystemAudio == false)
        #expect(decoded.recording.autoCopyFileToClipboard == true)

        let legacyHighJSON = #"{"schemaVersion":1,"recording":{"quality":"high"}}"#
        let decodedHigh = try JSONDecoder().decode(TeiSettings.self, from: Data(legacyHighJSON.utf8))
        #expect(decodedHigh.recording.quality == .original)
    }

    @Test("录屏准备态红框支持移动与边界约束、开录自动穿透，控制条与防黑边规范完整通过")
    @MainActor
    func recordingPanelsFollowLiquidGlassAndNoBlackEdgeRules() {
        _ = NSApplication.shared

        let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var latestRegion: CGRect?
        let regionFrame = RecordRegionFramePanel(
            captureRectInScreen: CGRect(x: 100, y: 100, width: 400, height: 300),
            screenFrame: screenFrame,
            scaleFactor: 2.0,
            onRegionChanged: { latestRegion = $0 }
        )
        #expect(regionFrame.hasShadow == false)
        // 准备态允许拖动与缩放
        #expect(regionFrame.ignoresMouseEvents == false)
        #expect(regionFrame.canBecomeKey == true)
        #expect(!(regionFrame.collectionBehavior.contains(.canJoinAllSpaces)
                  && regionFrame.collectionBehavior.contains(.moveToActiveSpace)))

        // 移动与越界钳制（顶边允许贴齐 screenFrame.maxY，constrainFrameRect 不得向下压回菜单栏以下）
        regionFrame.applyUpdatedRegion(CGRect(x: 1200, y: 700, width: 400, height: 300))
        #expect(latestRegion == CGRect(x: 1040, y: 600, width: 400, height: 300))
        let topFlushWindowFrame = CGRect(x: 1030, y: 590, width: 420, height: 320)
        #expect(regionFrame.constrainFrameRect(topFlushWindowFrame, to: NSScreen.main) == topFlushWindowFrame)

        // 开录瞬间切换为点击穿透并支持暂停视觉状态
        regionFrame.setRecording(true)
        #expect(regionFrame.ignoresMouseEvents == true)
        #expect(regionFrame.canBecomeKey == false)
        regionFrame.setPaused(true)

        let initial = RecordControlBarPanel.DisplayState(
            isRecording: false,
            isPaused: false,
            isFullScreen: false,
            captureSystemAudio: true,
            microphoneEnabled: true,
            microphoneMuted: false,
            selectedDeviceID: nil,
            selectedDeviceName: "MacBook Pro Microphone",
            elapsedText: "00:00"
        )
        let bar = RecordControlBarPanel(
            anchorRectInScreen: CGRect(x: 200, y: 200, width: 500, height: 350),
            screenFrame: screenFrame,
            initialState: initial,
            callbacks: .init(
                onToggleSystemAudio: {},
                onToggleMicrophone: {},
                onSelectMicrophoneDevice: { _ in },
                onAvailableDevices: { [] },
                onStart: {},
                onTogglePause: {},
                onStop: {},
                onToggleMute: {},
                onCancel: {}
            )
        )
        // 控制条层级必须严格高于录屏红框，拖动红框绝不会压住控制条导致按钮点不到
        #expect(bar.level.rawValue > regionFrame.level.rawValue)
        regionFrame.close()
        #expect(bar.hasShadow == false)
        #expect(!(bar.collectionBehavior.contains(.canJoinAllSpaces)
                  && bar.collectionBehavior.contains(.moveToActiveSpace)))
        #expect(bar.contentView is GlassPanelContainerView)
        if let container = bar.contentView as? GlassPanelContainerView {
            container.layoutSubtreeIfNeeded()
            #expect(container.hitTest(CGPoint(x: 2, y: 2)) == nil)
            #expect(container.hitTest(CGPoint(x: container.bounds.midX, y: container.bounds.midY)) != nil)
        }

        // 跟随移动的选区框更新位置
        let oldOrigin = bar.frame.origin
        bar.updateAnchorRect(CGRect(x: 360, y: 260, width: 500, height: 350))
        #expect(bar.frame.origin != oldOrigin)

        // 切换到录制中与暂停态
        bar.update(RecordControlBarPanel.DisplayState(
            isRecording: true,
            isPaused: true,
            isFullScreen: false,
            captureSystemAudio: true,
            microphoneEnabled: true,
            microphoneMuted: true,
            selectedDeviceID: nil,
            selectedDeviceName: "MacBook Pro Microphone",
            elapsedText: "00:05",
            isZoomedIn: true,
            focusZoomScale: 2.2
        ))
        bar.close()
    }

    @Test("RecordingCameraEngine 临界阻尼弹簧无过冲收敛、防晕死区静稳、边缘零黑边钳制与点击波纹生命周期")
    func cameraEngineSpringDeadzoneZeroBlackEdgeAndRipples() {
        let engine = RecordingCameraEngine(preferredZoomPreset: 2.0, clickRipplesEnabled: true)
        #expect(!engine.isZoomedIn)
        #expect(engine.displayedZoomFactor == 1.0)

        // 1. 在右上极限角落 (0.95, 0.92) 触发聚焦放大：每一步均严格落在 [0,1]x[0,1] 绝不露黑边，且临界阻尼无明显过冲
        let toggled = engine.toggleZoom(atNormalizedCursor: CGPoint(x: 0.95, y: 0.92))
        #expect(toggled.isZoomedIn == true)
        #expect(abs(toggled.targetZoom - 2.0) < 0.001)

        var maxObservedZoom: CGFloat = 1.0
        var t: TimeInterval = 0.0
        var latestState = engine.step(at: t, cursorNormalized: CGPoint(x: 0.95, y: 0.92))
        for _ in 0..<60 {
            t += 1.0 / 60.0
            latestState = engine.step(at: t, cursorNormalized: CGPoint(x: 0.95, y: 0.92))
            maxObservedZoom = max(maxObservedZoom, latestState.currentZoom)
            #expect(latestState.viewportNormalized.minX >= -0.0001)
            #expect(latestState.viewportNormalized.minY >= -0.0001)
            #expect(latestState.viewportNormalized.maxX <= 1.0001)
            #expect(latestState.viewportNormalized.maxY <= 1.0001)
        }
        #expect(abs(latestState.currentZoom - 2.0) < 0.01)
        #expect(maxObservedZoom <= 2.02)
        // 右上角被严密钳制在 (0.5, 0.5, 0.5, 0.5)
        #expect(abs(latestState.viewportNormalized.maxX - 1.0) < 0.005)
        #expect(abs(latestState.viewportNormalized.maxY - 1.0) < 0.005)

        // 2. 防晕死区验证：先定焦到画面正中 (0.5, 0.5)，鼠标在中间 48% 安全区内微动时视口纹丝不动
        _ = engine.toggleZoom(atNormalizedCursor: nil) // 退回全景
        for _ in 0..<60 {
            t += 1.0 / 60.0
            _ = engine.step(at: t, cursorNormalized: CGPoint(x: 0.5, y: 0.5))
        }
        _ = engine.toggleZoom(atNormalizedCursor: CGPoint(x: 0.5, y: 0.5))
        for _ in 0..<60 {
            t += 1.0 / 60.0
            latestState = engine.step(at: t, cursorNormalized: CGPoint(x: 0.5, y: 0.5))
        }
        let settledCenterVP = latestState.viewportNormalized
        // 在死区内（2x 视口宽 0.5，单侧死区 0.12）移动 +0.07：视口必须完全静止不晃动
        for _ in 0..<15 {
            t += 1.0 / 60.0
            latestState = engine.step(at: t, cursorNormalized: CGPoint(x: 0.57, y: 0.55))
        }
        #expect(abs(latestState.viewportNormalized.minX - settledCenterVP.minX) < 0.001)
        #expect(abs(latestState.viewportNormalized.minY - settledCenterVP.minY) < 0.001)

        // 鼠标移出死区（移到 0.80）后镜头应柔和右移跟焦
        for _ in 0..<40 {
            t += 1.0 / 60.0
            latestState = engine.step(at: t, cursorNormalized: CGPoint(x: 0.80, y: 0.50))
        }
        #expect(latestState.viewportNormalized.minX > settledCenterVP.minX + 0.10)

        // 3. 点击波纹触发、动画推进与自动过期清理
        let clickTime = t
        engine.triggerClickRipple(atNormalizedPoint: CGPoint(x: 0.5, y: 0.5), kind: .left, at: clickTime)
        engine.triggerClickRipple(atNormalizedPoint: CGPoint(x: 0.6, y: 0.6), kind: .right, at: clickTime)
        let midRipple = engine.step(at: clickTime + 0.12, cursorNormalized: CGPoint(x: 0.80, y: 0.50))
        #expect(midRipple.ripples.count == 2)
        #expect(midRipple.ripples[0].progress > 0.2 && midRipple.ripples[0].progress < 0.3)
        #expect(engine.needsAnimationTick(at: clickTime + 0.12) == true)

        let afterExpire = engine.step(at: clickTime + RecordingCameraEngine.rippleDuration + 0.05, cursorNormalized: CGPoint(x: 0.80, y: 0.50))
        #expect(afterExpire.ripples.isEmpty)

        // 4. 步进调节倍率与越界退回全景
        let steppedUp = engine.adjustZoom(by: 0.3, atNormalizedCursor: nil)
        #expect(steppedUp.isZoomedIn && abs(steppedUp.targetZoom - 2.3) < 0.01)
        let steppedBack = engine.adjustZoom(by: -1.5, atNormalizedCursor: nil)
        #expect(!steppedBack.isZoomedIn && abs(steppedBack.targetZoom - 1.0) < 0.01)
    }

    @Test("RecordingVideoProcessor Metal/CI GPU 实时 Lanczos 放大、点击波纹像素精准叠加并真实写入 HEVC MP4")
    func videoProcessorRendersZoomRipplesAndEncodesRealHEVC() async throws {
        // 构造 640x480 32BGRA 测试帧：深灰底色 + 右上象限中心 (0.75, 0.75) 处绘 80x80 亮绿目标方块（左下原点）
        let srcW = 640
        let srcH = 480
        var srcPB: CVPixelBuffer?
        let pbAttrs: [CFString: Any] = [
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        #expect(CVPixelBufferCreate(
            kCFAllocatorDefault, srcW, srcH, kCVPixelFormatType_32BGRA, pbAttrs as CFDictionary, &srcPB
        ) == kCVReturnSuccess)
        let sourceBuffer = try #require(srcPB)

        CVPixelBufferLockBaseAddress(sourceBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(sourceBuffer) {
            let bpr = CVPixelBufferGetBytesPerRow(sourceBuffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for yTop in 0..<srcH {
                // 左下原点 yBottom = srcH - 1 - yTop；(0.75, 0.75) 对应 x=480, yBottom=360 -> yTop=120
                for x in 0..<srcW {
                    let offset = yTop * bpr + x * 4
                    let inGreenSquare = (abs(x - 480) <= 40 && abs(yTop - 120) <= 40)
                    if inGreenSquare {
                        ptr[offset + 0] = 35   // B
                        ptr[offset + 1] = 235  // G
                        ptr[offset + 2] = 35   // R
                        ptr[offset + 3] = 255  // A
                    } else {
                        ptr[offset + 0] = 30
                        ptr[offset + 1] = 30
                        ptr[offset + 2] = 34
                        ptr[offset + 3] = 255
                    }
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(sourceBuffer, [])

        func sampleBGRA(_ pb: CVPixelBuffer, x: Int, yTop: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(pb) else { return (0, 0, 0) }
            let bpr = CVPixelBufferGetBytesPerRow(pb)
            let p = base.assumingMemoryBound(to: UInt8.self)
            let off = yTop * bpr + x * 4
            return (p[off + 2], p[off + 1], p[off + 0])
        }

        let spec = RecordingOutputSpec(
            pixelWidth: 320,
            pixelHeight: 240,
            fps: 30,
            averageBitRate: 1_200_000,
            codec: .hevc
        )
        let processor = try #require(RecordingVideoProcessor(spec: spec, sourcePointSize: CGSize(width: 320, height: 240)))

        // 1. 1.0× 全景态：输出中心 (160, 120) 应为深灰底色
        let overviewState = RecordingCameraEngine.FrameState(
            viewportNormalized: CGRect(x: 0, y: 0, width: 1, height: 1),
            currentZoom: 1.0,
            isZoomedIn: false,
            targetZoomPreset: 2.0,
            ripples: [],
            isAnimating: false
        )
        let overviewPB = try #require(processor.renderPixelBuffer(from: sourceBuffer, state: overviewState))
        let overviewCenter = sampleBGRA(overviewPB, x: 160, yTop: 120)
        #expect(overviewCenter.g < 60 && overviewCenter.r < 60)

        // 2. 2.0× 聚焦右上象限 (0.5, 0.5, 0.5, 0.5)：原本位于 (0.75, 0.75) 的亮绿方块必须精准落在输出正中心 (160, 120)
        let zoomedState = RecordingCameraEngine.FrameState(
            viewportNormalized: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
            currentZoom: 2.0,
            isZoomedIn: true,
            targetZoomPreset: 2.0,
            ripples: [],
            isAnimating: false
        )
        let zoomedPB = try #require(processor.renderPixelBuffer(from: sourceBuffer, state: zoomedState))
        let zoomedCenter = sampleBGRA(zoomedPB, x: 160, yTop: 120)
        #expect(zoomedCenter.g > 180 && zoomedCenter.r < 85)

        // 3. 点击波纹叠加验证：在 (0.5, 0.5) 触发左键波纹 (progress = 0.25)，圆环半径处呈现明亮蓝光像素，远处保持深灰
        let rippleState = RecordingCameraEngine.FrameState(
            viewportNormalized: CGRect(x: 0, y: 0, width: 1, height: 1),
            currentZoom: 1.0,
            isZoomedIn: false,
            targetZoomPreset: 2.0,
            ripples: [RecordingRippleSnapshot(originNormalized: CGPoint(x: 0.5, y: 0.5), progress: 0.25, kind: .left)],
            isAnimating: true
        )
        let ripplePB = try #require(processor.renderPixelBuffer(from: sourceBuffer, state: rippleState))
        var maxBlueOnRing: UInt8 = 0
        for dx in 10...26 {
            let px = sampleBGRA(ripplePB, x: 160 + dx, yTop: 120)
            maxBlueOnRing = max(maxBlueOnRing, px.b)
        }
        let farCorner = sampleBGRA(ripplePB, x: 10, yTop: 10)
        #expect(maxBlueOnRing > 140)
        #expect(farCorner.b < 60)

        // 4. 真实串联 RecordingCameraEngine + RecordingVideoProcessor + VideoAssetWriter 写出可播放 HEVC MP4
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiZoomEncode-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let outURL = tempDir.appendingPathComponent("zoom-ripple.mp4")
        let writer = try VideoAssetWriter(outputURL: outURL, spec: spec, audioMode: .none)
        let engine = RecordingCameraEngine(preferredZoomPreset: 2.0, clickRipplesEnabled: true)
        _ = engine.toggleZoom(atNormalizedCursor: CGPoint(x: 0.75, y: 0.75))
        engine.triggerClickRipple(atNormalizedPoint: CGPoint(x: 0.75, y: 0.75), kind: .left, at: 0.05)

        for i in 0..<15 {
            let sec = Double(i) / 30.0
            let state = engine.step(at: sec, cursorNormalized: CGPoint(x: 0.75, y: 0.75))
            let pts = CMTime(seconds: sec, preferredTimescale: 600)
            let sb = try #require(processor.makeProcessedSampleBuffer(
                from: sourceBuffer,
                state: state,
                presentationTime: pts
            ))
            writer.appendVideo(sb)
            try await Task.sleep(for: .milliseconds(6))
        }

        let result = try await writer.finish()
        #expect(FileManager.default.fileExists(atPath: result.fileURL.path))
        #expect(result.fileSizeBytes > 0)
        #expect(result.durationSeconds > 0.35)
    }

    @Test("RecordingAutoDirector 事后诸葛亮：提前 0.28s 预推镜、连点合并跨区滑翔、静默退全景与零相位平滑光标锚定")
    func autoDirectorAnticipationMergeAndIdleReturn() throws {
        // 构造带高频人手微抖的 60Hz 光标轨迹 + 两次跨区点击（t=2.0s 左下 (0.2, 0.2)，t=3.2s 右上 (0.8, 0.8)）
        let duration: TimeInterval = 7.0
        var samples: [CursorTelemetrySample] = []
        let totalSteps = Int(duration * 60.0)
        for i in 0...totalSteps {
            let t = Double(i) / 60.0
            let basePos: CGPoint
            if t < 2.4 {
                basePos = CGPoint(x: 0.20, y: 0.20)
            } else if t < 3.0 {
                let frac = CGFloat((t - 2.4) / 0.6)
                basePos = CGPoint(x: 0.20 + 0.60 * frac, y: 0.20 + 0.60 * frac)
            } else {
                basePos = CGPoint(x: 0.80, y: 0.80)
            }
            // 叠加交替 ±0.012 高频手颤抖动（检验零相位平滑滤波能力）
            let jitter: CGFloat = (i % 2 == 0) ? 0.012 : -0.012
            samples.append(CursorTelemetrySample(
                time: t,
                position: CGPoint(x: basePos.x + jitter, y: basePos.y - jitter)
            ))
        }

        let clicks = [
            ClickTelemetryEvent(time: 2.0, position: CGPoint(x: 0.20, y: 0.20), kind: .left),
            // 50ms 硬件微抖重复点击应自动去噪
            ClickTelemetryEvent(time: 2.05, position: CGPoint(x: 0.202, y: 0.201), kind: .left),
            ClickTelemetryEvent(time: 3.2, position: CGPoint(x: 0.80, y: 0.80), kind: .right),
        ]
        let log = RecordingTelemetryLog(cursorSamples: samples, clickEvents: clicks)

        let timeline = RecordingAutoDirector.buildTimeline(
            from: log,
            duration: duration,
            zoomScale: 2.0,
            showsCursor: true,
            showClickRipples: true
        )
        #expect(timeline.clicks.count == 2)

        // 1. 开场静止时在 1.0x 全景
        let atStart = timeline.sample(at: 0.5)
        #expect(abs(atStart.currentZoom - 1.0) < 0.01)

        // 2. 提前 0.28s 预推镜验证：点击发生在 2.0s，但在 t=1.88s 时镜头已提前明显推近（> 1.2x）
        let beforeClick = timeline.sample(at: 1.88)
        #expect(beforeClick.currentZoom > 1.20)

        // 3. t=2.0s 点击瞬间：光标严格钉死在真实点击点 (0.20, 0.20) 且点击波纹生效、微按压启动
        let atClick1 = timeline.sample(at: 2.0)
        let cursor1 = try #require(atClick1.cursorNormalized)
        #expect(abs(cursor1.x - 0.20) < 0.002 && abs(cursor1.y - 0.20) < 0.002)
        #expect(atClick1.ripples.count == 1)

        // 4. t=2.6s 位于两次点击之间（间隔 1.2s <= 2.6s）：合并为同一特写段，跨屏滑翔时柔和呼吸缩放（> 1.55x）绝不抽风退全景
        let betweenClicks = timeline.sample(at: 2.6)
        #expect(betweenClicks.currentZoom > 1.55 && betweenClicks.currentZoom <= 2.02)

        // 5. t=3.5s 跨区云台滑翔到位：聚焦右上 (0.80, 0.80)，且全程零黑边
        let afterClick2 = timeline.sample(at: 3.6)
        #expect(afterClick2.currentZoom > 1.90)
        #expect(afterClick2.viewportNormalized.midX > 0.65 && afterClick2.viewportNormalized.midY > 0.65)
        #expect(afterClick2.viewportNormalized.maxX <= 1.0001 && afterClick2.viewportNormalized.maxY <= 1.0001)

        // 6. t=6.6s（末次点击后静默 3.4s）：优雅退回 1.0x 全景
        let idleReturn = timeline.sample(at: 6.6)
        #expect(abs(idleReturn.currentZoom - 1.0) < 0.02)

        // 7. 零相位双向平滑确实大幅压低非点击区的高频抖动（原抖动振幅 0.012 -> 平滑后 < 0.003）
        let smoothA = try #require(timeline.sample(at: 0.60).cursorNormalized)
        let smoothB = try #require(timeline.sample(at: 0.60 + 1.0 / 60.0).cursorNormalized)
        #expect(abs(smoothA.x - smoothB.x) < 0.003)
    }

    @Test("RecordingPostProcessor 离线 10x 硬件精修：VFR 静止原片补齐恒定帧率、精确放大目标与叠加高清矢量光标")
    func postProcessorOfflineHardwareRenderAndCFRStaticFrames() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiPostDirectorTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        // 1. 先写出一条仅 4 帧（0.0s ~ 0.1s）的稀疏 VFR 640x480 HEVC 临时原片（右上 (0.75, 0.75) 处含亮绿目标块）
        let srcW = 640
        let srcH = 480
        var srcPB: CVPixelBuffer?
        let pbAttrs: [CFString: Any] = [
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        #expect(CVPixelBufferCreate(
            kCFAllocatorDefault, srcW, srcH, kCVPixelFormatType_32BGRA, pbAttrs as CFDictionary, &srcPB
        ) == kCVReturnSuccess)
        let sourceBuffer = try #require(srcPB)

        CVPixelBufferLockBaseAddress(sourceBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(sourceBuffer) {
            let bpr = CVPixelBufferGetBytesPerRow(sourceBuffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for yTop in 0..<srcH {
                for x in 0..<srcW {
                    let off = yTop * bpr + x * 4
                    let inGreen = (abs(x - 480) <= 50 && abs(yTop - 120) <= 50)
                    ptr[off + 0] = inGreen ? 30 : 28
                    ptr[off + 1] = inGreen ? 235 : 28
                    ptr[off + 2] = inGreen ? 30 : 32
                    ptr[off + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(sourceBuffer, [])

        var fmtDesc: CMVideoFormatDescription?
        #expect(CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: sourceBuffer, formatDescriptionOut: &fmtDesc
        ) == noErr)
        let desc = try #require(fmtDesc)

        let rawURL = tempDir.appendingPathComponent("raw.mp4")
        let rawSpec = RecordingOutputSpec(pixelWidth: srcW, pixelHeight: srcH, fps: 30, averageBitRate: 4_000_000, codec: .hevc)
        let rawWriter = try VideoAssetWriter(outputURL: rawURL, spec: rawSpec, audioMode: .none)
        for i in 0..<4 {
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(seconds: Double(i) / 30.0, preferredTimescale: 600),
                decodeTimeStamp: .invalid
            )
            var sb: CMSampleBuffer?
            #expect(CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: sourceBuffer,
                formatDescription: desc,
                sampleTiming: &timing,
                sampleBufferOut: &sb
            ) == noErr)
            if let sb { rawWriter.appendVideo(sb) }
            try await Task.sleep(for: .milliseconds(8))
        }
        _ = try await rawWriter.finish()

        // 2. 遥测日志在 t=0.55s 点击右上亮绿目标块 (0.75, 0.75)，总期望时长 1.2s（后半段屏幕完全静止）
        let telemetry = RecordingTelemetryLog(
            cursorSamples: [
                CursorTelemetrySample(time: 0.0, position: CGPoint(x: 0.25, y: 0.25)),
                CursorTelemetrySample(time: 0.55, position: CGPoint(x: 0.75, y: 0.75)),
                CursorTelemetrySample(time: 1.2, position: CGPoint(x: 0.75, y: 0.75)),
            ],
            clickEvents: [
                ClickTelemetryEvent(time: 0.55, position: CGPoint(x: 0.75, y: 0.75), kind: .left),
            ]
        )

        let finalURL = tempDir.appendingPathComponent("final-directed.mp4")
        let outSpec = RecordingOutputSpec(pixelWidth: 320, pixelHeight: 240, fps: 30, averageBitRate: 1_500_000, codec: .hevc)
        let progressLog = OSAllocatedUnfairLock<[Double]>(initialState: [])
        let postProcessor = RecordingPostProcessor()
        let finalResult = try await postProcessor.render(
            rawVideoURL: rawURL,
            outputURL: finalURL,
            spec: outSpec,
            sourcePointSize: CGSize(width: 320, height: 240),
            telemetry: telemetry,
            zoomScale: 2.0,
            showsCursor: true,
            showClickRipples: true,
            expectedDurationSeconds: 1.2,
            onProgress: { p in progressLog.withLock { $0.append(p) } }
        )

        #expect(FileManager.default.fileExists(atPath: finalResult.fileURL.path))
        #expect(finalResult.fileSizeBytes > 0)
        #expect(finalResult.durationSeconds >= 1.15)
        let reportedProgress = progressLog.withLock { $0 }
        #expect(reportedProgress.last == 1.0)

        // 3. 回读成品 MP4：尺寸精确 320x240，且 t=0.75s（放大聚焦态）画面正中心呈现目标亮绿
        let asset = AVURLAsset(url: finalResult.fileURL)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let natSize = try await track.load(.naturalSize)
        #expect(Int(natSize.width) == 320 && Int(natSize.height) == 240)
        let loadedDuration = CMTimeGetSeconds(try await asset.load(.duration))
        #expect(loadedDuration >= 1.0)

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        let cgFrame = try gen.copyCGImage(at: CMTime(seconds: 0.75, preferredTimescale: 600), actualTime: nil)

        // 采样中心偏左 18px 处（避开正中心叠绘的矢量黑箭头与波纹），应为被 2x 放大至画面中央的亮绿目标块
        let rep = NSBitmapImageRep(cgImage: cgFrame)
        let greenPx = try #require(rep.colorAt(x: 142, y: 120))
        #expect(greenPx.greenComponent > 0.65 && greenPx.redComponent < 0.35)
    }

    @Test("GlassToastPresenter 进度胶囊原地平滑刷新与旧配置向后兼容 autoFollowEnabled")
    @MainActor
    func progressToastAndLegacyAutoFollowCompatibility() throws {
        let legacyJSON = #"{"schemaVersion":1,"recording":{"quality":"balanced","fps":30}}"#
        let decoded = try JSONDecoder().decode(TeiSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.recording.autoFollowEnabled == true)
        #expect(decoded.recording.showClickRipples == true)
        #expect(abs(decoded.recording.zoomScale - 2.0) < 0.01)

        let presenter = GlassToastPresenter()
        presenter.showProgress(symbolName: "sparkles", message: "正在智能精修镜头 20%…", progress: 0.2)
        presenter.showProgress(symbolName: "sparkles", message: "正在智能精修镜头 80%…", progress: 0.8)
        presenter.dismissImmediately()
    }

    @Test("高速跨屏连续操作：每次点击瞬间目标点必落入缩放视口内、退全景锁焦心零横漂、解析弹簧零过冲")
    func fastCrossScreenClicksAlwaysStayFramedAndZoomOutZeroDrift() {
        // 模拟极快跨屏操作：0.45s 内从左上 (0.15, 0.85) 甩到右下 (0.85, 0.15)，再 0.45s 甩到左下 (0.20, 0.20)
        let duration: TimeInterval = 5.2
        let keyPoints: [(TimeInterval, CGPoint)] = [
            (0.00, CGPoint(x: 0.50, y: 0.50)),
            (0.85, CGPoint(x: 0.15, y: 0.85)),
            (1.00, CGPoint(x: 0.15, y: 0.85)),
            (1.30, CGPoint(x: 0.85, y: 0.15)),
            (1.45, CGPoint(x: 0.85, y: 0.15)),
            (1.75, CGPoint(x: 0.20, y: 0.20)),
            (1.90, CGPoint(x: 0.20, y: 0.20)),
            (5.20, CGPoint(x: 0.20, y: 0.20)),
        ]
        var samples: [CursorTelemetrySample] = []
        for i in 0...Int(duration * 60) {
            let t = Double(i) / 60.0
            var pos = keyPoints[0].1
            for k in 0..<(keyPoints.count - 1) {
                let (t0, p0) = keyPoints[k]
                let (t1, p1) = keyPoints[k + 1]
                if t >= t0 && t <= t1 {
                    let frac = t1 > t0 ? CGFloat((t - t0) / (t1 - t0)) : 0
                    pos = CGPoint(x: p0.x + (p1.x - p0.x) * frac, y: p0.y + (p1.y - p0.y) * frac)
                    break
                }
            }
            samples.append(CursorTelemetrySample(time: t, position: pos))
        }

        let clicks = [
            ClickTelemetryEvent(time: 1.00, position: CGPoint(x: 0.15, y: 0.85), kind: .left),
            ClickTelemetryEvent(time: 1.45, position: CGPoint(x: 0.85, y: 0.15), kind: .left),
            ClickTelemetryEvent(time: 1.90, position: CGPoint(x: 0.20, y: 0.20), kind: .left),
        ]
        let timeline = RecordingAutoDirector.buildTimeline(
            from: RecordingTelemetryLog(cursorSamples: samples, clickEvents: clicks),
            duration: duration,
            zoomScale: 2.0,
            showsCursor: true,
            showClickRipples: true
        )

        // 核心验收：哪怕间隔仅 0.45s 跨越对角 99% 屏幕距离，三次点击瞬间目标点都已稳稳落入当前可见视口内！
        for click in clicks {
            let frame = timeline.sample(at: click.time)
            #expect(frame.currentZoom > 1.35)
            #expect(frame.viewportNormalized.contains(click.position))
        }

        // 解析临界阻尼弹簧验证：全段零明显过冲（最大倍率 <= 2.02）
        let maxZoom = timeline.frames.map(\.zoom).max() ?? 1.0
        #expect(maxZoom <= 2.02)

        // 退回全景阶段（t = 3.55s ~ 4.40s）：左下角 (0, 0) 被行程中心稳稳锁住向外展开，绝不横漂甩动
        let zoomOutMid = timeline.sample(at: 3.70)
        #expect(zoomOutMid.viewportNormalized.minX < 0.05 && zoomOutMid.viewportNormalized.minY < 0.05)
        let settledEnd = timeline.sample(at: 4.80)
        #expect(abs(settledEnd.currentZoom - 1.0) < 0.02)
    }

    @Test("120Hz 高刷录制全链路：FPS 归一化、次线性码率控制、真实 HEVC/H.264 120fps 硬件编码与 CFR 120fps 离线精修")
    func highRefresh120FPSFullPipeline() async throws {
        #expect(ScreenRecordingSettings.supportedFPS == [24, 30, 60, 120])
        #expect(ScreenRecordingSettings.normalizeFPS(24) == 24)
        #expect(ScreenRecordingSettings.normalizeFPS(30) == 30)
        #expect(ScreenRecordingSettings.normalizeFPS(60) == 60)
        #expect(ScreenRecordingSettings.normalizeFPS(90) == 60)
        #expect(ScreenRecordingSettings.normalizeFPS(120) == 120)
        #expect(ScreenRecordingSettings.normalizeFPS(144) == 120)

        let spec30 = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 1512, height: 982),
            scaleFactor: 2.0,
            quality: .balanced,
            fps: 30,
            codec: .hevc
        )
        let spec60 = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 1512, height: 982),
            scaleFactor: 2.0,
            quality: .balanced,
            fps: 60,
            codec: .hevc
        )
        let spec120 = RecordingOutputSpec.compute(
            sourcePointSize: CGSize(width: 1512, height: 982),
            scaleFactor: 2.0,
            quality: .balanced,
            fps: 120,
            codec: .hevc
        )
        #expect(spec60.preferredFileExtension == "mp4")
        #expect(spec120.fps == 120)
        #expect(spec120.preferredFileExtension == "mov")
        #expect(spec30.averageBitRate < spec60.averageBitRate)
        #expect(spec60.averageBitRate < spec120.averageBitRate)
        // 次线性码率控制：120fps 码率严格低于 30fps 的 3 倍，避免文件体积 4x 膨胀
        #expect(spec120.averageBitRate < spec30.averageBitRate * 3)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Tei120FPSTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let built120URL = try RecordingFileURLBuilder.makeOutputURL(
            in: tempDir,
            prefix: "Tei-Rec",
            fileExtension: spec120.preferredFileExtension
        )
        #expect(built120URL.pathExtension == "mov")

        // 1. 真实 120fps HEVC VBR 硬件写入 .mov（24 帧 = 0.20s），验证写入 full-frame-rate-playback-intent 元数据防 QuickTime 慢动作
        let rawURL = tempDir.appendingPathComponent("raw-120fps.mov")
        let rawSpec = RecordingOutputSpec(pixelWidth: 320, pixelHeight: 240, fps: 120, averageBitRate: 3_000_000, hevcQuality: 0.65, codec: .hevc)
        let writer = try VideoAssetWriter(outputURL: rawURL, spec: rawSpec, audioMode: .none)
        for i in 0..<24 {
            let sb = try Self.makeSampleVideoBuffer(width: 320, height: 240, ptsSeconds: Double(i) / 120.0, lumaFill: UInt8(80 + (i % 40)))
            writer.appendVideo(sb)
        }
        let rawResult = try await writer.finish()
        #expect(rawResult.fileSizeBytes > 0)

        // 2. 离线智能跟拍精修走全 NV12 (420v) + HEVC VBR + B 帧输出真正恒定 120fps CFR .mov（0.50s -> 60 帧）
        let finalURL = tempDir.appendingPathComponent("post-120fps.mov")
        let outSpec = RecordingOutputSpec(pixelWidth: 320, pixelHeight: 240, fps: 120, averageBitRate: 2_400_000, hevcQuality: 0.62, codec: .hevc)
        let telemetry = RecordingTelemetryLog(
            cursorSamples: [
                CursorTelemetrySample(time: 0.0, position: CGPoint(x: 0.3, y: 0.3)),
                CursorTelemetrySample(time: 0.25, position: CGPoint(x: 0.7, y: 0.7)),
                CursorTelemetrySample(time: 0.50, position: CGPoint(x: 0.7, y: 0.7)),
            ],
            clickEvents: [
                ClickTelemetryEvent(time: 0.25, position: CGPoint(x: 0.7, y: 0.7), kind: .left),
            ]
        )
        let postResult = try await RecordingPostProcessor().render(
            rawVideoURL: rawURL,
            outputURL: finalURL,
            spec: outSpec,
            sourcePointSize: CGSize(width: 320, height: 240),
            telemetry: telemetry,
            zoomScale: 2.0,
            showsCursor: true,
            showClickRipples: true,
            expectedDurationSeconds: 0.50
        )
        #expect(postResult.fileSizeBytes > 0)

        let asset = AVURLAsset(url: finalURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let nominalFPS = try await track.load(.nominalFrameRate)
        #expect(nominalFPS >= 115.0 && nominalFPS <= 125.0)
        let loadedDuration = CMTimeGetSeconds(try await asset.load(.duration))
        #expect(abs(loadedDuration - 0.50) < 0.05)

        if #available(macOS 15.0, *) {
            let metadata = try await asset.load(.metadata)
            let intentItem = metadata.first {
                ($0.key as? String) == AVMetadataKey.quickTimeMetadataKeyFullFrameRatePlaybackIntent.rawValue
            }
            let intentNumber = try await intentItem?.load(.numberValue)
            #expect(intentNumber?.intValue == 1)
        }

        // 3. 同步验证 H.264 High AutoLevel 120fps 硬件编码正常写入
        let h264URL = tempDir.appendingPathComponent("h264-120fps.mp4")
        let h264Spec = RecordingOutputSpec(pixelWidth: 640, pixelHeight: 360, fps: 120, averageBitRate: 4_000_000, codec: .h264)
        let h264Writer = try VideoAssetWriter(outputURL: h264URL, spec: h264Spec, audioMode: .none)
        for i in 0..<12 {
            let sb = try Self.makeSampleVideoBuffer(width: 640, height: 360, ptsSeconds: Double(i) / 120.0, lumaFill: 110)
            h264Writer.appendVideo(sb)
        }
        let h264Result = try await h264Writer.finish()
        #expect(h264Result.fileSizeBytes > 0)
    }

    @Test("F2 全屏智能录屏快捷键配置正确，且智能跟拍开启时自动解除选框红框限制、关闭时无缝恢复原红框选区")
    @MainActor
    func autoFollowUnconstrainedFullScreenAndF2HotKey() {
        #expect(AppConfiguration.recordHotKey.displayLabel == "F2")
        #expect(AppConfiguration.recordHotKey.id != AppConfiguration.captureHotKey.id)

        let display = DisplayTarget(
            displayID: CGMainDisplayID(),
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            scaleFactor: 2.0
        )
        let sel = CaptureSelection(
            rectInView: CGRect(x: 200, y: 200, width: 520, height: 340),
            rectInScreen: CGRect(x: 200, y: 200, width: 520, height: 340),
            viewSize: display.frame.size
        )

        // 1. 即使从 F1 拉框进入，只要「智能跟拍」开启，就立即释放选框限制（全屏跟拍、不显示红框）
        var settings = ScreenRecordingSettings.default
        settings.autoFollowEnabled = true
        let coordinator = ScreenRecordingCoordinator()
        coordinator.prepare(
            request: RecordingRequest(displayTarget: display, mode: .region(sel), settings: settings),
            onSettingsChanged: { _ in },
            completion: { _ in }
        )
        #expect(coordinator.effectiveMode == .fullScreen)
        #expect(coordinator.isShowingRegionFrame == false)

        // 2. 准备态关闭「智能跟拍」→ 立即无缝恢复原红框局部选区
        coordinator.setAutoFollowEnabledForReady(false)
        #expect(coordinator.effectiveMode == .region(sel))
        #expect(coordinator.isShowingRegionFrame == true)

        // 3. 再次打开「智能跟拍」→ 红框自动隐藏、重回全屏自由跟拍
        coordinator.setAutoFollowEnabledForReady(true)
        #expect(coordinator.effectiveMode == .fullScreen)
        #expect(coordinator.isShowingRegionFrame == false)
        coordinator.cancel()

        // 4. F2 直达全屏入口无论是否开启智能跟拍都保持全屏且绝不冒出红框
        coordinator.prepare(
            request: RecordingRequest(displayTarget: display, mode: .fullScreen, settings: settings),
            onSettingsChanged: { _ in },
            completion: { _ in }
        )
        #expect(coordinator.effectiveMode == .fullScreen)
        #expect(coordinator.isShowingRegionFrame == false)
        coordinator.setAutoFollowEnabledForReady(false)
        #expect(coordinator.effectiveMode == .fullScreen)
        #expect(coordinator.isShowingRegionFrame == false)
        coordinator.cancel()
    }

    @Test("Cap 风格全屏/窗口/区域一键切换、悬停选窗 Z 序命中、3-2-1 液态玻璃倒计时防黑边、控制条自由拖动与 sRGB 1-13-1 纯黑还原")
    @MainActor
    func capAlignedTargetPickerCountdownDraggableBarAndPureBlackColorFidelity() async throws {
        // 1. 窗口 Z 序枚举与点击命中（自动过滤自身进程）
        let display = DisplayTarget(
            displayID: CGMainDisplayID(),
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            scaleFactor: 2.0
        )
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let rawList: [[String: Any]] = [
            [
                kCGWindowOwnerPID as String: Int32(ownPID),
                kCGWindowLayer as String: 0,
                kCGWindowAlpha as String: 1.0,
                kCGWindowIsOnscreen as String: true,
                kCGWindowOwnerName as String: "Tei",
                kCGWindowNumber as String: 10,
                kCGWindowBounds as String: CGRect(x: 0, y: 0, width: 1512, height: 982).dictionaryRepresentation,
            ],
            [
                kCGWindowOwnerPID as String: Int32(9001),
                kCGWindowLayer as String: 0,
                kCGWindowAlpha as String: 1.0,
                kCGWindowIsOnscreen as String: true,
                kCGWindowOwnerName as String: "Safari",
                kCGWindowName as String: "Cap Demo",
                kCGWindowNumber as String: 201,
                kCGWindowBounds as String: CGRect(x: 120, y: 100, width: 900, height: 640).dictionaryRepresentation,
            ],
            [
                kCGWindowOwnerPID as String: Int32(9002),
                kCGWindowLayer as String: 0,
                kCGWindowAlpha as String: 1.0,
                kCGWindowIsOnscreen as String: true,
                kCGWindowOwnerName as String: "Finder",
                kCGWindowName as String: "Desktop",
                kCGWindowNumber as String: 202,
                kCGWindowBounds as String: CGRect(x: 60, y: 60, width: 1200, height: 760).dictionaryRepresentation,
            ],
        ]
        let targets = RecordWindowPickerPanel.windowTargets(
            from: rawList,
            excludingPID: ownPID,
            displayFrame: display.frame,
            primaryDisplayHeight: 982
        )
        #expect(targets.count == 2)
        #expect(targets[0].windowID == 201)
        #expect(targets[0].displayTitle == "Safari — Cap Demo")
        // 重叠区域严格命中 Z 序更靠前的 Safari 窗口
        let hit = RecordWindowPickerPanel.hitWindow(atScreenPoint: CGPoint(x: 300, y: 500), in: targets)
        #expect(hit?.windowID == 201)

        // 2. 统一准备态全屏 -> 窗口（选窗态 & 锁定态）-> 区域（自动生成居中红框）-> 倒计时开关切换
        var lastSettings = ScreenRecordingSettings.default
        #expect(lastSettings.countdownSeconds == 3)
        let coordinator = ScreenRecordingCoordinator()
        coordinator.prepare(
            request: RecordingRequest(displayTarget: display, mode: .fullScreen, settings: lastSettings),
            onSettingsChanged: { lastSettings = $0 },
            completion: { _ in }
        )
        #expect(coordinator.effectiveMode == .fullScreen)
        #expect(coordinator.isShowingRegionFrame == false)
        #expect(coordinator.isShowingWindowPicker == false)

        coordinator.selectTargetKindForReady(.window)
        #expect(coordinator.isShowingWindowPicker == true)
        #expect(coordinator.isShowingRegionFrame == false)

        coordinator.lockWindowTargetForReady(targets[0])
        #expect(coordinator.effectiveMode == .window(targets[0]))
        #expect(coordinator.isShowingWindowPicker == true)

        coordinator.selectTargetKindForReady(.region)
        #expect(coordinator.isShowingWindowPicker == false)
        #expect(coordinator.isShowingRegionFrame == true)
        if case .region(let autoRegion) = coordinator.effectiveMode {
            #expect(autoRegion.rectInScreen.width >= 240 && autoRegion.rectInScreen.height >= 180)
        } else {
            Issue.record("Expected centered default region when switching from F2 to Area")
        }

        coordinator.toggleCountdownForReady()
        #expect(lastSettings.countdownSeconds == 0)
        coordinator.toggleCountdownForReady()
        #expect(lastSettings.countdownSeconds == 3)
        coordinator.cancel()

        // 3. 3-2-1 液态玻璃倒计时面板严格满足防黑边规范（hasShadow == false + GlassPanelContainerView）
        let countdown = RecordCountdownPanel(centerInScreen: CGPoint(x: 756, y: 491))
        #expect(countdown.hasShadow == false)
        #expect(countdown.isOpaque == false)
        #expect(countdown.contentView is GlassPanelContainerView)
        countdown.close()

        // 4. 录屏悬浮控制条支持任意拖动并钳制在屏幕边界内
        let bar = RecordControlBarPanel(
            anchorRectInScreen: nil,
            screenFrame: display.frame,
            initialState: RecordControlBarPanel.DisplayState(
                isRecording: true,
                isFullScreen: true,
                microphoneEnabled: false,
                microphoneMuted: false,
                selectedDeviceID: nil,
                selectedDeviceName: nil,
                elapsedText: "00:05"
            ),
            callbacks: RecordControlBarPanel.Callbacks(
                onToggleSystemAudio: {},
                onToggleMicrophone: {},
                onSelectMicrophoneDevice: { _ in },
                onAvailableDevices: { [] },
                onStart: {},
                onTogglePause: {},
                onStop: {},
                onToggleMute: {},
                onCancel: {}
            )
        )
        let originBefore = bar.frame.origin
        bar.moveByDragDelta(dx: 160, dy: 240)
        #expect(bar.frame.origin.x > originBefore.x)
        #expect(bar.frame.origin.y > originBefore.y)
        bar.moveByDragDelta(dx: 99_999, dy: 99_999)
        #expect(bar.frame.maxX <= display.frame.maxX + 12)
        #expect(bar.frame.maxY <= display.frame.maxY + 12)
        bar.close()

        // 5. sRGB (1-13-1) 色彩还原回归验证：纯黑 (0,0,0) 与深灰 (12,12,12) 经 NV12 + HEVC 编码回读绝不发灰抬升
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiColorFidelityTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let csSRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var srcPB: CVPixelBuffer?
        #expect(CVPixelBufferCreate(
            kCFAllocatorDefault, 128, 128, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary,
            &srcPB
        ) == kCVReturnSuccess)
        let sourceBuffer = try #require(srcPB)
        CVBufferSetAttachment(sourceBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(sourceBuffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        CVPixelBufferLockBaseAddress(sourceBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(sourceBuffer) {
            let bpr = CVPixelBufferGetBytesPerRow(sourceBuffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<128 {
                for x in 0..<128 {
                    let v: UInt8 = (x < 64) ? 0 : 12
                    let off = y * bpr + x * 4
                    ptr[off] = v; ptr[off + 1] = v; ptr[off + 2] = v; ptr[off + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(sourceBuffer, [])

        let colorSpec = RecordingOutputSpec(pixelWidth: 128, pixelHeight: 128, fps: 30, averageBitRate: 1_000_000, hevcQuality: 0.64, codec: .hevc)
        let processor = try #require(RecordingVideoProcessor(
            spec: colorSpec,
            sourcePointSize: CGSize(width: 128, height: 128),
            outputPixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ))
        let outURL = tempDir.appendingPathComponent("pure-black-srgb.mp4")
        let writer = try VideoAssetWriter(outputURL: outURL, spec: colorSpec, audioMode: .none)
        let fullViewport = RecordingCameraEngine.FrameState(
            viewportNormalized: CGRect(x: 0, y: 0, width: 1, height: 1),
            currentZoom: 1.0,
            isZoomedIn: false,
            targetZoomPreset: 2.0,
            ripples: [],
            isAnimating: false
        )
        for i in 0..<6 {
            let sb = try #require(processor.makeProcessedSampleBuffer(
                from: sourceBuffer,
                state: fullViewport,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30)
            ))
            writer.appendVideo(sb)
        }
        _ = try await writer.finish()

        let asset = AVURLAsset(url: outURL)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let (decodedCG, _) = try await gen.image(at: .zero)
        let checkCtx = try #require(CGContext(
            data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 128 * 4,
            space: csSRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        checkCtx.draw(decodedCG, in: CGRect(x: 0, y: 0, width: 128, height: 128))
        let checkPtr = try #require(checkCtx.data).assumingMemoryBound(to: UInt8.self)
        let blackR = checkPtr[(64 * 128 + 32) * 4]
        let darkGrayR = checkPtr[(64 * 128 + 96) * 4]
        // 旧版 Rec.709 (1-1-1) 会把 darkGray=12 抬升发灰至 25；切换 sRGB (1-13-1) 后纯黑为 0、深灰紧贴 12（误差 <= 3）
        #expect(blackR <= 2)
        #expect(abs(Int(darkGrayR) - 12) <= 3)
    }
}
