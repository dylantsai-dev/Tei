import Foundation

public enum AutoSaveTrigger: String, Codable, Sendable, CaseIterable, Hashable {
    case copy
    case pin
}

public enum ImageExportFormat: String, Codable, Sendable, CaseIterable, Equatable {
    case png
    case jpeg

    public var fileExtension: String {
        switch self {
        case .png:  return "png"
        case .jpeg: return "jpg"
        }
    }
}

public struct AutoSaveSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var directory: String
    public var triggers: [AutoSaveTrigger]
    public var format: ImageExportFormat
    public var jpegQuality: Double
    public var fileNamePrefix: String

    public static let `default` = AutoSaveSettings(
        enabled: false,
        directory: "~/Pictures/Tei",
        triggers: [.copy, .pin],
        format: .png,
        jpegQuality: 0.92,
        fileNamePrefix: "Tei"
    )

    public init(
        enabled: Bool = false,
        directory: String = "~/Pictures/Tei",
        triggers: [AutoSaveTrigger] = [.copy, .pin],
        format: ImageExportFormat = .png,
        jpegQuality: Double = 0.92,
        fileNamePrefix: String = "Tei"
    ) {
        self.enabled = enabled
        self.directory = directory
        self.triggers = triggers
        self.format = format
        self.jpegQuality = min(max(jpegQuality, 0.1), 1.0)
        self.fileNamePrefix = fileNamePrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Tei"
            : fileNamePrefix
    }

    public func shouldSave(for trigger: AutoSaveTrigger) -> Bool {
        enabled && triggers.contains(trigger)
    }

    public var resolvedDirectoryURL: URL {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPath = trimmed.isEmpty ? Self.default.directory : trimmed
        let expanded = (rawPath as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, directory, triggers, format, jpegQuality, fileNamePrefix
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = Self.default
        let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? def.enabled
        let directory = try c.decodeIfPresent(String.self, forKey: .directory) ?? def.directory
        let triggers = try c.decodeIfPresent([AutoSaveTrigger].self, forKey: .triggers) ?? def.triggers
        let format = try c.decodeIfPresent(ImageExportFormat.self, forKey: .format) ?? def.format
        let jpegQuality = try c.decodeIfPresent(Double.self, forKey: .jpegQuality) ?? def.jpegQuality
        let prefix = try c.decodeIfPresent(String.self, forKey: .fileNamePrefix) ?? def.fileNamePrefix
        self.init(
            enabled: enabled,
            directory: directory,
            triggers: triggers,
            format: format,
            jpegQuality: jpegQuality,
            fileNamePrefix: prefix
        )
    }
}

public struct ScrollCaptureSettings: Codable, Sendable, Equatable {
    public var maxHeightPixels: Int
    public var autoScrollStepRatio: Double
    public var autoScrollIntervalMs: Int
    public var showLivePreview: Bool

    public static let `default` = ScrollCaptureSettings(
        maxHeightPixels: 25_000,
        autoScrollStepRatio: 0.42,
        autoScrollIntervalMs: 220,
        showLivePreview: true
    )

    public init(
        maxHeightPixels: Int = 25_000,
        autoScrollStepRatio: Double = 0.42,
        autoScrollIntervalMs: Int = 220,
        showLivePreview: Bool = true
    ) {
        self.maxHeightPixels = min(max(maxHeightPixels, 2_000), 60_000)
        self.autoScrollStepRatio = min(max(autoScrollStepRatio, 0.2), 0.65)
        self.autoScrollIntervalMs = min(max(autoScrollIntervalMs, 120), 800)
        self.showLivePreview = showLivePreview
    }

    private enum CodingKeys: String, CodingKey {
        case maxHeightPixels, autoScrollStepRatio, autoScrollIntervalMs, showLivePreview
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = Self.default
        self.init(
            maxHeightPixels: try c.decodeIfPresent(Int.self, forKey: .maxHeightPixels) ?? def.maxHeightPixels,
            autoScrollStepRatio: try c.decodeIfPresent(Double.self, forKey: .autoScrollStepRatio) ?? def.autoScrollStepRatio,
            autoScrollIntervalMs: try c.decodeIfPresent(Int.self, forKey: .autoScrollIntervalMs) ?? def.autoScrollIntervalMs,
            showLivePreview: try c.decodeIfPresent(Bool.self, forKey: .showLivePreview) ?? def.showLivePreview
        )
    }
}

