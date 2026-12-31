import CoreGraphics
import Foundation

/// 单窗口录制目标描述（纯值类型，可直接单元测试与跨线程传递）。
public struct RecordingWindowTarget: Sendable, Equatable {
    public let windowID: CGWindowID
    public let ownerPID: pid_t
    public let appName: String
    public let title: String
    /// 窗口在 AppKit 全局屏幕坐标中的边界（左下原点）
    public let frameInScreen: CGRect

    public init(
        windowID: CGWindowID,
        ownerPID: pid_t,
        appName: String,
        title: String,
        frameInScreen: CGRect
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.appName = appName
        self.title = title
        self.frameInScreen = frameInScreen.standardized
    }

    public var displayTitle: String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanApp = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty { return cleanApp }
        if cleanApp.isEmpty || cleanTitle == cleanApp { return cleanTitle }
        return "\(cleanApp) — \(cleanTitle)"
    }
}

/// 录屏目标大类（用于底部控制条「全屏 / 窗口 / 区域」一键切换）。
public enum RecordingTargetKind: String, Sendable, Equatable, CaseIterable {
    case fullScreen
    case window
    case region
}

/// 录屏范围模式：全屏、单个应用窗口或自定义区域。
public enum RecordingMode: Sendable, Equatable {
    case region(CaptureSelection)
    case window(RecordingWindowTarget)
    case fullScreen

    public var kind: RecordingTargetKind {
        switch self {
        case .fullScreen: return .fullScreen
        case .window:     return .window
        case .region:     return .region
        }
    }
}

/// 可选麦克风输入设备描述。
public struct AudioInputDevice: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let isDefault: Bool

    public init(id: String, name: String, isDefault: Bool) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
    }
}

/// 经硬件编码对齐与码率自适应后的最终录制规格（纯值类型，可直接单元测试）。
public struct RecordingOutputSpec: Sendable, Equatable {
    /// 最终编码输出宽度（必然为 >= 2 的偶数，兼容 4:2:0 HEVC/H.264 硬件编码器）
    public let pixelWidth: Int
    /// 最终编码输出高度（必然为 >= 2 的偶数）
    public let pixelHeight: Int
    /// 目标帧率（24 / 30 / 60 / 120）
    public let fps: Int
    /// 目标平均码率（bps），用于 H.264 编码与码率参考
    public let averageBitRate: Int
    /// Apple Silicon HEVC 硬件 VBR 恒定质量系数（0.0...1.0）：静态屏幕极度省体积、动态文字保持刀锋锐利
    public let hevcQuality: Float
    public let codec: RecordingVideoCodec

    /// 高帧率（>=100fps，如 120fps）自动输出 QuickTime 原生 `.mov` 以保留
    /// `com.apple.quicktime.full-frame-rate-playback-intent = 1` 元数据，
    /// 彻底避免 macOS QuickTime Player / 访达空格预览误判为 iPhone 慢动作视频；
    /// 常规帧率（24/30/60fps）保持 `.mp4` 实现全平台最大兼容性。
    public var preferredFileExtension: String {
        fps >= 100 ? "mov" : "mp4"
    }

    public init(
        pixelWidth: Int,
        pixelHeight: Int,
        fps: Int,
        averageBitRate: Int,
        hevcQuality: Float = 0.58,
        codec: RecordingVideoCodec
    ) {
        self.pixelWidth = max(2, (pixelWidth / 2) * 2)
        self.pixelHeight = max(2, (pixelHeight / 2) * 2)
        self.fps = max(1, fps)
        self.averageBitRate = max(300_000, averageBitRate)
        self.hevcQuality = min(max(hevcQuality, 0.30), 0.92)
        self.codec = codec
    }

