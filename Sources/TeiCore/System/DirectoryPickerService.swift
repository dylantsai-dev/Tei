import AppKit

/// 面向 .accessory 菜单栏常驻应用的目录选择服务，自动激活窗口确保面板置顶显示。
@MainActor
public struct DirectoryPickerService {
    public init() {}

    public func pickDirectory(startingAt initialURL: URL?) -> URL? {
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        panel.title = L10n.string(.pickerSaveDirectoryTitle)
        panel.prompt = L10n.string(.pickerSaveDirectoryPrompt)
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let initialURL, FileManager.default.fileExists(atPath: initialURL.path) {
            panel.directoryURL = initialURL
        }

        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}
