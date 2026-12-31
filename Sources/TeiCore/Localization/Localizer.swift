import Foundation
import os

/// 线程安全、零字典堆分配的多语言查询引擎，支持运行时即时热切换（无需重启应用）。
public enum L10n {
    private static let stateLock = OSAllocatedUnfairLock<State>(
        initialState: State(
            preference: .system,
            activeLanguage: AppLanguage.resolve()
        )
    )

    private struct State: Sendable {
        var preference: AppLanguagePreference
        var activeLanguage: AppLanguage
    }

    public static var currentPreference: AppLanguagePreference {
        stateLock.withLock { $0.preference }
    }

    public static var currentLanguage: AppLanguage {
        stateLock.withLock { $0.activeLanguage }
    }

    /// 更新当前语言偏好并立即生效，返回实际生效的具体语言。
    @discardableResult
    public static func setPreference(
        _ preference: AppLanguagePreference,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> AppLanguage {
        let resolved = preference.resolved(preferredLanguages: preferredLanguages)
        stateLock.withLock { state in
            state.preference = preference
            state.activeLanguage = resolved
        }
        return resolved
    }

    /// 读取当前生效语言的静态文案。
    public static func string(_ key: L10nKey) -> String {
        string(key, in: currentLanguage)
    }

    /// 读取当前生效语言的格式化文案。
    public static func format(_ key: L10nKey, _ args: CVarArg...) -> String {
        let template = string(key, in: currentLanguage)
        return String(format: template, locale: Locale(identifier: currentLanguage.rawValue), arguments: args)
    }

    /// 读取指定语言的原始文案模板（供单元测试与语言预览使用）。
    public static func string(_ key: L10nKey, in language: AppLanguage) -> String {
        switch language {
        case .en:     return StringsEN.value(for: key)
        case .zhHans: return StringsZhHans.value(for: key)
        case .zhHant: return StringsZhHant.value(for: key)
        case .ja:     return StringsJA.value(for: key)
        case .ko:     return StringsKO.value(for: key)
        case .es:     return StringsES.value(for: key)
        case .de:     return StringsDE.value(for: key)
        case .fr:     return StringsFR.value(for: key)
        case .ptBR:   return StringsPtBR.value(for: key)
        case .it:     return StringsIT.value(for: key)
        case .ru:     return StringsRU.value(for: key)
        case .id:     return StringsID.value(for: key)
        }
    }
}
