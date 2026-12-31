import Foundation

public enum ConfigReloadOutcome: Sendable, Equatable {
    case unchanged
    case reloaded
    case failedBackedUp(backupURL: URL)
}

/// 本地 JSON 配置文件管理器：支持首次自动初始化、原子持久化、按内容热重载与坏配置备份保护。
@MainActor
public final class ConfigStore {
    public let fileURL: URL
    public private(set) var settings: TeiSettings

    private let fileManager: FileManager
    private var lastLoadedData: Data?

    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent(AppConfiguration.appName, isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    public static func abbreviatePath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    public init(
        fileURL: URL = ConfigStore.defaultFileURL,
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.settings = .default
        bootstrapOrLoad()
    }

    /// 修改配置并原子写入磁盘
    public func update(_ mutate: (inout TeiSettings) -> Void) throws {
        var next = settings
        mutate(&next)
        next.schemaVersion = TeiSettings.currentSchemaVersion
        try persist(next)
        settings = next
    }

    /// 若磁盘配置文件被外部删除，使用当前内存配置重建；若缺少新版本新增的顶层字段（如 ocr/general），无损补全到磁盘方便用户直接填写。
    public func ensureFileExistsAndSyncSchema() {
        if !fileManager.fileExists(atPath: fileURL.path) {
            try? persist(settings)
            return
        }
        guard let data = try? Data(contentsOf: fileURL),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        if raw["ocr"] == nil || raw["general"] == nil || raw["annotation"] == nil || raw["recording"] == nil {
            try? persist(settings)
        }
    }

    /// 零后台开销热重载：直接比对磁盘原始字节，规避 URL.resourceValues 缓存与同秒改写漏检问题
    @discardableResult
    public func reloadIfModified() -> ConfigReloadOutcome {
        guard fileManager.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return .unchanged
        }
        guard data != lastLoadedData else {
            return .unchanged
        }

        do {
            let decoded = try JSONDecoder().decode(TeiSettings.self, from: data)
            settings = decoded
            lastLoadedData = data
            return .reloaded
        } catch {
            lastLoadedData = data
            if let backupURL = backupCorruptedConfig() {
                return .failedBackedUp(backupURL: backupURL)
            }
            return .unchanged
        }
    }

    private func bootstrapOrLoad() {
        if fileManager.fileExists(atPath: fileURL.path) {
            do {
                let data = try Data(contentsOf: fileURL)
                settings = try JSONDecoder().decode(TeiSettings.self, from: data)
                lastLoadedData = data
                return
            } catch {
                _ = backupCorruptedConfig()
            }
        }

        // 文件不存在或已备份损坏文件，自动生成一份规范的默认 config.json
        settings = .default
        try? persist(settings)
    }

    private func persist(_ value: TeiSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: dir.path) {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A) // 末尾换行，CLI 与编辑器体验更佳

        try data.write(to: fileURL, options: .atomic)
        lastLoadedData = data
    }

    private func backupCorruptedConfig() -> URL? {
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let backupName = "config.invalid.\(stamp).json"
        let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent(backupName)

        try? fileManager.removeItem(at: backupURL)
        do {
            try fileManager.copyItem(at: fileURL, to: backupURL)
            return backupURL
        } catch {
            return nil
        }
    }
}