    /// 根据录制区域点尺寸、显示器缩放倍率、画质档位、帧率与编码器自动推导最优清晰度/体积规格。
    public static func compute(
        sourcePointSize: CGSize,
        scaleFactor: CGFloat,
        quality: RecordingQualityPreset,
        fps: Int = 30,
        codec: RecordingVideoCodec
    ) -> RecordingOutputSpec {
        let scale = max(1.0, scaleFactor)
        let rawW = max(16.0, sourcePointSize.width * scale)
        let rawH = max(16.0, sourcePointSize.height * scale)
        let resolvedFPS = ScreenRecordingSettings.normalizeFPS(fps)

        let maxLongEdge: CGFloat?
        let baseBpp: Double
        let baseCapAt30FPS: Double
        let hevcQuality: Float
        switch quality {
        case .compact:
            maxLongEdge = 1920
            baseBpp = 0.042
            baseCapAt30FPS = 6_000_000
            hevcQuality = 0.50
        case .balanced:
            maxLongEdge = 2560
            baseBpp = 0.062
            baseCapAt30FPS = 11_000_000
            hevcQuality = 0.58
        case .original:
            maxLongEdge = nil
            baseBpp = 0.085
            baseCapAt30FPS = 18_000_000
            hevcQuality = 0.64
        }
        // 帧间预测存在显著时间冗余：高帧率（60/120fps）按次线性曲线缩放码率（^0.72），兼顾 120fps 锐利文字与克制文件体积
        let fpsBitRateFactor = pow(Double(resolvedFPS) / 30.0, 0.72)
        let maxBitRateCap = Int((baseCapAt30FPS * fpsBitRateFactor).rounded())

        let longEdge = max(rawW, rawH)
        let downscale: CGFloat
        if let cap = maxLongEdge, longEdge > cap {
            downscale = cap / longEdge
        } else {
            downscale = 1.0
        }

        let alignedW = max(16, (Int((rawW * downscale).rounded()) / 2) * 2)
        let alignedH = max(16, (Int((rawH * downscale).rounded()) / 2) * 2)

        // H.264 压缩效率低于 HEVC，适度提高码率以维持接近的主观文字锐度
        let codecMultiplier: Double = (codec == .hevc) ? 1.0 : 1.45
        let effectivePixelsPerSec = Double(alignedW * alignedH) * 30.0 * fpsBitRateFactor
        let rawBitRate = Int((effectivePixelsPerSec * baseBpp * codecMultiplier).rounded())
        let clampedBitRate = min(max(rawBitRate, 600_000), maxBitRateCap)

        return RecordingOutputSpec(
            pixelWidth: alignedW,
            pixelHeight: alignedH,
            fps: resolvedFPS,
            averageBitRate: clampedBitRate,
            hevcQuality: hevcQuality,
            codec: codec
        )
    }
}

public struct RecordingRequest: Sendable {
    public let displayTarget: DisplayTarget
    public let mode: RecordingMode
    public let settings: ScreenRecordingSettings

    public init(
        displayTarget: DisplayTarget,
        mode: RecordingMode,
        settings: ScreenRecordingSettings
    ) {
        self.displayTarget = displayTarget
        self.mode = mode
        self.settings = settings
    }

    public var sourcePointSize: CGSize {
        switch mode {
        case .region(let selection):
            return selection.rectInView.standardized.size
        case .window(let window):
            return window.frameInScreen.standardized.size
        case .fullScreen:
            return displayTarget.frame.size
        }
    }
}

public struct RecordingResult: Sendable, Equatable {
    public let fileURL: URL
    public let durationSeconds: TimeInterval
    public let fileSizeBytes: Int64

    public init(fileURL: URL, durationSeconds: TimeInterval, fileSizeBytes: Int64) {
        self.fileURL = fileURL
        self.durationSeconds = max(0, durationSeconds)
        self.fileSizeBytes = max(0, fileSizeBytes)
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}

public enum RecordingOutcome: Sendable, Equatable {
    case cancelled
    case completed(RecordingResult)
}

public enum RecordingError: LocalizedError, Sendable {
    case screenPermissionDenied
    case microphonePermissionDenied
    case displayNotFound
    case windowNotFound
    case emptyRecording
    case writerFailed(String)
    case directoryCreationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .screenPermissionDenied:
            return L10n.string(.errorPermissionDenied)
        case .microphonePermissionDenied:
            return L10n.string(.errorMicPermissionDenied)
        case .displayNotFound:
            return L10n.string(.errorDisplayNotFound)
        case .windowNotFound:
            return L10n.string(.errorRecordWindowNotFound)
        case .emptyRecording:
            return L10n.string(.errorRecordEmpty)
        case .writerFailed(let detail):
            return L10n.format(.errorRecordWriteFailed, detail)
        case .directoryCreationFailed(let detail):
            return L10n.format(.errorSaveDirCreationFailed, detail)
        }
    }
}

/// 负责创建录屏保存目录与生成防覆盖的 `.mp4` / `.mov` 目标文件路径。
public enum RecordingFileURLBuilder {
    public static func makeOutputURL(
        in directoryURL: URL,
        prefix: String,
        fileExtension: String = "mp4",
        date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL {
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        } catch {
            throw RecordingError.directoryCreationFailed(error.localizedDescription)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: date)

        let cleanPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Tei-Rec"
            : prefix
        let cleanExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n")).lowercased()
        let resolvedExt = cleanExt.isEmpty ? "mp4" : cleanExt
        let baseName = "\(cleanPrefix)-\(stamp)"

        var candidate = directoryURL.appendingPathComponent("\(baseName).\(resolvedExt)", isDirectory: false)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directoryURL.appendingPathComponent("\(baseName)-\(counter).\(resolvedExt)", isDirectory: false)
            counter += 1
        }
        return candidate
    }
}
