@preconcurrency import AVFoundation
import CoreMedia
import Foundation

/// 实时 48kHz 立体声 PCM 混音器（仅在「系统声音 + 麦克风」同时开启时启用）：
/// 将不同采样率/声道数的麦克风缓冲与 48kHz 系统音频在单条串行写队列内无锁混合为单一 AAC 音轨，
/// 确保微信、飞书、浏览器与 QuickTime 等所有播放器都能同时播放系统声与人声。
public final class RealTimeAudioMixer: @unchecked Sendable {
    public static let targetSampleRate: Double = 48_000
    public static let targetChannels: AVAudioChannelCount = 2
    private static let maxRingFrames = 24_000 // 0.5 秒 48kHz 立体声缓冲上限，防止积压延迟

    private let targetFormat: AVAudioFormat
    private var micConverter: AVAudioConverter?
    private var micConverterSourceFormat: AVAudioFormat?
    private var sysConverter: AVAudioConverter?
    private var sysConverterSourceFormat: AVAudioFormat?

    /// 交错式 48kHz 立体声 Float32 麦克风环形缓存（L, R, L, R...）
    private var micInterleavedSamples: [Float] = []

    public init() {
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: Self.targetChannels,
            interleaved: true
        )!
    }

    /// 清空残留麦克风缓存（暂停/恢复时调用，避免旧声音串入恢复片段）。
    public func resetBuffer() {
        micInterleavedSamples.removeAll(keepingCapacity: true)
    }

    /// 写入一帧原始麦克风 `CMSampleBuffer`（自动重采样/单转双至 48kHz 交错立体声）。
    public func pushMicrophone(_ sampleBuffer: CMSampleBuffer) {
        guard let converted = convertToInterleavedFloat32(
            sampleBuffer,
            converter: &micConverter,
            cachedSourceFormat: &micConverterSourceFormat
        ), !converted.isEmpty else {
            return
        }

        micInterleavedSamples.append(contentsOf: converted)
        let maxSamples = Self.maxRingFrames * Int(Self.targetChannels)
        if micInterleavedSamples.count > maxSamples {
            micInterleavedSamples.removeFirst(micInterleavedSamples.count - maxSamples)
        }
    }

    /// 将一帧系统声音与缓存中的麦克风采样混音，输出带有原始 PTS 的 48kHz 立体声 `CMSampleBuffer`。
    public func mixWithSystemAudio(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid,
              let sysSamples = convertToInterleavedFloat32(
                sampleBuffer,
                converter: &sysConverter,
                cachedSourceFormat: &sysConverterSourceFormat
              ),
              !sysSamples.isEmpty
        else {
            return nil
        }

        let count = sysSamples.count
        let availableMic = min(count, micInterleavedSamples.count)
        let mixed: [Float]
        if availableMic > 0 {
            let micSlice = Array(micInterleavedSamples[0..<availableMic])
            micInterleavedSamples.removeFirst(availableMic)
            mixed = Self.mixInterleavedSamples(system: sysSamples, mic: micSlice)
        } else {
            mixed = sysSamples
        }

        return makeSampleBuffer(fromInterleaved: mixed, pts: pts)
    }

    /// 当系统声音暂未吐帧（极少数静默情况）时，将麦克风样本直接转为统一 48kHz 立体声帧写出。
    public func makeConvertedMicrophoneSample(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid,
              let samples = convertToInterleavedFloat32(
                sampleBuffer,
                converter: &micConverter,
                cachedSourceFormat: &micConverterSourceFormat
              ),
              !samples.isEmpty
        else {
            return nil
        }
        return makeSampleBuffer(fromInterleaved: samples, pts: pts)
    }

    /// 纯数值混音 + 柔和限幅（防止双轨叠加爆音破音，100% 可单元测试）。
    public static func mixInterleavedSamples(system: [Float], mic: [Float]) -> [Float] {
        var out = system
        let count = min(system.count, mic.count)
        for i in 0..<count {
            let sum = system[i] + mic[i]
            out[i] = softClip(sum)
        }
        return out
    }

    private static func softClip(_ x: Float) -> Float {
        if x > 0.92 {
            return 0.92 + 0.08 * tanhf((x - 0.92) / 0.08)
        } else if x < -0.92 {
            return -0.92 + 0.08 * tanhf((x + 0.92) / 0.08)
        }
        return x
    }

    private func convertToInterleavedFloat32(
        _ sampleBuffer: CMSampleBuffer,
        converter: inout AVAudioConverter?,
        cachedSourceFormat: inout AVAudioFormat?
    ) -> [Float]? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)
        else {
            return nil
        }
        let numFrames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numFrames > 0 else { return nil }

        guard let srcFormat = AVAudioFormat(streamDescription: asbdPtr),
              let srcPCM = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(numFrames))
        else {
            return nil
        }
        srcPCM.frameLength = AVAudioFrameCount(numFrames)

        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(numFrames),
            into: srcPCM.mutableAudioBufferList
        )
        guard copyStatus == noErr else { return nil }

        // 若源格式已经是 48kHz 交错立体声 Float32，零拷贝直读
        if srcFormat.isEqual(targetFormat), let ptr = srcPCM.floatChannelData?[0] {
            let totalSamples = numFrames * Int(Self.targetChannels)
            return Array(UnsafeBufferPointer(start: ptr, count: totalSamples))
        }

        if converter == nil || cachedSourceFormat?.isEqual(srcFormat) != true {
            converter = AVAudioConverter(from: srcFormat, to: targetFormat)
            cachedSourceFormat = srcFormat
        }
        guard let activeConverter = converter else { return nil }

        let ratio = Self.targetSampleRate / max(1.0, srcFormat.sampleRate)
        let outCapacity = max(16, AVAudioFrameCount(ceil(Double(numFrames) * ratio)) + 16)
        guard let outPCM = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return nil
        }

        var supplied = false
        var error: NSError?
        let status = activeConverter.convert(to: outPCM, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return srcPCM
        }
        guard status != .error, outPCM.frameLength > 0, let outPtr = outPCM.floatChannelData?[0] else {
            return nil
        }

        let totalSamples = Int(outPCM.frameLength) * Int(Self.targetChannels)
        return Array(UnsafeBufferPointer(start: outPtr, count: totalSamples))
    }

    private func makeSampleBuffer(fromInterleaved samples: [Float], pts: CMTime) -> CMSampleBuffer? {
        let channels = Int(Self.targetChannels)
        let frameCount = samples.count / channels
        guard frameCount > 0 else { return nil }

        let byteCount = samples.count * MemoryLayout<Float>.size
        var blockBuffer: CMBlockBuffer?
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let block = blockBuffer else { return nil }

        let fillStatus = samples.withUnsafeBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard fillStatus == kCMBlockBufferNoErr else { return nil }

        var asbd = targetFormat.streamDescription.pointee
        var formatDesc: CMAudioFormatDescription?
        let descStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard descStatus == noErr, let desc = formatDesc else { return nil }

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: desc,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr else { return nil }
        return sampleBuffer
    }
}
