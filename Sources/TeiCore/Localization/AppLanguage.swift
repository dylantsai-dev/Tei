import Foundation

/// Tei 支持的 12 种显示语言（规范 BCP-47 标识）。
public enum AppLanguage: String, CaseIterable, Sendable, Hashable {
    case en = "en"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case ja = "ja"
    case ko = "ko"
    case es = "es"
    case de = "de"
    case fr = "fr"
    case ptBR = "pt-BR"
    case it = "it"
    case ru = "ru"
    case id = "id"

    /// 在语言选择器中展示的母语名称（不受当前界面语言影响，避免误选后找不到母语）
    public var nativeDisplayName: String {
        switch self {
        case .en:     return "English"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .ja:     return "日本語"
        case .ko:     return "한국어"
        case .es:     return "Español"
        case .de:     return "Deutsch"
        case .fr:     return "Français"
        case .ptBR:   return "Português (Brasil)"
        case .it:     return "Italiano"
        case .ru:     return "Русский"
        case .id:     return "Bahasa Indonesia"
        }
    }

    /// 对应 macOS `.lproj` 目录名
    public var lprojCode: String { rawValue }

    /// 宽容解析常见语言标签与别名（如 zh-CN / zh-TW / pt / ja-JP）
    public static func match(identifier raw: String) -> AppLanguage? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        guard !normalized.isEmpty else { return nil }

        // 先匹配中文脚本与地区，避免 zh-TW / zh-HK 误落到简体
        if normalized.hasPrefix("zh") {
            if normalized.contains("hant")
                || normalized.contains("-tw")
                || normalized.contains("-hk")
                || normalized.contains("-mo")
            {
                return .zhHant
            }
            return .zhHans
        }

        let primary = normalized.split(separator: "-").first.map(String.init) ?? normalized
        switch primary {
        case "en": return .en
        case "ja": return .ja
        case "ko": return .ko
        case "es": return .es
        case "de": return .de
        case "fr": return .fr
        case "pt": return .ptBR
        case "it": return .it
        case "ru": return .ru
        case "id", "in": return .id
        default:   return nil
        }
    }

    /// 从系统偏好语言列表依次匹配最合适的支持语言，均不匹配时回退英语。
    public static func resolve(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        for tag in preferredLanguages {
            if let matched = match(identifier: tag) {
                return matched
            }
        }
        return .en
    }
}

/// 持久化到 config.json 的语言偏好：支持跟随系统或手动锁定 12 种语言之一。
public enum AppLanguagePreference: RawRepresentable, Codable, CaseIterable, Sendable, Hashable {
    case system
    case fixed(AppLanguage)

    public static var allCases: [AppLanguagePreference] {
        [.system] + AppLanguage.allCases.map(Self.fixed)
    }

    public var rawValue: String {
        switch self {
        case .system:            return "system"
        case .fixed(let lang):   return lang.rawValue
        }
    }

    public init?(rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty || trimmed == "system" || trimmed == "auto" {
            self = .system
            return
        }
        if let matched = AppLanguage.match(identifier: trimmed) {
            self = .fixed(matched)
            return
        }
        return nil
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        switch self {
        case .system:
            return AppLanguage.resolve(preferredLanguages: preferredLanguages)
        case .fixed(let lang):
            return lang
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? "system"
        self = AppLanguagePreference(rawValue: raw) ?? .system
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