public struct CaptureSettings: Codable, Sendable, Equatable {
    public var autoSave: AutoSaveSettings
    public var scrollCapture: ScrollCaptureSettings

    public static let `default` = CaptureSettings(
        autoSave: .default,
        scrollCapture: .default
    )

    public init(
        autoSave: AutoSaveSettings = .default,
        scrollCapture: ScrollCaptureSettings = .default
    ) {
        self.autoSave = autoSave
        self.scrollCapture = scrollCapture
    }

    private enum CodingKeys: String, CodingKey {
        case autoSave, scrollCapture
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.autoSave = try c.decodeIfPresent(AutoSaveSettings.self, forKey: .autoSave) ?? .default
        self.scrollCapture = try c.decodeIfPresent(ScrollCaptureSettings.self, forKey: .scrollCapture) ?? .default
    }
}

public struct PinSettings: Codable, Sendable, Equatable {
    public var showBorderByDefault: Bool

    public static let `default` = PinSettings(showBorderByDefault: true)

    public init(showBorderByDefault: Bool = true) {
        self.showBorderByDefault = showBorderByDefault
    }

    private enum CodingKeys: String, CodingKey {
        case showBorderByDefault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.showBorderByDefault = try c.decodeIfPresent(Bool.self, forKey: .showBorderByDefault)
            ?? Self.default.showBorderByDefault
    }
}

public struct GeneralSettings: Codable, Sendable, Equatable {
    public var language: AppLanguagePreference

    public static let `default` = GeneralSettings(language: .system)

    public init(language: AppLanguagePreference = .system) {
        self.language = language
    }

    private enum CodingKeys: String, CodingKey {
        case language
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.language = try c.decodeIfPresent(AppLanguagePreference.self, forKey: .language)
            ?? Self.default.language
    }
}

public enum OCRProvider: String, Codable, Sendable, CaseIterable, Equatable {
    case baidu
}

public enum BaiduOCREndpoint: String, Codable, Sendable, CaseIterable, Equatable {
    /// 通用文字识别（高精度含位置版：`rest/2.0/ocr/v1/accurate`）
    case accurate = "accurate"
    /// 通用文字识别（高精度纯文字版：`rest/2.0/ocr/v1/accurate_basic`）
    case accurateBasic = "accurate_basic"
}

public struct BaiduOCRSettings: Codable, Sendable, Equatable {
    public var endpoint: BaiduOCREndpoint
    public var apiKey: String
    public var secretKey: String
    public var accessToken: String
    public var languageType: String
    public var detectDirection: Bool
    public var paragraph: Bool
    public var multidirectionalRecognize: Bool

    public static let `default` = BaiduOCRSettings(
        endpoint: .accurate,
        apiKey: "",
        secretKey: "",
        accessToken: "",
        languageType: "auto_detect",
        detectDirection: false,
        paragraph: false,
        multidirectionalRecognize: false
    )

    public init(
        endpoint: BaiduOCREndpoint = .accurate,
        apiKey: String = "",
        secretKey: String = "",
        accessToken: String = "",
        languageType: String = "auto_detect",
        detectDirection: Bool = false,
        paragraph: Bool = false,
        multidirectionalRecognize: Bool = false
    ) {
        self.endpoint = endpoint
        self.apiKey = apiKey
        self.secretKey = secretKey
        self.accessToken = accessToken
        self.languageType = languageType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "auto_detect"
            : languageType
        self.detectDirection = detectDirection
        self.paragraph = paragraph
        self.multidirectionalRecognize = multidirectionalRecognize
    }

    public var hasCredentials: Bool {
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !token.isEmpty || (!key.isEmpty && !secret.isEmpty)
    }

