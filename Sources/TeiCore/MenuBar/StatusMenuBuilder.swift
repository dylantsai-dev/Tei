import AppKit

@MainActor
public final class StatusMenuBuilder: NSObject {
    private let actions: StatusMenuActions

    public init(actions: StatusMenuActions) {
        self.actions = actions
        super.init()
    }

    public func rebuild(menu: NSMenu, state: StatusMenuState) {
        menu.removeAllItems()

        if state.isRecording {
            menu.addItem(makeItem(
                title: L10n.string(state.isRecordingPaused ? .menuResumeRecording : .menuPauseRecording),
                action: #selector(handleToggleRecordingPause)
            ))
            menu.addItem(makeItem(
                title: L10n.format(.menuStopRecording, state.recordingElapsedText),
                action: #selector(handleStopRecording)
            ))
            menu.addItem(.separator())
        }

        menu.addItem(makeItem(
            title: L10n.format(.menuCapture, AppConfiguration.captureHotKey.displayLabel),
            action: #selector(handleCapture)
        ))
        let fullRecordItem = makeItem(
            title: L10n.format(.menuRecordFullScreen, AppConfiguration.recordHotKey.displayLabel),
            action: #selector(handleRecordFullScreen)
        )
        fullRecordItem.isEnabled = !state.isRecording
        menu.addItem(fullRecordItem)

        menu.addItem(makeItem(
            title: L10n.format(.menuPinClipboard, AppConfiguration.pinClipboardHotKey.displayLabel),
            action: #selector(handlePinClipboard)
        ))

        menu.addItem(.separator())

        let autoSaveItem = makeItem(title: L10n.string(.menuAutoSave), action: #selector(handleToggleAutoSave))
        autoSaveItem.state = state.autoSaveEnabled ? .on : .off
        menu.addItem(autoSaveItem)

        let saveLocationItem = NSMenuItem(title: L10n.string(.menuSaveLocation), action: nil, keyEquivalent: "")
        saveLocationItem.submenu = buildSaveLocationSubmenu(pathDisplay: state.saveDirectoryDisplay)
        menu.addItem(saveLocationItem)

        let recSettingsItem = NSMenuItem(title: L10n.string(.menuRecordingSettings), action: nil, keyEquivalent: "")
        recSettingsItem.submenu = buildRecordingSettingsSubmenu(state: state)
        menu.addItem(recSettingsItem)

        let dockPreviewItem = makeItem(
            title: L10n.string(.menuDockPreview),
            action: #selector(handleToggleDockPreview)
        )
        dockPreviewItem.state = state.dockPreviewEnabled ? .on : .off
        menu.addItem(dockPreviewItem)

        menu.addItem(.separator())

        let togglePinTitle = state.pinsHidden
            ? L10n.format(.menuShowAllPins, state.pinCount)
            : L10n.format(.menuHideAllPins, state.pinCount)
        let togglePinItem = makeItem(title: togglePinTitle, action: #selector(handleTogglePinsVisibility))
        togglePinItem.isEnabled = state.pinCount > 0
        menu.addItem(togglePinItem)

        let closePinsItem = makeItem(title: L10n.string(.menuCloseAllPins), action: #selector(handleCloseAllPins))
        closePinsItem.isEnabled = state.pinCount > 0
        menu.addItem(closePinsItem)

        menu.addItem(.separator())

        let languageItem = NSMenuItem(title: L10n.string(.menuLanguage), action: nil, keyEquivalent: "")
        languageItem.submenu = buildLanguageSubmenu(selected: state.languagePreference)
        menu.addItem(languageItem)

        menu.addItem(makeItem(title: L10n.string(.menuOCRSettings), action: #selector(handleOpenOCRSettings)))
        menu.addItem(makeItem(title: L10n.string(.menuOpenConfigFile), action: #selector(handleOpenConfigFile)))

        let launchItem = makeItem(title: L10n.string(.menuLaunchAtLogin), action: #selector(handleToggleLaunchAtLogin))
        launchItem.state = state.launchAtLoginEnabled ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(makeItem(
            title: L10n.string(.menuScreenPermissionSettings),
            action: #selector(handleOpenPermissionSettings)
        ))

        menu.addItem(.separator())

        menu.addItem(makeItem(
            title: L10n.format(.menuQuit, AppConfiguration.appName),
            action: #selector(handleQuit),
            keyEquivalent: "q"
        ))
    }

    private func buildSaveLocationSubmenu(pathDisplay: String) -> NSMenu {
        let submenu = NSMenu()
        let pathItem = NSMenuItem(title: pathDisplay, action: nil, keyEquivalent: "")
        pathItem.isEnabled = false
        submenu.addItem(pathItem)
        submenu.addItem(.separator())
        submenu.addItem(makeItem(
            title: L10n.string(.menuChooseSaveDirectory),
            action: #selector(handleChooseSaveDirectory)
        ))
        submenu.addItem(makeItem(
            title: L10n.string(.menuRevealInFinder),
            action: #selector(handleRevealSaveDirectory)
        ))
        return submenu
    }

    private func buildRecordingSettingsSubmenu(state: StatusMenuState) -> NSMenu {
        let submenu = NSMenu()

        let qualityItem = NSMenuItem(title: L10n.string(.menuRecordingQuality), action: nil, keyEquivalent: "")
        qualityItem.submenu = buildRecordingQualitySubmenu(selected: state.recordingQuality)
        submenu.addItem(qualityItem)

        let fpsItem = NSMenuItem(title: L10n.string(.menuRecordingFPS), action: nil, keyEquivalent: "")
        fpsItem.submenu = buildRecordingFPSSubmenu(selected: state.recordingFPS)
        submenu.addItem(fpsItem)

        let micItem = NSMenuItem(title: L10n.string(.menuRecordingMicrophone), action: nil, keyEquivalent: "")
        micItem.submenu = buildRecordingMicSubmenu(state: state)
        submenu.addItem(micItem)

        let sysAudioItem = makeItem(
            title: L10n.string(.menuRecordingSystemAudio),
            action: #selector(handleToggleRecordingSystemAudio)
        )
        sysAudioItem.state = state.recordingSystemAudioEnabled ? .on : .off
        submenu.addItem(sysAudioItem)

        let autoFollowItem = makeItem(
            title: L10n.string(.menuRecordingAutoFollow),
            action: #selector(handleToggleRecordingAutoFollow)
        )
        autoFollowItem.state = state.recordingAutoFollowEnabled ? .on : .off
        submenu.addItem(autoFollowItem)

        let countdownItem = makeItem(
            title: L10n.string(.menuRecordingCountdown),
            action: #selector(handleToggleRecordingCountdown)
        )
        countdownItem.state = state.recordingCountdownEnabled ? .on : .off
        submenu.addItem(countdownItem)

        let autoCopyItem = makeItem(
            title: L10n.string(.menuRecordingAutoCopyFile),
            action: #selector(handleToggleRecordingAutoCopyFile)
        )
        autoCopyItem.state = state.recordingAutoCopyFile ? .on : .off
        submenu.addItem(autoCopyItem)

        submenu.addItem(.separator())

        let locationItem = NSMenuItem(title: L10n.string(.menuRecordingSaveLocation), action: nil, keyEquivalent: "")
        locationItem.submenu = buildRecordingLocationSubmenu(pathDisplay: state.recordingDirectoryDisplay)
        submenu.addItem(locationItem)

        let revealLastItem = makeItem(
            title: L10n.string(.menuRevealLastRecording),
            action: #selector(handleRevealLastRecording)
        )
        revealLastItem.isEnabled = state.hasLastRecording
        submenu.addItem(revealLastItem)

        return submenu
    }

    private func buildRecordingLocationSubmenu(pathDisplay: String) -> NSMenu {
        let submenu = NSMenu()
        let pathItem = NSMenuItem(title: pathDisplay, action: nil, keyEquivalent: "")
        pathItem.isEnabled = false
        submenu.addItem(pathItem)
        submenu.addItem(.separator())
        submenu.addItem(makeItem(
            title: L10n.string(.menuChooseSaveDirectory),
            action: #selector(handleChooseRecordingDirectory)
        ))
        submenu.addItem(makeItem(
            title: L10n.string(.menuRevealInFinder),
            action: #selector(handleRevealRecordingDirectory)
        ))
        return submenu
    }

    private func buildRecordingMicSubmenu(state: StatusMenuState) -> NSMenu {
        let submenu = NSMenu()

        let offItem = makeItem(title: L10n.string(.recordMicOff), action: #selector(handleDisableRecordingMic))
        offItem.state = state.recordingMicEnabled ? .off : .on
        submenu.addItem(offItem)
        submenu.addItem(.separator())

        let defaultName = state.availableMicrophones.first(where: { $0.isDefault })?.name
            ?? L10n.string(.recordMicSystemDefaultFallback)
        let defaultItem = makeItem(
            title: L10n.format(.recordMicSystemDefault, defaultName),
            action: #selector(handleSelectRecordingMicSystemDefault)
        )
        defaultItem.state = (state.recordingMicEnabled && state.recordingMicDeviceID == nil) ? .on : .off
        submenu.addItem(defaultItem)

        if !state.availableMicrophones.isEmpty {
            submenu.addItem(.separator())
            for device in state.availableMicrophones {
                let item = makeItem(title: device.name, action: #selector(handleSelectRecordingMicDevice(_:)))
                item.representedObject = device.id
                item.state = (state.recordingMicEnabled && state.recordingMicDeviceID == device.id) ? .on : .off
                submenu.addItem(item)
            }
        }
        return submenu
    }

    private func buildRecordingQualitySubmenu(selected: RecordingQualityPreset) -> NSMenu {
        let submenu = NSMenu()
        let presets: [(RecordingQualityPreset, L10nKey)] = [
            (.compact, .recordQualityCompact),
            (.balanced, .recordQualityBalanced),
            (.original, .recordQualityHigh),
        ]
        for (preset, key) in presets {
            let item = makeItem(title: L10n.string(key), action: #selector(handleSelectRecordingQuality(_:)))
            item.representedObject = preset.rawValue
            item.state = (selected == preset) ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    private func buildRecordingFPSSubmenu(selected: Int) -> NSMenu {
        let submenu = NSMenu()
        for fps in ScreenRecordingSettings.supportedFPS {
            let item = makeItem(title: "\(fps) fps", action: #selector(handleSelectRecordingFPS(_:)))
            item.tag = fps
            item.state = (selected == fps) ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    private func buildLanguageSubmenu(selected: AppLanguagePreference) -> NSMenu {
        let submenu = NSMenu()

        let systemResolved = AppLanguage.resolve().nativeDisplayName
        let systemItem = makeItem(
            title: L10n.format(.menuLanguageFollowSystem, systemResolved),
            action: #selector(handleSelectLanguage(_:))
        )
        systemItem.representedObject = AppLanguagePreference.system.rawValue
        systemItem.state = (selected == .system) ? .on : .off
        submenu.addItem(systemItem)

        submenu.addItem(.separator())

        for lang in AppLanguage.allCases {
            let pref = AppLanguagePreference.fixed(lang)
            let item = makeItem(
                title: lang.nativeDisplayName,
                action: #selector(handleSelectLanguage(_:))
            )
            item.representedObject = pref.rawValue
            item.state = (selected == pref) ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    private func makeItem(
        title: String,
        action: Selector,
        keyEquivalent: String = ""
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    @objc private func handleCapture() { actions.onCapture() }
    @objc private func handleRecordFullScreen() { actions.onRecordFullScreen() }
    @objc private func handlePinClipboard() { actions.onPinClipboard() }
    @objc private func handleToggleRecordingPause() { actions.onToggleRecordingPause() }
    @objc private func handleStopRecording() { actions.onStopRecording() }
    @objc private func handleDisableRecordingMic() { actions.onToggleRecordingMic() }
    @objc private func handleSelectRecordingMicSystemDefault() { actions.onSelectRecordingMicDevice(nil) }
    @objc private func handleSelectRecordingMicDevice(_ sender: NSMenuItem) {
        guard let deviceID = sender.representedObject as? String else { return }
        actions.onSelectRecordingMicDevice(deviceID)
    }
    @objc private func handleToggleRecordingSystemAudio() { actions.onToggleRecordingSystemAudio() }
    @objc private func handleToggleRecordingAutoFollow() { actions.onToggleRecordingAutoFollow() }
    @objc private func handleToggleRecordingCountdown() { actions.onToggleRecordingCountdown() }
    @objc private func handleToggleRecordingAutoCopyFile() { actions.onToggleRecordingAutoCopyFile() }
    @objc private func handleSelectRecordingQuality(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = RecordingQualityPreset(rawValue: raw) else {
            return
        }
        actions.onSelectRecordingQuality(preset)
    }
    @objc private func handleSelectRecordingFPS(_ sender: NSMenuItem) {
        actions.onSelectRecordingFPS(sender.tag)
    }
    @objc private func handleChooseRecordingDirectory() { actions.onChooseRecordingDirectory() }
    @objc private func handleRevealRecordingDirectory() { actions.onRevealRecordingDirectory() }
    @objc private func handleRevealLastRecording() { actions.onRevealLastRecording() }
    @objc private func handleToggleDockPreview() { actions.onToggleDockPreview() }
    @objc private func handleToggleAutoSave() { actions.onToggleAutoSave() }
    @objc private func handleChooseSaveDirectory() { actions.onChooseSaveDirectory() }
    @objc private func handleRevealSaveDirectory() { actions.onRevealSaveDirectory() }
    @objc private func handleSelectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let pref = AppLanguagePreference(rawValue: raw) else {
            return
        }
        actions.onSelectLanguage(pref)
    }
    @objc private func handleOpenOCRSettings() { actions.onOpenOCRSettings() }
    @objc private func handleOpenConfigFile() { actions.onOpenConfigFile() }
    @objc private func handleTogglePinsVisibility() { actions.onTogglePinsVisibility() }
    @objc private func handleCloseAllPins() { actions.onCloseAllPins() }
    @objc private func handleToggleLaunchAtLogin() { actions.onToggleLaunchAtLogin() }
    @objc private func handleOpenPermissionSettings() { actions.onOpenPermissionSettings() }
    @objc private func handleQuit() { actions.onQuit() }
}
