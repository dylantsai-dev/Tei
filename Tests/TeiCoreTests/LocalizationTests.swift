import Foundation
import Testing
@testable import TeiCore

@Suite("Localization Tests")
struct LocalizationTests {
    private static func extractPlaceholders(from template: String) -> [String] {
        var result: [String] = []
        let chars = Array(template)
        var i = 0
        while i + 1 < chars.count {
            if chars[i] == "%" {
                let next = chars[i + 1]
                if next == "%" {
                    i += 2
                    continue
                }
                if next == "@" || next == "d" {
                    result.append("%\(next)")
                    i += 2
                    continue
                }
            }
            i += 1
        }
        return result
    }

    @Test("内置 12 种目标语言标识完整且母语显示名唯一")
    func allTwelveLanguagesPresent() {
        let expected: [String] = [
            "en", "zh-Hans", "zh-Hant", "ja", "ko", "es",
            "de", "fr", "pt-BR", "it", "ru", "id",
        ]
        #expect(AppLanguage.allCases.map(\.rawValue) == expected)
        #expect(Set(AppLanguage.allCases.map(\.nativeDisplayName)).count == 12)
    }

    @Test("全部 12 种语言的每个 L10nKey 均非空且格式化占位符与英文基准严格一致")
    func allTranslationsCompleteAndPlaceholderSafe() {
        for key in L10nKey.allCases {
            let base = L10n.string(key, in: .en)
            #expect(!base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty en key: \(key)")
            let expectedPlaceholders = Self.extractPlaceholders(from: base)

            for lang in AppLanguage.allCases {
                let localized = L10n.string(key, in: lang)
                #expect(
                    !localized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty translation for \(lang.rawValue).\(key.rawValue)"
                )
                let actualPlaceholders = Self.extractPlaceholders(from: localized)
                #expect(
                    actualPlaceholders == expectedPlaceholders,
                    "Placeholder mismatch for \(lang.rawValue).\(key.rawValue): expected \(expectedPlaceholders), got \(actualPlaceholders)"
                )
            }
        }
    }

    @Test("系统偏好语言列表能准确匹配 12 种语言并正确区分简繁中文与回退英文")
    func resolvesSystemPreferredLanguages() {
        #expect(AppLanguage.resolve(preferredLanguages: ["zh-CN"]) == .zhHans)
        #expect(AppLanguage.resolve(preferredLanguages: ["zh-Hans-CN"]) == .zhHans)
        #expect(AppLanguage.resolve(preferredLanguages: ["zh-TW"]) == .zhHant)
        #expect(AppLanguage.resolve(preferredLanguages: ["zh-Hant-HK"]) == .zhHant)
        #expect(AppLanguage.resolve(preferredLanguages: ["ja-JP"]) == .ja)
        #expect(AppLanguage.resolve(preferredLanguages: ["ko-KR"]) == .ko)
        #expect(AppLanguage.resolve(preferredLanguages: ["es-419"]) == .es)
        #expect(AppLanguage.resolve(preferredLanguages: ["de-AT"]) == .de)
        #expect(AppLanguage.resolve(preferredLanguages: ["fr-CA"]) == .fr)
        #expect(AppLanguage.resolve(preferredLanguages: ["pt-BR"]) == .ptBR)
        #expect(AppLanguage.resolve(preferredLanguages: ["pt-PT"]) == .ptBR)
        #expect(AppLanguage.resolve(preferredLanguages: ["it-IT"]) == .it)
        #expect(AppLanguage.resolve(preferredLanguages: ["ru-RU"]) == .ru)
        #expect(AppLanguage.resolve(preferredLanguages: ["id-ID"]) == .id)
        #expect(AppLanguage.resolve(preferredLanguages: ["sv-SE", "nb-NO"]) == .en)
        #expect(AppLanguage.resolve(preferredLanguages: ["sv-SE", "ja-JP"]) == .ja)
    }

    @Test("config.json 语言字段支持别名容错解析与持久化热切换")
    @MainActor
    func languagePreferenceConfigRoundTripAndLiveSwitch() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiL10nTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir)
            L10n.setPreference(.system)
        }

        let fileURL = dir.appendingPathComponent("config.json")
        let aliasJSON = """
        {
          "general": {
            "language": "zh-TW"
          }
        }
        """
        try Data(aliasJSON.utf8).write(to: fileURL)

        let store = ConfigStore(fileURL: fileURL)
        #expect(store.settings.general.language == .fixed(.zhHant))

        try store.update { $0.general.language = .fixed(.ja) }
        let reloaded = ConfigStore(fileURL: fileURL)
        #expect(reloaded.settings.general.language == .fixed(.ja))

        L10n.setPreference(.fixed(.ja))
        #expect(L10n.currentLanguage == .ja)
        #expect(L10n.string(.toolbarCopy) == "コピー")
        #expect(L10n.format(.menuShowAllPins, 3) == "すべてのピンを表示（3）")

        L10n.setPreference(.fixed(.en))
        #expect(L10n.string(.toolbarCopy) == "Copy")
    }
}