    private enum CodingKeys: String, CodingKey {
        case endpoint, apiKey, secretKey, accessToken, languageType, detectDirection, paragraph, multidirectionalRecognize
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = Self.default
        self.init(
            endpoint: try c.decodeIfPresent(BaiduOCREndpoint.self, forKey: .endpoint) ?? def.endpoint,
            apiKey: try c.decodeIfPresent(String.self, forKey: .apiKey) ?? def.apiKey,
            secretKey: try c.decodeIfPresent(String.self, forKey: .secretKey) ?? def.secretKey,
            accessToken: try c.decodeIfPresent(String.self, forKey: .accessToken) ?? def.accessToken,
            languageType: try c.decodeIfPresent(String.self, forKey: .languageType) ?? def.languageType,
            detectDirection: try c.decodeIfPresent(Bool.self, forKey: .detectDirection) ?? def.detectDirection,
            paragraph: try c.decodeIfPresent(Bool.self, forKey: .paragraph) ?? def.paragraph,
            multidirectionalRecognize: try c.decodeIfPresent(Bool.self, forKey: .multidirectionalRecognize) ?? def.multidirectionalRecognize
        )
    }
}

public struct OCRSettings: Codable, Sendable, Equatable {
    public var provider: OCRProvider
    public var autoCopyResult: Bool
    public var showResultPanel: Bool
    public var baidu: BaiduOCRSettings

    public static let `default` = OCRSettings(
        provider: .baidu,
        autoCopyResult: true,
        showResultPanel: false,
        baidu: .default
    )

    public init(
        provider: OCRProvider = .baidu,
        autoCopyResult: Bool = true,
        showResultPanel: Bool = false,
        baidu: BaiduOCRSettings = .default
    ) {
        self.provider = provider
        self.autoCopyResult = autoCopyResult
        self.showResultPanel = showResultPanel
        self.baidu = baidu
    }

    private enum CodingKeys: String, CodingKey {
        case provider, autoCopyResult, showResultPanel, baidu
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = Self.default
        self.init(
            provider: try c.decodeIfPresent(OCRProvider.self, forKey: .provider) ?? def.provider,
            autoCopyResult: try c.decodeIfPresent(Bool.self, forKey: .autoCopyResult) ?? def.autoCopyResult,
            showResultPanel: try c.decodeIfPresent(Bool.self, forKey: .showResultPanel) ?? def.showResultPanel,
            baidu: try c.decodeIfPresent(BaiduOCRSettings.self, forKey: .baidu) ?? .default
        )
    }
}

public enum RecordingQualityPreset: String, Codable, Sendable, CaseIterable, Equatable {
    /// 紧凑：长边上限 1920px，极致小体积，适合即时聊天发送
    case compact
    /// 均衡（默认）：长边上限 2560px，清晰且体积小巧
    case balanced
    /// 原画直出：1:1 原生 Retina 像素分辨率 + 高码率，零缩放无发糊
    case original

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "compact": self = .compact
        case "balanced": self = .balanced
        case "original", "high": self = .original
        default: self = .balanced
        }
    }
}

public enum RecordingVideoCodec: String, Codable, Sendable, CaseIterable, Equatable {
    /// HEVC (H.265) Apple Silicon 硬件编码（同画质体积比 H.264 小 ~45%）
    case hevc
    /// H.264 硬件编码（极致跨平台兼容）
    case h264
}

public struct ScreenRecordingSettings: Codable, Sendable, Equatable {
    public static let supportedFPS: [Int] = [24, 30, 60, 120]

    public var directory: String
    public var fileNamePrefix: String
    public var quality: RecordingQualityPreset
    public var fps: Int
    public var codec: RecordingVideoCodec
    public var microphoneEnabled: Bool
    public var microphoneDeviceID: String?
    public var captureSystemAudio: Bool
    public var autoCopyFileToClipboard: Bool
    public var showsCursor: Bool
    public var zoomScale: Double
    public var showClickRipples: Bool
    public var autoFollowEnabled: Bool
    /// 开录前倒计时秒数（0 表示关闭，3 表示 3-2-1 优雅倒计时）
    public var countdownSeconds: Int

    public static let `default` = ScreenRecordingSettings(
        directory: "~/Movies/Tei",
        fileNamePrefix: "Tei-Rec",
        quality: .balanced,
        fps: 30,
        codec: .hevc,
        microphoneEnabled: false,
        microphoneDeviceID: nil,
        captureSystemAudio: false,
        autoCopyFileToClipboard: true,
        showsCursor: true,
        zoomScale: 2.0,
        showClickRipples: true,
        autoFollowEnabled: true,
        countdownSeconds: 3
    )

