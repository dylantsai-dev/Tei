import AppKit

public struct StatusMenuState: Sendable {
    public let pinCount: Int
    public let pinsHidden: Bool
    public let autoSaveEnabled: Bool
    public let saveDirectoryDisplay: String
    public let isRecording: Bool
    public let isRecordingPaused: Bool
    public let recordingElapsedText: String
    public let recordingDirectoryDisplay: String
    public let recordingMicEnabled: Bool
    public let recordingMicDeviceID: String?
    public let recordingSystemAudioEnabled: Bool
    public let recordingAutoFollowEnabled: Bool
    public let recordingCountdownEnabled: Bool
    public let recordingAutoCopyFile: Bool
    public let recordingQuality: RecordingQualityPreset
    public let recordingFPS: Int
    public let hasLastRecording: Bool
    public let dockPreviewEnabled: Bool
    public let availableMicrophones: [AudioInputDevice]
    public let languagePreference: AppLanguagePreference
    public let launchAtLoginEnabled: Bool

    public static let empty = StatusMenuState(
        pinCount: 0,
        pinsHidden: false,
        autoSaveEnabled: false,
        saveDirectoryDisplay: AutoSaveSettings.default.directory,
        isRecording: false,
        isRecordingPaused: false,
        recordingElapsedText: "00:00",
        recordingDirectoryDisplay: ScreenRecordingSettings.default.directory,
        recordingMicEnabled: false,
        recordingMicDeviceID: nil,
        recordingSystemAudioEnabled: false,
        recordingAutoFollowEnabled: true,
        recordingCountdownEnabled: true,
        recordingAutoCopyFile: true,
        recordingQuality: .balanced,
        recordingFPS: 30,
        hasLastRecording: false,
        dockPreviewEnabled: true,
        availableMicrophones: [],
        languagePreference: .system,
        launchAtLoginEnabled: false
    )
}

@MainActor
public struct StatusMenuActions {
    public let onCapture: () -> Void
    public let onRecordFullScreen: () -> Void
    public let onPinClipboard: () -> Void
    public let onToggleRecordingPause: () -> Void
    public let onStopRecording: () -> Void
    public let onToggleRecordingMic: () -> Void
    public let onSelectRecordingMicDevice: (String?) -> Void
    public let onToggleRecordingSystemAudio: () -> Void
    public let onToggleRecordingAutoFollow: () -> Void
    public let onToggleRecordingCountdown: () -> Void
    public let onToggleRecordingAutoCopyFile: () -> Void
    public let onSelectRecordingQuality: (RecordingQualityPreset) -> Void
    public let onSelectRecordingFPS: (Int) -> Void
    public let onChooseRecordingDirectory: () -> Void
    public let onRevealRecordingDirectory: () -> Void
    public let onRevealLastRecording: () -> Void
    public let onToggleDockPreview: () -> Void
    public let onToggleAutoSave: () -> Void
    public let onChooseSaveDirectory: () -> Void
    public let onRevealSaveDirectory: () -> Void
    public let onSelectLanguage: (AppLanguagePreference) -> Void
    public let onOpenOCRSettings: () -> Void
    public let onOpenConfigFile: () -> Void
    public let onTogglePinsVisibility: () -> Void
    public let onCloseAllPins: () -> Void
    public let onToggleLaunchAtLogin: () -> Void
    public let onOpenPermissionSettings: () -> Void
    public let onQuit: () -> Void
}

@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate {
    private let stateProvider: () -> StatusMenuState
    private let menuBuilder: StatusMenuBuilder
    private var statusItem: NSStatusItem?

    public init(
        stateProvider: @escaping () -> StatusMenuState,
        actions: StatusMenuActions
    ) {
        self.stateProvider = stateProvider
        self.menuBuilder = StatusMenuBuilder(actions: actions)
        super.init()
    }

    public func install() {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = loadStatusBarImage()
            button.imagePosition = .imageOnly
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu

        self.statusItem = item
        refreshLocalizedStrings()
    }

    public func updateRecordingIndicator(isRecording: Bool, isPaused: Bool = false, elapsedText: String) {
        guard let button = statusItem?.button else { return }
        if isRecording {
            button.imagePosition = .imageLeading
            let color = isPaused
                ? NSColor(srgbRed: 1.0, green: 0.65, blue: 0.12, alpha: 1.0)
                : NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 1.0)
            let symbol = isPaused ? "⏸" : "●"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: color,
            ]
            button.attributedTitle = NSAttributedString(string: " \(symbol) \(elapsedText)", attributes: attrs)
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            button.imagePosition = .imageOnly
        }
    }

    public func refreshLocalizedStrings() {
        statusItem?.button?.toolTip = L10n.format(
            .statusTooltip,
            AppConfiguration.appName,
            AppConfiguration.captureHotKey.displayLabel
        )
    }

    private func loadStatusBarImage() -> NSImage? {
        if let custom = Bundle.main.image(forResource: NSImage.Name("StatusBarIcon")) {
            custom.size = NSSize(width: 22, height: 18)
            custom.isTemplate = false
            return custom
        }
        let fallback = NSImage(
            systemSymbolName: AppConfiguration.statusBarSymbolName,
            accessibilityDescription: AppConfiguration.appName
        )
        fallback?.isTemplate = true
        return fallback
    }

    public func uninstall() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
    }

    public func menuWillOpen(_ menu: NSMenu) {
        menuBuilder.rebuild(menu: menu, state: stateProvider())
    }
}
