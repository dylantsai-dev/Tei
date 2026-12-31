import AppKit

@MainActor
public final class AppCoordinator {
    private let configStore: ConfigStore
    private let captureService: ScreenCaptureService
    private let permissionChecker: ScreenPermissionChecker
    private let overlayController: SelectionOverlayController
    private let scrollCaptureCoordinator: ScrollCaptureCoordinator
    private let recordingCoordinator: ScreenRecordingCoordinator
    private let accessibilityChecker: AccessibilityPermissionChecker
    private var dockPreviewCoordinator: DockPreviewCoordinator?
    private let audioInputDeviceService: AudioInputDeviceService
    private let pinManager: PinWindowManager
    private let clipboardHistoryStore: ClipboardHistoryStore
    private let hotKeyService: HotKeyService
    private let pasteboardService: PasteboardService
    private let imageFileSaver: ImageFileSaver
    private let directoryPicker: DirectoryPickerService
    private let ocrService: OCRService
    private let launchAtLoginService: LaunchAtLoginService
    private let alertPresenter: AlertPresenter
    private let toastPresenter: GlassToastPresenter
    private var statusBarController: StatusBarController?
    private var activeOCRPanel: OCRResultPanel?
    private var activeOCRSettingsPanel: OCRSettingsPanel?
    private var lastRecordedFileURL: URL?

    private var isCapturing = false

    public init(
        configStore: ConfigStore = ConfigStore(),
        captureService: ScreenCaptureService = ScreenCaptureKitService(),
        permissionChecker: ScreenPermissionChecker = ScreenPermissionChecker(),
        overlayController: SelectionOverlayController = SelectionOverlayController(),
        scrollCaptureCoordinator: ScrollCaptureCoordinator = ScrollCaptureCoordinator(),
        recordingCoordinator: ScreenRecordingCoordinator? = nil,
        audioInputDeviceService: AudioInputDeviceService = AudioInputDeviceService(),
        pinManager: PinWindowManager = PinWindowManager(),
        clipboardHistoryStore: ClipboardHistoryStore = ClipboardHistoryStore(),
        hotKeyService: HotKeyService = HotKeyService(),
        pasteboardService: PasteboardService = PasteboardService(),
        imageFileSaver: ImageFileSaver = ImageFileSaver(),
        directoryPicker: DirectoryPickerService = DirectoryPickerService(),
        ocrService: OCRService = BaiduOCRService(),
        launchAtLoginService: LaunchAtLoginService = LaunchAtLoginService(),
        alertPresenter: AlertPresenter = AlertPresenter(),
        toastPresenter: GlassToastPresenter = GlassToastPresenter()
    ) {
        self.configStore = configStore
        self.captureService = captureService
        self.permissionChecker = permissionChecker
        self.overlayController = overlayController
        self.scrollCaptureCoordinator = scrollCaptureCoordinator
        self.recordingCoordinator = recordingCoordinator ?? ScreenRecordingCoordinator(
            audioDeviceService: audioInputDeviceService,
            alertPresenter: alertPresenter,
            toastPresenter: toastPresenter,
            permissionChecker: permissionChecker
        )
        self.accessibilityChecker = AccessibilityPermissionChecker()
        self.audioInputDeviceService = audioInputDeviceService
        self.pinManager = pinManager
        self.clipboardHistoryStore = clipboardHistoryStore
        self.hotKeyService = hotKeyService
        self.pasteboardService = pasteboardService
        self.imageFileSaver = imageFileSaver
        self.directoryPicker = directoryPicker
        self.ocrService = ocrService
        self.launchAtLoginService = launchAtLoginService
        self.alertPresenter = alertPresenter
        self.toastPresenter = toastPresenter
    }