    public init(
        directory: String = "~/Movies/Tei",
        fileNamePrefix: String = "Tei-Rec",
        quality: RecordingQualityPreset = .balanced,
        fps: Int = 30,
        codec: RecordingVideoCodec = .hevc,
        microphoneEnabled: Bool = false,
        microphoneDeviceID: String? = nil,
        captureSystemAudio: Bool = false,
        autoCopyFileToClipboard: Bool = true,
        showsCursor: Bool = true,
        zoomScale: Double = 2.0,
        showClickRipples: Bool = true,
        autoFollowEnabled: Bool = true,
        countdownSeconds: Int = 3
    ) {
        self.directory = directory
        let trimmedPrefix = fileNamePrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fileNamePrefix = trimmedPrefix.isEmpty ? "Tei-Rec" : trimmedPrefix
        self.quality = quality
        self.fps = Self.normalizeFPS(fps)
        self.codec = codec
        self.microphoneEnabled = microphoneEnabled
        let trimmedDevice = microphoneDeviceID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.microphoneDeviceID = (trimmedDevice?.isEmpty == false) ? trimmedDevice : nil
        self.captureSystemAudio = captureSystemAudio
        self.autoCopyFileToClipboard = autoCopyFileToClipboard
        self.showsCursor = showsCursor
        self.zoomScale = (min(max(zoomScale, 1.4), 3.0) * 10.0).rounded() / 10.0
        self.showClickRipples = showClickRipples
        self.autoFollowEnabled = autoFollowEnabled
        self.countdownSeconds = countdownSeconds > 0 ? 3 : 0
    }

    public static func normalizeFPS(_ raw: Int) -> Int {
        if raw <= 26 { return 24 }
        if raw <= 45 { return 30 }
        if raw <= 90 { return 60 }
        return 120
    }

