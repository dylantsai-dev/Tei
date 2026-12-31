import Foundation
import Testing
@testable import TeiCore

@Suite("ConfigStore Tests")
struct ConfigStoreTests {
    private func makeTempConfigURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeiConfigTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.json", isDirectory: false)
    }

    @Test("首次初始化自动生成默认 config.json 且支持修改持久化")
    @MainActor
    func bootstrapAndUpdateRoundTrip() throws {
        let fileURL = try makeTempConfigURL()
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        let store = ConfigStore(fileURL: fileURL)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        #expect(store.settings == .default)

        try store.update { settings in
            settings.capture.autoSave.enabled = true
            settings.capture.autoSave.directory = "~/Desktop/Shots"
            settings.capture.autoSave.triggers = [.copy]
            settings.pin.showBorderByDefault = false
        }

        let reloadedStore = ConfigStore(fileURL: fileURL)
        #expect(reloadedStore.settings.capture.autoSave.enabled == true)
        #expect(reloadedStore.settings.capture.autoSave.directory == "~/Desktop/Shots")
        #expect(reloadedStore.settings.capture.autoSave.triggers == [.copy])
        #expect(reloadedStore.settings.pin.showBorderByDefault == false)
    }

    @Test("缺少部分字段的精简 JSON 自动容错回退到默认值")
    @MainActor
    func partialJSONFallsBackToDefaults() throws {
        let fileURL = try makeTempConfigURL()
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        let minimalJSON = """
        {
          "capture": {
            "autoSave": {
              "enabled": true
            }
          }
        }
        """
        try Data(minimalJSON.utf8).write(to: fileURL)

        let store = ConfigStore(fileURL: fileURL)
        #expect(store.settings.schemaVersion == TeiSettings.currentSchemaVersion)
        #expect(store.settings.capture.autoSave.enabled == true)
        #expect(store.settings.capture.autoSave.directory == "~/Pictures/Tei")
        #expect(store.settings.capture.autoSave.triggers == [.copy, .pin])
        #expect(store.settings.pin.showBorderByDefault == true)
    }

    @Test("外部手改 config.json 后 reloadIfModified 自动热重载")
    @MainActor
    func hotReloadsWhenExternallyModified() throws {
        let fileURL = try makeTempConfigURL()
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        let store = ConfigStore(fileURL: fileURL)
        #expect(store.reloadIfModified() == .unchanged)

        let edited = """
        {
          "schemaVersion": 1,
          "capture": {
            "autoSave": {
              "enabled": true,
              "directory": "~/Pictures/CustomTei",
              "fileNamePrefix": "Shot"
            }
          },
          "pin": {
            "showBorderByDefault": false
          }
        }
        """
        try Data(edited.utf8).write(to: fileURL)

        let outcome = store.reloadIfModified()
        #expect(outcome == .reloaded)
        #expect(store.reloadIfModified() == .unchanged)
        #expect(store.settings.capture.autoSave.enabled == true)
        #expect(store.settings.capture.autoSave.fileNamePrefix == "Shot")
        #expect(store.settings.pin.showBorderByDefault == false)
    }

    @Test("损坏的 JSON 不会静默销毁，而是备份为 config.invalid.*.json")
    @MainActor
    func corruptedJSONCreatesBackupAndPreservesInMemorySettings() throws {
        let fileURL = try makeTempConfigURL()
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        let store = ConfigStore(fileURL: fileURL)
        try store.update { $0.capture.autoSave.enabled = true }

        try Data("{ broken json !!!".utf8).write(to: fileURL)

        let outcome = store.reloadIfModified()
        if case .failedBackedUp(let backupURL) = outcome {
            #expect(FileManager.default.fileExists(atPath: backupURL.path))
            #expect(backupURL.lastPathComponent.hasPrefix("config.invalid."))
        } else {
            Issue.record("Expected failedBackedUp outcome, got \(outcome)")
        }

        // 未再次修改坏文件前重复触发不应反复刷备份
        #expect(store.reloadIfModified() == .unchanged)

        // 内存配置保持上次有效值，不影响正常使用
        #expect(store.settings.capture.autoSave.enabled == true)
    }
}