    public func start() {
        configStore.ensureFileExistsAndSyncSchema()
        applyLanguage(configStore.settings.general.language)
        pinManager.onOCRRequest = { [weak self] image, anchor in
            self?.runOCR(on: image, anchorPoint: anchor)
        }
        pinManager.onDidCopyImage = { [weak self] image in
            self?.clipboardHistoryStore.recordSelfCopiedImage(image)
            self?.toastPresenter.show(
                symbolName: "checkmark.circle.fill",
                message: L10n.string(.toastCopied),
                duration: 1.2
            )
        }
        pinManager.onDidCopyText = { [weak self] text in
            self?.clipboardHistoryStore.recordSelfCopiedText(text)
            self?.toastPresenter.show(
                symbolName: "checkmark.circle.fill",
                message: L10n.string(.toastCopied),
                duration: 1.2
            )
        }
        recordingCoordinator.onStateChanged = { [weak self] in
            guard let self else { return }
            self.statusBarController?.updateRecordingIndicator(
                isRecording: self.recordingCoordinator.isRecording,
                isPaused: self.recordingCoordinator.isPaused,
                elapsedText: self.recordingCoordinator.formattedElapsedTime
            )
        }

        let controller = StatusBarController(
            stateProvider: { [weak self] in
                guard let self else { return .empty }
                self.reloadConfigIfNeeded()
                let settings = self.configStore.settings
                let hasLastFile = self.lastRecordedFileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                return StatusMenuState(
                    pinCount: self.pinManager.count,
                    pinsHidden: self.pinManager.arePinsHidden,
                    autoSaveEnabled: settings.capture.autoSave.enabled,
                    saveDirectoryDisplay: settings.capture.autoSave.directory,
                    isRecording: self.recordingCoordinator.isRecording,
                    isRecordingPaused: self.recordingCoordinator.isPaused,
                    recordingElapsedText: self.recordingCoordinator.formattedElapsedTime,
                    recordingDirectoryDisplay: settings.recording.directory,
                    recordingMicEnabled: settings.recording.microphoneEnabled,
                    recordingMicDeviceID: settings.recording.microphoneDeviceID,
                    recordingSystemAudioEnabled: settings.recording.captureSystemAudio,
                    recordingAutoFollowEnabled: settings.recording.autoFollowEnabled,
                    recordingCountdownEnabled: settings.recording.countdownSeconds > 0,
                    recordingAutoCopyFile: settings.recording.autoCopyFileToClipboard,
                    recordingQuality: settings.recording.quality,
                    recordingFPS: settings.recording.fps,
                    hasLastRecording: hasLastFile,
                    dockPreviewEnabled: settings.dockPreview.enabled,
                    availableMicrophones: self.audioInputDeviceService.availableMicrophones(),
                    languagePreference: settings.general.language,
                    launchAtLoginEnabled: self.launchAtLoginService.isEnabled
                )
            },
            actions: StatusMenuActions(
                onCapture: { [weak self] in self?.beginCapture() },
                onRecordFullScreen: { [weak self] in self?.beginFullScreenRecording() },
                onPinClipboard: { [weak self] in self?.pinNextFromClipboard() },
                onToggleRecordingPause: { [weak self] in self?.recordingCoordinator.togglePause() },
                onStopRecording: { [weak self] in self?.recordingCoordinator.stopAndSave() },
                onToggleRecordingMic: { [weak self] in self?.disableRecordingMicrophone() },
                onSelectRecordingMicDevice: { [weak self] id in self?.selectRecordingMicrophone(deviceID: id) },
                onToggleRecordingSystemAudio: { [weak self] in self?.toggleRecordingSystemAudio() },
                onToggleRecordingAutoFollow: { [weak self] in self?.toggleRecordingAutoFollow() },
                onToggleRecordingCountdown: { [weak self] in self?.toggleRecordingCountdown() },
                onToggleRecordingAutoCopyFile: { [weak self] in self?.toggleRecordingAutoCopyFile() },
                onSelectRecordingQuality: { [weak self] q in self?.selectRecordingQuality(q) },
                onSelectRecordingFPS: { [weak self] fps in self?.selectRecordingFPS(fps) },
                onChooseRecordingDirectory: { [weak self] in self?.chooseRecordingDirectory() },
                onRevealRecordingDirectory: { [weak self] in self?.revealRecordingDirectory() },
                onRevealLastRecording: { [weak self] in self?.revealLastRecording() },
                onToggleDockPreview: { [weak self] in self?.toggleDockPreview() },
                onToggleAutoSave: { [weak self] in self?.toggleAutoSave() },
                onChooseSaveDirectory: { [weak self] in self?.chooseSaveDirectory() },
                onRevealSaveDirectory: { [weak self] in self?.revealSaveDirectory() },
                onSelectLanguage: { [weak self] pref in self?.selectLanguage(pref) },
                onOpenOCRSettings: { [weak self] in self?.presentOCRSettings(pendingCapture: nil) },
                onOpenConfigFile: { [weak self] in self?.openConfigFile() },
                onTogglePinsVisibility: { [weak self] in self?.pinManager.toggleVisibility() },
                onCloseAllPins: { [weak self] in self?.pinManager.closeAll() },
                onToggleLaunchAtLogin: { [weak self] in self?.toggleLaunchAtLogin() },
                onOpenPermissionSettings: { [weak self] in self?.permissionChecker.openSystemSettings() },
                onQuit: { NSApp.terminate(nil) }
            )
        )
        controller.install()
        self.statusBarController = controller

        let dockPreview = DockPreviewCoordinator(
            permissionChecker: accessibilityChecker,
            isSuppressedProvider: { [weak self] in
                guard let self else { return true }
                return self.isCapturing || self.scrollCaptureCoordinator.isActive || self.recordingCoordinator.isActive
            }
        )
        dockPreview.apply(settings: configStore.settings.dockPreview)
        self.dockPreviewCoordinator = dockPreview

        clipboardHistoryStore.start()
        registerHotKeys()
    }