    public var resolvedDirectoryURL: URL {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPath = trimmed.isEmpty ? Self.default.directory : trimmed
        let expanded = (rawPath as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    private enum CodingKeys: String, CodingKey {
        case directory, fileNamePrefix, quality, fps, codec
        case microphoneEnabled, microphoneDeviceID, captureSystemAudio
        case autoCopyFileToClipboard, showsCursor, zoomScale, showClickRipples, autoFollowEnabled
        case countdownSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = Self.default
        self.init(
            directory: try c.decodeIfPresent(String.self, forKey: .directory) ?? def.directory,
            fileNamePrefix: try c.decodeIfPresent(String.self, forKey: .fileNamePrefix) ?? def.fileNamePrefix,
            quality: try c.decodeIfPresent(RecordingQualityPreset.self, forKey: .quality) ?? def.quality,
            fps: try c.decodeIfPresent(Int.self, forKey: .fps) ?? def.fps,
            codec: try c.decodeIfPresent(RecordingVideoCodec.self, forKey: .codec) ?? def.codec,
            microphoneEnabled: try c.decodeIfPresent(Bool.self, forKey: .microphoneEnabled) ?? def.microphoneEnabled,
            microphoneDeviceID: try c.decodeIfPresent(String.self, forKey: .microphoneDeviceID),
            captureSystemAudio: try c.decodeIfPresent(Bool.self, forKey: .captureSystemAudio) ?? def.captureSystemAudio,
            autoCopyFileToClipboard: try c.decodeIfPresent(Bool.self, forKey: .autoCopyFileToClipboard) ?? def.autoCopyFileToClipboard,
            showsCursor: try c.decodeIfPresent(Bool.self, forKey: .showsCursor) ?? def.showsCursor,
            zoomScale: try c.decodeIfPresent(Double.self, forKey: .zoomScale) ?? def.zoomScale,
            showClickRipples: try c.decodeIfPresent(Bool.self, forKey: .showClickRipples) ?? def.showClickRipples,
            autoFollowEnabled: try c.decodeIfPresent(Bool.self, forKey: .autoFollowEnabled) ?? def.autoFollowEnabled,
            countdownSeconds: try c.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? def.countdownSeconds
        )
    }
}

public struct AnnotationSettings: Codable, Sendable, Equatable {
    public var activeTool: AnnotationTool
    public var colorHex: String
    public var strokeWidthPoints: Double
    public var outlineColorHex: String?
    public var outlineWidthPoints: Double
    public var highlighterOpacity: Double
    public var magnifierCornerRatio: Double

    public static let `default` = AnnotationSettings(
        activeTool: .brush,
        color: .red,
        strokeWidth: .medium,
        outlineColor: nil,
        outlineWidth: .default,
        highlighterOpacity: .default,
        magnifierCornerRatio: Double(AnnotationItem.defaultMagnifierCornerRatio)
    )

    public init(
        activeTool: AnnotationTool = .brush,
        colorHex: String = AnnotationColor.red.hexString,
        strokeWidthPoints: Double = Double(AnnotationStrokeWidth.medium.strokePoints),
        outlineColorHex: String? = nil,
        outlineWidthPoints: Double = Double(AnnotationOutlineWidth.default.points),
        highlighterOpacity: Double = Double(AnnotationHighlighterOpacity.default.alpha),
        magnifierCornerRatio: Double = Double(AnnotationItem.defaultMagnifierCornerRatio)
    ) {
        self.activeTool = activeTool
        let validColor = AnnotationColor(hexString: colorHex) ?? .red
        self.colorHex = validColor.hexString
        self.strokeWidthPoints = Double(AnnotationStrokeWidth(points: CGFloat(strokeWidthPoints)).strokePoints)
        if let rawOutline = outlineColorHex, let validOutline = AnnotationColor(hexString: rawOutline) {
            self.outlineColorHex = validOutline.hexString
        } else {
            self.outlineColorHex = nil
        }
        self.outlineWidthPoints = Double(AnnotationOutlineWidth(exactPoints: CGFloat(outlineWidthPoints)).points)
        self.highlighterOpacity = Double(AnnotationHighlighterOpacity(alpha: CGFloat(highlighterOpacity)).alpha)
        self.magnifierCornerRatio = (min(max(magnifierCornerRatio, 0.0), 1.0) * 100.0).rounded() / 100.0
    }

    public init(
        activeTool: AnnotationTool,
        color: AnnotationColor,
        strokeWidth: AnnotationStrokeWidth,
        outlineColor: AnnotationColor?,
        outlineWidth: AnnotationOutlineWidth,
        highlighterOpacity: AnnotationHighlighterOpacity = .default,
        magnifierCornerRatio: CGFloat = AnnotationItem.defaultMagnifierCornerRatio
    ) {
        self.init(
            activeTool: activeTool,
            colorHex: color.hexString,
            strokeWidthPoints: Double(strokeWidth.strokePoints),
            outlineColorHex: outlineColor?.hexString,
            outlineWidthPoints: Double(outlineWidth.points),
            highlighterOpacity: Double(highlighterOpacity.alpha),
            magnifierCornerRatio: Double(magnifierCornerRatio)
        )
    }

    public var resolvedColor: AnnotationColor {
        AnnotationColor(hexString: colorHex) ?? .red
    }

    public var resolvedStrokeWidth: AnnotationStrokeWidth {
        AnnotationStrokeWidth(points: CGFloat(strokeWidthPoints))
    }

    public var resolvedOutlineColor: AnnotationColor? {
        outlineColorHex.flatMap { AnnotationColor(hexString: $0) }
    }

    public var resolvedOutlineWidth: AnnotationOutlineWidth {
        AnnotationOutlineWidth(exactPoints: CGFloat(outlineWidthPoints))
    }

    public var resolvedHighlighterOpacity: AnnotationHighlighterOpacity {
        AnnotationHighlighterOpacity(alpha: CGFloat(highlighterOpacity))
    }

    private enum CodingKeys: String, CodingKey {
        case activeTool, colorHex, strokeWidthPoints, outlineColorHex, outlineWidthPoints, highlighterOpacity, magnifierCornerRatio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = Self.default
        let toolRaw = try c.decodeIfPresent(String.self, forKey: .activeTool)
        let tool = toolRaw.flatMap(AnnotationTool.init(rawValue:)) ?? def.activeTool
        let colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? def.colorHex
        let strokePts = try c.decodeIfPresent(Double.self, forKey: .strokeWidthPoints) ?? def.strokeWidthPoints
        let outlineHex = try c.decodeIfPresent(String.self, forKey: .outlineColorHex)
        let outlinePts = try c.decodeIfPresent(Double.self, forKey: .outlineWidthPoints) ?? def.outlineWidthPoints
        let hlOpacity = try c.decodeIfPresent(Double.self, forKey: .highlighterOpacity) ?? def.highlighterOpacity
        let magCorner = try c.decodeIfPresent(Double.self, forKey: .magnifierCornerRatio) ?? def.magnifierCornerRatio
        self.init(
            activeTool: tool,
            colorHex: colorHex,
            strokeWidthPoints: strokePts,
            outlineColorHex: outlineHex,
            outlineWidthPoints: outlinePts,
            highlighterOpacity: hlOpacity,
            magnifierCornerRatio: magCorner
        )
    }
}

/// Dock 悬停液态玻璃窗口预览配置域。
public struct DockPreviewSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// 悬停在 Dock 图标上触发预览的延迟（毫秒，默认 0ms 即时响应）
    public var hoverDelayMs: Int
    /// 目标应用仅有 1 个窗口时是否同样展示预览卡片
    public var showWhenSingleWindow: Bool

    public static let `default` = DockPreviewSettings(
        enabled: true,
        hoverDelayMs: 0,
        showWhenSingleWindow: true
    )

    public init(
        enabled: Bool = true,
        hoverDelayMs: Int = 0,
        showWhenSingleWindow: Bool = true
    ) {
        self.enabled = enabled
        self.hoverDelayMs = min(max(hoverDelayMs, 0), 800)
        self.showWhenSingleWindow = showWhenSingleWindow
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, hoverDelayMs, showWhenSingleWindow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = Self.default
        self.init(
            enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? def.enabled,
            hoverDelayMs: try c.decodeIfPresent(Int.self, forKey: .hoverDelayMs) ?? def.hoverDelayMs,
            showWhenSingleWindow: try c.decodeIfPresent(Bool.self, forKey: .showWhenSingleWindow) ?? def.showWhenSingleWindow
        )
    }
}

/// Tei 顶层版本化配置文件结构，后续新增功能域只需平级扩展带默认值的子配置 struct。
public struct TeiSettings: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var general: GeneralSettings
    public var capture: CaptureSettings
    public var pin: PinSettings
    public var ocr: OCRSettings
    public var annotation: AnnotationSettings
    public var recording: ScreenRecordingSettings
    public var dockPreview: DockPreviewSettings