    public func stop() {
        hotKeyService.unregisterAll()
        clipboardHistoryStore.stop()
        dockPreviewCoordinator?.stop()
        dockPreviewCoordinator = nil
        scrollCaptureCoordinator.cancel()
        recordingCoordinator.cancel()
        overlayController.dismiss()
        activeOCRPanel?.orderOut(nil)
        activeOCRPanel?.close()
        activeOCRPanel = nil
        activeOCRSettingsPanel?.orderOut(nil)
        activeOCRSettingsPanel?.close()
        activeOCRSettingsPanel = nil
        toastPresenter.dismissImmediately()
        pinManager.closeAll()
        statusBarController?.uninstall()
        statusBarController = nil
    }

    public func beginCapture() {
        guard !isCapturing, !scrollCaptureCoordinator.isActive, !recordingCoordinator.isActive else { return }
        dockPreviewCoordinator?.hideImmediately()
        reloadConfigIfNeeded()

        guard let displayTarget = (NSScreen.screenUnderMouse() ?? NSScreen.main)?.displayTarget else {
            alertPresenter.showError(
                title: L10n.string(.errorCaptureFailedTitle),
                message: CaptureError.noActiveDisplay.localizedDescription
            )
            return
        }

        isCapturing = true

        Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.captureService.captureDisplay(displayTarget)
                let detectedWindows = WindowListProvider.visibleWindows(on: snapshot)
                let savedAnnotation = self.configStore.settings.annotation
                self.overlayController.present(
                    snapshot: snapshot,
                    detectedWindows: detectedWindows,
                    initialAnnotationSettings: savedAnnotation,
                    onAnnotationSettingsChanged: { [weak self] updated in
                        guard let self else { return }
                        try? self.configStore.update { settings in
                            settings.annotation = updated
                        }
                    },
                    completion: { [weak self] outcome in
                        guard let self else { return }
                        self.isCapturing = false
                        self.handleOverlayOutcome(outcome, snapshot: snapshot)
                    }
                )
            } catch CaptureError.permissionDenied {
                self.isCapturing = false
                self.permissionChecker.requestPermission()
                self.alertPresenter.showScreenPermissionRequired(
                    onOpenSettings: { [weak self] in self?.permissionChecker.openSystemSettings() }
                )
            } catch {
                self.isCapturing = false
                self.alertPresenter.showError(
                    title: L10n.string(.errorCaptureFailedTitle),
                    message: error.localizedDescription
                )
            }
        }
    }

    private func handleOverlayOutcome(_ outcome: SelectionOutcome, snapshot: CapturedDisplay) {
        switch outcome {
        case .cancelled:
            return
        case .completed(let selection, let action):
            if action == .scrollCapture {
                beginScrollCapture(selection: selection, snapshot: snapshot)
                return
            }
            if action == .recordScreen {
                beginRegionRecording(selection: selection, snapshot: snapshot)
                return
            }

            guard let cropped = CoordinateConverter.crop(
                image: snapshot.image,
                selectionInView: selection.rectInView,
                viewSize: selection.viewSize,
                cornerRadiusInView: 0
            ) else {
                return
            }

            let annotated: CGImage
            if selection.annotations.isEmpty {
                annotated = cropped
            } else {
                annotated = AnnotationCompositor.render(
                    annotations: selection.annotations,
                    onto: cropped,
                    selectionInView: selection.rectInView,
                    viewSize: selection.viewSize,
                    fullSnapshotImage: snapshot.image
                ) ?? cropped
            }

            let finalImage: CGImage
            if selection.cornerRadiusInView > 0.5, selection.viewSize.width > 0 {
                let scale = CGFloat(snapshot.image.width) / selection.viewSize.width
                finalImage = CoordinateConverter.applyRoundedCornerMask(
                    to: annotated,
                    pixelCornerRadius: selection.cornerRadiusInView * scale
                ) ?? annotated
            } else {
                finalImage = annotated
            }

            deliverCapturedImage(
                finalImage,
                action: action,
                pinScreenRect: selection.rectInScreen,
                cornerRadiusInView: selection.cornerRadiusInView
            )
        }
    }

    private func beginScrollCapture(selection: CaptureSelection, snapshot: CapturedDisplay) {
        // 长截屏首帧先按纯矩形裁剪（保留完整四边像素便于接缝匹配，圆角在最终合成阶段应用）
        guard let initialFrame = CoordinateConverter.crop(
            image: snapshot.image,
            selectionInView: selection.rectInView,
            viewSize: selection.viewSize,
            cornerRadiusInView: 0
        ) else {
            return
        }

        let target = DisplayTarget(
            displayID: snapshot.displayID,
            frame: snapshot.frame,
            scaleFactor: snapshot.scaleFactor
        )
        let request = ScrollCaptureRequest(
            displayTarget: target,
            selection: selection,
            initialFrame: initialFrame,
            settings: configStore.settings.capture.scrollCapture
        )

        scrollCaptureCoordinator.start(request: request) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .cancelled:
                return
            case .completed(let stitchedImage, let finalAction):
                let pinRect = Self.fittedPinRect(
                    for: stitchedImage,
                    scaleFactor: snapshot.scaleFactor,
                    anchorRect: selection.rectInScreen,
                    screenFrame: snapshot.frame
                )
                let minSide = min(selection.rectInView.width, selection.rectInView.height)
                let effectiveCorner = selection.cornerRadiusInView >= minSide * 0.45
                    ? 0
                    : selection.cornerRadiusInView
                self.deliverCapturedImage(
                    stitchedImage,
                    action: finalAction,
                    pinScreenRect: pinRect,
                    cornerRadiusInView: effectiveCorner
                )
            }
        }
    }

    private func deliverCapturedImage(
        _ image: CGImage,
        action: CaptureAction,
        pinScreenRect: CGRect,
        cornerRadiusInView: CGFloat
    ) {
        let settings = configStore.settings
        let autoSave = settings.capture.autoSave

        switch action {
        case .copyImage:
            pasteboardService.writeImage(image)
            clipboardHistoryStore.recordSelfCopiedImage(image)
            if autoSave.shouldSave(for: .copy) {
                saveScreenshotInBackground(
                    image,
                    settings: autoSave,
                    successMessage: L10n.string(.toastCopiedAndSaved)
                )
            } else {
                toastPresenter.show(
                    symbolName: "checkmark.circle.fill",
                    message: L10n.string(.toastCopied)
                )
            }
        case .pinToScreen:
            pinManager.pin(
                image: image,
                at: pinScreenRect,
                cornerRadius: cornerRadiusInView,
                showsBorder: settings.pin.showBorderByDefault
            )
            if autoSave.shouldSave(for: .pin) {
                saveScreenshotInBackground(
                    image,
                    settings: autoSave,
                    successMessage: L10n.string(.toastPinnedAndSaved)
                )
            }
        case .recognizeText:
            runOCR(
                on: image,
                anchorPoint: CGPoint(x: pinScreenRect.midX, y: pinScreenRect.midY)
            )
        case .scrollCapture, .recordScreen:
            break
        }
    }

    public func beginFullScreenRecording() {
        guard !isCapturing, !scrollCaptureCoordinator.isActive, !recordingCoordinator.isActive else { return }
        dockPreviewCoordinator?.hideImmediately()
        reloadConfigIfNeeded()

        guard let displayTarget = (NSScreen.screenUnderMouse() ?? NSScreen.main)?.displayTarget else {
            alertPresenter.showError(
                title: L10n.string(.errorRecordFailedTitle),
                message: CaptureError.noActiveDisplay.localizedDescription
            )
            return
        }

        startRecordingFlow(displayTarget: displayTarget, mode: .fullScreen)
    }

    private func beginRegionRecording(selection: CaptureSelection, snapshot: CapturedDisplay) {
        let target = DisplayTarget(
            displayID: snapshot.displayID,
            frame: snapshot.frame,
            scaleFactor: snapshot.scaleFactor
        )
        startRecordingFlow(displayTarget: target, mode: .region(selection))
    }

    private func startRecordingFlow(displayTarget: DisplayTarget, mode: RecordingMode) {
        let request = RecordingRequest(
            displayTarget: displayTarget,
            mode: mode,
            settings: configStore.settings.recording
        )
        recordingCoordinator.prepare(
            request: request,
            onSettingsChanged: { [weak self] updated in
                guard let self else { return }
                try? self.configStore.update { settings in
                    settings.recording = updated
                }
            },
            completion: { [weak self] outcome in
                guard let self else { return }
                switch outcome {
                case .cancelled:
                    return
                case .completed(let result):
                    self.lastRecordedFileURL = result.fileURL
                    let autoCopy = self.configStore.settings.recording.autoCopyFileToClipboard
                    if autoCopy {
                        self.pasteboardService.writeFileURL(result.fileURL)
                    }
                    let messageKey: L10nKey = autoCopy ? .toastRecordingSavedAndCopied : .toastRecordingSaved
                    self.toastPresenter.show(
                        symbolName: "checkmark.circle.fill",
                        message: L10n.format(messageKey, result.formattedFileSize),
                        duration: 3.4,
                        onClick: {
                            NSWorkspace.shared.activateFileViewerSelecting([result.fileURL])
                        }
                    )
                }
            }
        )
    }

    private func disableRecordingMicrophone() {
        reloadConfigIfNeeded()
        try? configStore.update { settings in
            settings.recording.microphoneEnabled = false
        }
    }

    private func selectRecordingMicrophone(deviceID: String?) {
        reloadConfigIfNeeded()
        Task { [weak self] in
            guard let self else { return }
            let granted = await self.audioInputDeviceService.ensureMicrophoneAccess()
            if granted {
                try? self.configStore.update { settings in
                    settings.recording.microphoneEnabled = true
                    settings.recording.microphoneDeviceID = deviceID
                }
            } else {
                self.alertPresenter.showActionableError(
                    title: L10n.string(.micPermissionAlertTitle),
                    message: L10n.format(.micPermissionAlertMessage, AppConfiguration.appName),
                    primaryButtonTitle: L10n.string(.permissionAlertOpenSettings),
                    onPrimaryAction: { [weak self] in
                        self?.audioInputDeviceService.openMicrophoneSettings()
                    }
                )
            }
        }
    }

    private func selectRecordingQuality(_ quality: RecordingQualityPreset) {
        reloadConfigIfNeeded()
        try? configStore.update { settings in
            settings.recording.quality = quality
        }
    }

    private func selectRecordingFPS(_ fps: Int) {
        reloadConfigIfNeeded()
        try? configStore.update { settings in
            settings.recording.fps = ScreenRecordingSettings.normalizeFPS(fps)
        }
    }

    private func toggleRecordingSystemAudio() {
        reloadConfigIfNeeded()
        try? configStore.update { settings in
            settings.recording.captureSystemAudio.toggle()
        }
    }

    private func toggleRecordingAutoFollow() {
        reloadConfigIfNeeded()
        try? configStore.update { settings in
            settings.recording.autoFollowEnabled.toggle()
        }
    }

    private func toggleRecordingCountdown() {
        reloadConfigIfNeeded()
        try? configStore.update { settings in
            settings.recording.countdownSeconds = (settings.recording.countdownSeconds > 0) ? 0 : 3
        }
    }

    private func toggleRecordingAutoCopyFile() {
        reloadConfigIfNeeded()
        try? configStore.update { settings in
            settings.recording.autoCopyFileToClipboard.toggle()
        }
    }

    private func revealLastRecording() {
        guard let url = lastRecordedFileURL, FileManager.default.fileExists(atPath: url.path) else {
            revealRecordingDirectory()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func chooseRecordingDirectory() {
        reloadConfigIfNeeded()
        let currentURL = configStore.settings.recording.resolvedDirectoryURL
        guard let pickedURL = directoryPicker.pickDirectory(startingAt: currentURL) else {
            return
        }

        do {
            let displayPath = ConfigStore.abbreviatePath(pickedURL)
            try configStore.update { settings in
                settings.recording.directory = displayPath
            }
            toastPresenter.show(
                symbolName: "folder.fill",
                message: L10n.format(.toastRecordingPathUpdated, displayPath)
            )
        } catch {
            alertPresenter.showError(
                title: L10n.string(.errorConfigSaveFailedTitle),
                message: error.localizedDescription
            )
        }
    }

    private func revealRecordingDirectory() {
        reloadConfigIfNeeded()
        let dirURL = configStore.settings.recording.resolvedDirectoryURL
        if !FileManager.default.fileExists(atPath: dirURL.path) {
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(dirURL)
    }

    private func runOCR(on image: CGImage, anchorPoint: CGPoint) {
        reloadConfigIfNeeded()
        let ocrSettings = configStore.settings.ocr

        guard ocrSettings.baidu.hasCredentials else {
            presentOCRSettings(pendingCapture: (image, anchorPoint))
            return
        }

        toastPresenter.show(
            symbolName: "text.viewfinder",
            message: L10n.string(.toastOCRRecognizing)
        )

        let service = ocrService
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await service.recognize(image: image, settings: ocrSettings)
                let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    self.toastPresenter.show(
                        symbolName: "text.viewfinder",
                        message: L10n.string(.toastOCREmpty)
                    )
                    return
                }

                let shouldAutoCopy = ocrSettings.autoCopyResult || !ocrSettings.showResultPanel
                if shouldAutoCopy {
                    self.pasteboardService.writeString(result.text)
                    self.clipboardHistoryStore.recordSelfCopiedText(result.text)
                }

                if ocrSettings.showResultPanel {
                    self.presentOCRResultPanel(image: image, result: result, anchorPoint: anchorPoint)
                }

                if shouldAutoCopy {
                    self.toastPresenter.show(
                        symbolName: "checkmark.circle.fill",
                        message: L10n.string(.toastOCRCopied)
                    )
                }
            } catch OCRError.missingCredentials {
                self.presentOCRSettings(pendingCapture: (image, anchorPoint))
            } catch {
                self.alertPresenter.showError(
                    title: L10n.string(.errorOCRFailedTitle),
                    message: error.localizedDescription
                )
            }
        }
    }

    private func presentOCRResultPanel(image: CGImage, result: OCRResult, anchorPoint: CGPoint) {
        activeOCRPanel?.orderOut(nil)
        activeOCRPanel?.close()

        let panel = OCRResultPanel(
            image: image,
            result: result,
            anchorPoint: anchorPoint,
            onCopyText: { [weak self] text in
                self?.pasteboardService.writeString(text)
                self?.clipboardHistoryStore.recordSelfCopiedText(text)
                self?.toastPresenter.show(
                    symbolName: "checkmark.circle.fill",
                    message: L10n.string(.toastOCRCopied)
                )
            }
        )
        activeOCRPanel = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func presentOCRSettings(pendingCapture: (CGImage, CGPoint)?) {
        reloadConfigIfNeeded()
        activeOCRSettingsPanel?.orderOut(nil)
        activeOCRSettingsPanel?.close()

        let panel = OCRSettingsPanel(
            settings: configStore.settings.ocr,
            continuesOCR: pendingCapture != nil,
            onSave: { [weak self] updatedOCR in
                guard let self else { return }
                self.activeOCRSettingsPanel = nil
                do {
                    try self.configStore.update { settings in
                        settings.ocr = updatedOCR
                    }
                    if let (pendingImage, anchor) = pendingCapture {
                        self.runOCR(on: pendingImage, anchorPoint: anchor)
                    } else {
                        self.toastPresenter.show(
                            symbolName: "checkmark.circle.fill",
                            message: L10n.string(.toastOCRSettingsSaved)
                        )
                    }
                } catch {
                    self.alertPresenter.showError(
                        title: L10n.string(.errorConfigSaveFailedTitle),
                        message: error.localizedDescription
                    )
                }
            },
            onClose: { [weak self] in
                self?.activeOCRSettingsPanel = nil
            }
        )
        activeOCRSettingsPanel = panel
        panel.presentAndFocus()
    }

    private static func fittedPinRect(
        for image: CGImage,
        scaleFactor: CGFloat,
        anchorRect: CGRect,
        screenFrame: CGRect
    ) -> CGRect {
        let scale = max(1.0, scaleFactor)
        var w = CGFloat(image.width) / scale
        var h = CGFloat(image.height) / scale
        let maxW = screenFrame.width * 0.82
        let maxH = screenFrame.height * 0.82
        let fit = min(1.0, min(maxW / max(1, w), maxH / max(1, h)))
        w = max(80, (w * fit).rounded())
        h = max(80, (h * fit).rounded())

        let margin: CGFloat = 24
        let x = min(max(anchorRect.midX - w / 2, screenFrame.minX + margin), max(screenFrame.minX + margin, screenFrame.maxX - w - margin))
        let y = min(max(anchorRect.midY - h / 2, screenFrame.minY + margin), max(screenFrame.minY + margin, screenFrame.maxY - h - margin))
        return CGRect(x: round(x), y: round(y), width: w, height: h)
    }

    private func saveScreenshotInBackground(
        _ image: CGImage,
        settings: AutoSaveSettings,
        successMessage: String
    ) {
        let saver = imageFileSaver
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await saver.save(image: image, settings: settings)
                self.toastPresenter.show(symbolName: "checkmark.circle.fill", message: successMessage)
            } catch {
                self.alertPresenter.showError(
                    title: L10n.string(.errorAutoSaveFailedTitle),
                    message: error.localizedDescription
                )
            }
        }
    }

    private func toggleAutoSave() {
        reloadConfigIfNeeded()
        do {
            try configStore.update { settings in
                settings.capture.autoSave.enabled.toggle()
            }
            let enabled = configStore.settings.capture.autoSave.enabled
            toastPresenter.show(
                symbolName: enabled ? "square.and.arrow.down.fill" : "square.and.arrow.down",
                message: L10n.string(enabled ? .toastAutoSaveEnabled : .toastAutoSaveDisabled)
            )
        } catch {
            alertPresenter.showError(
                title: L10n.string(.errorConfigSaveFailedTitle),
                message: error.localizedDescription
            )
        }
    }

    private func chooseSaveDirectory() {
        reloadConfigIfNeeded()
        let currentURL = configStore.settings.capture.autoSave.resolvedDirectoryURL
        guard let pickedURL = directoryPicker.pickDirectory(startingAt: currentURL) else {
            return
        }

        do {
            let displayPath = ConfigStore.abbreviatePath(pickedURL)
            try configStore.update { settings in
                settings.capture.autoSave.directory = displayPath
                settings.capture.autoSave.enabled = true
            }
            toastPresenter.show(
                symbolName: "folder.fill",
                message: L10n.format(.toastSavePathUpdated, displayPath)
            )
        } catch {
            alertPresenter.showError(
                title: L10n.string(.errorConfigSaveFailedTitle),
                message: error.localizedDescription
            )
        }
    }

    private func selectLanguage(_ preference: AppLanguagePreference) {
        reloadConfigIfNeeded()
        do {
            try configStore.update { settings in
                settings.general.language = preference
            }
            let resolved = applyLanguage(preference)
            let displayName = preference == .system
                ? L10n.format(.menuLanguageFollowSystem, resolved.nativeDisplayName)
                : resolved.nativeDisplayName
            toastPresenter.show(
                symbolName: "globe",
                message: L10n.format(.toastLanguageSwitched, displayName)
            )
        } catch {
            alertPresenter.showError(
                title: L10n.string(.errorConfigSaveFailedTitle),
                message: error.localizedDescription
            )
        }
    }

    @discardableResult
    private func applyLanguage(_ preference: AppLanguagePreference) -> AppLanguage {
        let resolved = L10n.setPreference(preference)
        statusBarController?.refreshLocalizedStrings()
        pinManager.refreshLocalizedStrings()
        return resolved
    }

    private func revealSaveDirectory() {
        reloadConfigIfNeeded()
        let dirURL = configStore.settings.capture.autoSave.resolvedDirectoryURL
        if !FileManager.default.fileExists(atPath: dirURL.path) {
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(dirURL)
    }

    private func openConfigFile() {
        configStore.ensureFileExistsAndSyncSchema()
        reloadConfigIfNeeded()
        NSWorkspace.shared.open(configStore.fileURL)
    }

    private func toggleDockPreview() {
        reloadConfigIfNeeded()
        let nextEnabled = !configStore.settings.dockPreview.enabled
        try? configStore.update { settings in
            settings.dockPreview.enabled = nextEnabled
        }
        dockPreviewCoordinator?.apply(settings: configStore.settings.dockPreview)
        if nextEnabled && !accessibilityChecker.isTrusted() {
            accessibilityChecker.requestPrompt()
            alertPresenter.showActionableError(
                title: L10n.string(.dockPreviewPermissionTitle),
                message: L10n.format(.dockPreviewPermissionMessage, AppConfiguration.appName),
                primaryButtonTitle: L10n.string(.permissionAlertOpenSettings),
                onPrimaryAction: { [weak self] in
                    self?.accessibilityChecker.openSystemSettings()
                }
            )
        }
    }

    private func reloadConfigIfNeeded() {
        switch configStore.reloadIfModified() {
        case .reloaded:
            applyLanguage(configStore.settings.general.language)
            dockPreviewCoordinator?.apply(settings: configStore.settings.dockPreview)
        case .failedBackedUp:
            toastPresenter.show(
                symbolName: "exclamationmark.triangle.fill",
                message: L10n.string(.toastConfigCorruptedBackedUp)
            )
        case .unchanged:
            break
        }
    }

    private func toggleLaunchAtLogin() {
        do {
            try launchAtLoginService.setEnabled(!launchAtLoginService.isEnabled)
        } catch {
            alertPresenter.showError(
                title: L10n.string(.errorLaunchAtLoginTitle),
                message: error.localizedDescription
            )
        }
    }

    /// `F3` 连续贴出剪贴板历史内容（图片/文字）；连续按依次向旧条目滚动，剪贴板有新内容时自动恢复从最新条目开始。
    public func pinNextFromClipboard() {
        guard !isCapturing else { return }
        dockPreviewCoordinator?.hideImmediately()
        reloadConfigIfNeeded()

        guard let selection = clipboardHistoryStore.nextEntryToPin(syncSystemPasteboard: true) else {
            toastPresenter.show(
                symbolName: "doc.on.clipboard",
                message: L10n.string(.toastClipboardEmpty),
                duration: 1.5
            )
            return
        }

        let screen = NSScreen.screenUnderMouse() ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let scaleFactor = max(1.0, screen?.backingScaleFactor ?? 2.0)
        let mouseAnchor = NSEvent.mouseLocation
        let anchorPoint = visibleFrame.contains(mouseAnchor)
            ? mouseAnchor
            : CGPoint(x: visibleFrame.midX, y: visibleFrame.midY)
        let showsBorder = configStore.settings.pin.showBorderByDefault

        switch selection.entry.content {
        case .image(let cgImage, _):
            let logicalSize = CGSize(
                width: CGFloat(cgImage.width) / scaleFactor,
                height: CGFloat(cgImage.height) / scaleFactor
            )
            let pinRect = ClipboardPinLayoutCalculator.computePinFrame(
                contentLogicalSize: logicalSize,
                anchorPoint: anchorPoint,
                visibleFrame: visibleFrame,
                cascadeStep: selection.cascadeStep
            )
            pinManager.pin(
                image: cgImage,
                at: pinRect,
                cornerRadius: 0,
                showsBorder: showsBorder
            )
        case .text(let text):
            guard let card = ClipboardTextPinRenderer.render(text: text, scaleFactor: scaleFactor) else {
                toastPresenter.show(
                    symbolName: "doc.on.clipboard",
                    message: L10n.string(.toastClipboardEmpty),
                    duration: 1.5
                )
                return
            }
            let pinRect = ClipboardPinLayoutCalculator.computePinFrame(
                contentLogicalSize: card.logicalSize,
                anchorPoint: anchorPoint,
                visibleFrame: visibleFrame,
                cascadeStep: selection.cascadeStep
            )
            pinManager.pin(
                image: card.image,
                at: pinRect,
                cornerRadius: 0,
                showsBorder: false,
                copiedText: text
            )
        case .html(let markup, let fallbackText):
            let cascadeStep = selection.cascadeStep
            let progressIndex = selection.index + 1
            let progressTotal = selection.total
            Task { @MainActor [weak self] in
                guard let self else { return }
                let renderer = ClipboardHTMLPinRenderer()
                if let rendered = await renderer.render(html: markup, scaleFactor: scaleFactor) {
                    let pinRect = ClipboardPinLayoutCalculator.computePinFrame(
                        contentLogicalSize: rendered.logicalSize,
                        anchorPoint: anchorPoint,
                        visibleFrame: visibleFrame,
                        cascadeStep: cascadeStep
                    )
                    self.pinManager.pin(
                        image: rendered.image,
                        at: pinRect,
                        cornerRadius: 0,
                        showsBorder: false,
                        copiedText: fallbackText
                    )
                } else if let fallbackCard = ClipboardTextPinRenderer.render(
                    text: fallbackText,
                    scaleFactor: scaleFactor
                ) {
                    let pinRect = ClipboardPinLayoutCalculator.computePinFrame(
                        contentLogicalSize: fallbackCard.logicalSize,
                        anchorPoint: anchorPoint,
                        visibleFrame: visibleFrame,
                        cascadeStep: cascadeStep
                    )
                    self.pinManager.pin(
                        image: fallbackCard.image,
                        at: pinRect,
                        cornerRadius: 0,
                        showsBorder: false,
                        copiedText: fallbackText
                    )
                } else {
                    self.toastPresenter.show(
                        symbolName: "doc.on.clipboard",
                        message: L10n.string(.toastClipboardEmpty),
                        duration: 1.5
                    )
                    return
                }

                if progressTotal > 1 {
                    self.toastPresenter.show(
                        symbolName: "pin.fill",
                        message: L10n.format(.toastPinnedClipboardProgress, progressIndex, progressTotal),
                        duration: 1.2
                    )
                }
            }
            return
        }

        if selection.total > 1 {
            toastPresenter.show(
                symbolName: "pin.fill",
                message: L10n.format(.toastPinnedClipboardProgress, selection.index + 1, selection.total),
                duration: 1.2
            )
        }
    }

    private func registerHotKeys() {
        hotKeyService.register(AppConfiguration.captureHotKey) { [weak self] in
            self?.beginCapture()
        }
        hotKeyService.register(AppConfiguration.recordHotKey) { [weak self] in
            self?.beginFullScreenRecording()
        }
        hotKeyService.register(AppConfiguration.pinClipboardHotKey) { [weak self] in
            self?.pinNextFromClipboard()
        }
    }
}