    public static let `default` = TeiSettings(
        schemaVersion: currentSchemaVersion,
        general: .default,
        capture: .default,
        pin: .default,
        ocr: .default,
        annotation: .default,
        recording: .default,
        dockPreview: .default
    )

    public init(
        schemaVersion: Int = currentSchemaVersion,
        general: GeneralSettings = .default,
        capture: CaptureSettings = .default,
        pin: PinSettings = .default,
        ocr: OCRSettings = .default,
        annotation: AnnotationSettings = .default,
        recording: ScreenRecordingSettings = .default,
        dockPreview: DockPreviewSettings = .default
    ) {
        self.schemaVersion = schemaVersion
        self.general = general
        self.capture = capture
        self.pin = pin
        self.ocr = ocr
        self.annotation = annotation
        self.recording = recording
        self.dockPreview = dockPreview
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, general, capture, pin, ocr, annotation, recording, dockPreview
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.general = try c.decodeIfPresent(GeneralSettings.self, forKey: .general) ?? .default
        self.capture = try c.decodeIfPresent(CaptureSettings.self, forKey: .capture) ?? .default
        self.pin = try c.decodeIfPresent(PinSettings.self, forKey: .pin) ?? .default
        self.ocr = try c.decodeIfPresent(OCRSettings.self, forKey: .ocr) ?? .default
        self.annotation = try c.decodeIfPresent(AnnotationSettings.self, forKey: .annotation) ?? .default
        self.recording = try c.decodeIfPresent(ScreenRecordingSettings.self, forKey: .recording) ?? .default
        self.dockPreview = try c.decodeIfPresent(DockPreviewSettings.self, forKey: .dockPreview) ?? .default
    }
}
