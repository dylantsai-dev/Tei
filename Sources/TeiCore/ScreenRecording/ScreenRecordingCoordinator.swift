import AppKit
import Foundation

/// 屏幕录制流程总控协调器：
/// 串联准备态选区自由拖动/缩放、系统声/麦克风与设备选择、录制中暂停/继续/静音、硬件编码录屏流与收尾保存。
@MainActor
public final class ScreenRecordingCoordinator {
    public enum Phase: Equatable {
        case idle
        case ready
        case countdown
        case recording
        case paused
        case finishing
    }

    public var onStateChanged: (() -> Void)?

    private let audioDeviceService: AudioInputDeviceService
    private let streamService: ScreenRecordStreamService
    private let inputMonitor: RecordingInputMonitor
    private let telemetryRecorder: RecordingTelemetryRecorder
    private let postProcessor: RecordingPostProcessor
    private let alertPresenter: AlertPresenter
    private let toastPresenter: GlassToastPresenter
    private let permissionChecker: ScreenPermissionChecker

    private var phase: Phase = .idle
    private var currentRequest: RecordingRequest?
    private var activeTargetKind: RecordingTargetKind = .fullScreen
    private var savedRegionSelection: CaptureSelection?
    private var selectedWindowTarget: RecordingWindowTarget?
    private var isPickingWindow = false
    private var currentSettings: ScreenRecordingSettings = .default
    private var activeWriter: VideoAssetWriter?
    private var activeCameraEngine: RecordingCameraEngine?
    private var activeCaptureRectInScreen: CGRect = .zero
    private var activeUsePostDirector = false
    private var activeRawTempURL: URL?
    private var activeFinalOutputURL: URL?
    private var activeFinalOutputSpec: RecordingOutputSpec?
    private var activeSourcePointSize: CGSize = .zero

    private var regionFramePanel: RecordRegionFramePanel?
    private var windowPickerPanel: RecordWindowPickerPanel?
    private var countdownPanel: RecordCountdownPanel?
    private var controlBarPanel: RecordControlBarPanel?

    private var elapsedTimer: Timer?
    private var accumulatedRecordedSeconds: TimeInterval = 0
    private var currentSegmentStartDate: Date?
    private var onSettingsChanged: ((ScreenRecordingSettings) -> Void)?
    private var completionHandler: ((RecordingOutcome) -> Void)?

    public var isActive: Bool { phase != .idle }
    public var isRecording: Bool { phase == .recording || phase == .paused }
    public var isPaused: Bool { phase == .paused }
    public var currentPhase: Phase { phase }

    /// 实际生效的录制范围：支持全屏 / 单窗口 / 自定义区域三种目标，
    /// 其中从 F1 拉框进入且开启「智能跟拍」时自动解除选框限制、切为全屏自由跟拍；
    /// 仅当关闭「智能跟拍」或主动切至「区域」时启用红框局部区域录制。
    public var effectiveMode: RecordingMode {
        switch activeTargetKind {
        case .fullScreen:
            return .fullScreen
        case .window:
            if let selectedWindowTarget {
                return .window(selectedWindowTarget)
            }
            return .fullScreen
        case .region:
            if let savedRegionSelection {
                return .region(savedRegionSelection)
            }
            return .fullScreen
        }
    }

    /// 当前屏幕上是否正在显示局部录制红框（便于交互校验与自动化测试）。
    public var isShowingRegionFrame: Bool { regionFramePanel != nil }
    /// 当前是否正在显示悬停选窗面板。
    public var isShowingWindowPicker: Bool { windowPickerPanel != nil }

    public var formattedElapsedTime: String {
        guard isRecording else { return "00:00" }
        var totalSeconds = accumulatedRecordedSeconds
        if phase == .recording, let segmentStart = currentSegmentStartDate {
            totalSeconds += max(0, Date().timeIntervalSince(segmentStart))
        }
        let total = max(0, Int(totalSeconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public init(
        audioDeviceService: AudioInputDeviceService = AudioInputDeviceService(),
        streamService: ScreenRecordStreamService = ScreenRecordStreamService(),
        inputMonitor: RecordingInputMonitor = RecordingInputMonitor(),
        telemetryRecorder: RecordingTelemetryRecorder = RecordingTelemetryRecorder(),
        postProcessor: RecordingPostProcessor = RecordingPostProcessor(),
        alertPresenter: AlertPresenter = AlertPresenter(),
        toastPresenter: GlassToastPresenter = GlassToastPresenter(),
        permissionChecker: ScreenPermissionChecker = ScreenPermissionChecker()
    ) {
        self.audioDeviceService = audioDeviceService
        self.streamService = streamService
        self.inputMonitor = inputMonitor
        self.telemetryRecorder = telemetryRecorder
        self.postProcessor = postProcessor
        self.alertPresenter = alertPresenter
        self.toastPresenter = toastPresenter
        self.permissionChecker = permissionChecker
    }

    /// 进入录屏准备态（区域可自由拖动/缩放，底部液态玻璃条一键切换系统声/麦克风/设备后开录）。
    public func prepare(
        request: RecordingRequest,
        onSettingsChanged: @escaping (ScreenRecordingSettings) -> Void,
        completion: @escaping (RecordingOutcome) -> Void
    ) {
        guard phase == .idle else { return }

        self.phase = .ready
        self.currentRequest = request
        self.currentSettings = request.settings
        self.selectedWindowTarget = nil
        self.isPickingWindow = false
        switch request.mode {
        case .region(let selection):
            self.savedRegionSelection = selection
            self.activeTargetKind = request.settings.autoFollowEnabled ? .fullScreen : .region
        case .window(let windowTarget):
            self.savedRegionSelection = nil
            self.selectedWindowTarget = windowTarget
            self.activeTargetKind = .window
        case .fullScreen:
            self.savedRegionSelection = nil
            self.activeTargetKind = .fullScreen
        }
        self.accumulatedRecordedSeconds = 0
        self.currentSegmentStartDate = nil
        self.onSettingsChanged = onSettingsChanged
        self.completionHandler = completion

        let bar = RecordControlBarPanel(
            anchorRectInScreen: nil,
            screenFrame: request.displayTarget.frame,
            initialState: makeDisplayState(),
            callbacks: RecordControlBarPanel.Callbacks(
                onSelectTargetKind: { [weak self] kind in self?.selectTargetKindForReady(kind) },
                onToggleCountdown: { [weak self] in self?.toggleCountdownForReady() },
                onToggleSystemAudio: { [weak self] in self?.toggleSystemAudio() },
                onToggleMicrophone: { [weak self] in self?.toggleMicrophone() },
                onSelectMicrophoneDevice: { [weak self] id in self?.selectMicrophoneDevice(id) },
                onAvailableDevices: { [weak self] in self?.audioDeviceService.availableMicrophones() ?? [] },
                onToggleAutoFollow: { [weak self] in self?.toggleAutoFollow() },
                onStart: { [weak self] in self?.startRecording() },
                onTogglePause: { [weak self] in self?.togglePause() },
                onRestart: { [weak self] in self?.restartRecording() },
                onStop: { [weak self] in self?.stopAndSave() },
                onToggleMute: { [weak self] in self?.toggleMuteWhileRecording() },
                onToggleFocusZoom: { [weak self] in self?.toggleFocusZoomFromBar() },
                onStepFocusZoom: { [weak self] delta in self?.adjustFocusZoom(by: delta, cursor: nil) },
                onCancel: { [weak self] in self?.cancel() }
            )
        )
        self.controlBarPanel = bar
        syncReadyTargetOverlays()
        bar.orderFrontRegardless()
        bar.makeKey()
        onStateChanged?()
    }

    /// 录制中暂停或继续（无缝时间戳平移，计时器精准冻结与续接）。
    public func togglePause() {
        guard let writer = activeWriter else { return }
        if phase == .recording {
            if let start = currentSegmentStartDate {
                accumulatedRecordedSeconds += max(0, Date().timeIntervalSince(start))
                currentSegmentStartDate = nil
            }
            phase = .paused
            inputMonitor.stop()
            telemetryRecorder.setPaused(true)
            streamService.setPaused(true)
            writer.setPaused(true)
            stopTimer()
            regionFramePanel?.setPaused(true)
            refreshUI()
            onStateChanged?()
        } else if phase == .paused {
            phase = .recording
            currentSegmentStartDate = Date()
            activeCameraEngine?.resetClock(to: CACurrentMediaTime())
            telemetryRecorder.setPaused(false)
            streamService.setPaused(false)
            writer.setPaused(false)
            startInputMonitorIfRecording()
            regionFramePanel?.setPaused(false)
            startTimer()
            refreshUI()
            onStateChanged?()
        }
    }

    /// 从底部条或菜单栏停止录制并封尾保存 `.mp4`（开启「智能跟拍」时自动静默执行 ~10× 硬件精修后交付）。
    public func stopAndSave() {
        guard phase == .recording || phase == .paused else { return }
        if phase == .recording, let start = currentSegmentStartDate {
            accumulatedRecordedSeconds += max(0, Date().timeIntervalSince(start))
            currentSegmentStartDate = nil
        }
        let exactMediaDurationAtStop = activeWriter?.finalMediaDurationSeconds()
        let recordedWallDuration = accumulatedRecordedSeconds
        phase = .finishing
        inputMonitor.stop()
        stopTimer()
        dismissOverlayPanels()
        onStateChanged?()

        let writer = activeWriter
        activeWriter = nil
        let usePost = activeUsePostDirector
        let rawTempURL = activeRawTempURL
        let finalOutputURL = activeFinalOutputURL
        let finalSpec = activeFinalOutputSpec
        let sourcePointSize = activeSourcePointSize
        let settingsSnapshot = currentSettings
        let telemetry = usePost ? telemetryRecorder.finish() : RecordingTelemetryLog()

        Task { [weak self] in
            guard let self else { return }
            await self.streamService.stopStreamOnly()

            guard let writer else {
                if let rawTempURL { try? FileManager.default.removeItem(at: rawTempURL) }
                self.finishSession(with: .cancelled)
                return
            }

            do {
                let rawResult = try await writer.finish()

                guard usePost,
                      let rawTempURL,
                      let finalOutputURL,
                      let finalSpec
                else {
                    self.finishSession(with: .completed(rawResult))
                    return
                }

                // 进入静默「事后诸葛亮」硬件精修阶段：展示非阻塞液态玻璃进度胶囊，~1–2 秒完成出片
                self.toastPresenter.showProgress(
                    symbolName: "sparkles",
                    message: L10n.format(.toastRecordingProcessing, "5%"),
                    progress: 0.05
                )

                let post = self.postProcessor
                let expectedDuration = exactMediaDurationAtStop ?? max(rawResult.durationSeconds, recordedWallDuration)
                do {
                    let finalResult = try await post.render(
                        rawVideoURL: rawTempURL,
                        outputURL: finalOutputURL,
                        spec: finalSpec,
                        sourcePointSize: sourcePointSize,
                        telemetry: telemetry,
                        zoomScale: CGFloat(settingsSnapshot.zoomScale),
                        showsCursor: settingsSnapshot.showsCursor,
                        showClickRipples: settingsSnapshot.showClickRipples,
                        expectedDurationSeconds: expectedDuration,
                        onProgress: { [weak self] progress in
                            let pct = min(99, max(1, Int((progress * 100.0).rounded())))
                            Task { @MainActor [weak self] in
                                self?.toastPresenter.showProgress(
                                    symbolName: "sparkles",
                                    message: L10n.format(.toastRecordingProcessing, "\(pct)%"),
                                    progress: progress
                                )
                            }
                        }
                    )
                    try? FileManager.default.removeItem(at: rawTempURL)
                    self.toastPresenter.dismissImmediately()
                    self.finishSession(with: .completed(finalResult))
                } catch {
                    // 兜底保护：精修异常时将完整临时原片移入目标路径，绝不丢失用户刚录制的视频
                    self.toastPresenter.dismissImmediately()
                    if FileManager.default.fileExists(atPath: rawTempURL.path) {
                        try? FileManager.default.removeItem(at: finalOutputURL)
                        do {
                            try FileManager.default.moveItem(at: rawTempURL, to: finalOutputURL)
                            let fallback = RecordingResult(
                                fileURL: finalOutputURL,
                                durationSeconds: rawResult.durationSeconds,
                                fileSizeBytes: rawResult.fileSizeBytes
                            )
                            self.finishSession(with: .completed(fallback))
                            return
                        } catch {
                            try? FileManager.default.removeItem(at: rawTempURL)
                        }
                    }
                    self.finishSession(with: .cancelled)
                    self.alertPresenter.showError(
                        title: L10n.string(.errorRecordFailedTitle),
                        message: error.localizedDescription
                    )
                }
            } catch RecordingError.emptyRecording {
                if let rawTempURL { try? FileManager.default.removeItem(at: rawTempURL) }
                self.finishSession(with: .cancelled)
            } catch {
                if let rawTempURL { try? FileManager.default.removeItem(at: rawTempURL) }
                self.finishSession(with: .cancelled)
                self.alertPresenter.showError(
                    title: L10n.string(.errorRecordFailedTitle),
                    message: error.localizedDescription
                )
            }
        }
    }

    /// 取消准备态、倒计时或丢弃正在进行的录制（自动清理临时文件）。
    public func cancel() {
        guard phase != .idle else { return }
        dismissCountdownPanel()
        let hadLiveCapture = (phase == .recording || phase == .paused)
        phase = .finishing
        inputMonitor.stop()
        telemetryRecorder.cancel()
        toastPresenter.dismissImmediately()
        stopTimer()
        onStateChanged?()

        let writer = activeWriter
        activeWriter = nil
        let rawTempURL = activeRawTempURL

        if !hadLiveCapture && writer == nil {
            if let rawTempURL { try? FileManager.default.removeItem(at: rawTempURL) }
            finishSession(with: .cancelled)
            return
        }

        Task { [weak self] in
            guard let self else { return }
            await self.streamService.stopStreamOnly()
            await writer?.cancel()
            if let rawTempURL { try? FileManager.default.removeItem(at: rawTempURL) }
            self.finishSession(with: .cancelled)
        }
    }

    private func handleReadyRegionChanged(_ newScreenRect: CGRect) {
        guard phase == .ready, let req = currentRequest else { return }
        let displayFrame = req.displayTarget.frame
        let rectInView = CGRect(
            x: newScreenRect.minX - displayFrame.minX,
            y: newScreenRect.minY - displayFrame.minY,
            width: newScreenRect.width,
            height: newScreenRect.height
        )
        let updatedSelection = CaptureSelection(
            rectInView: rectInView,
            rectInScreen: newScreenRect,
            viewSize: displayFrame.size
        )
        savedRegionSelection = updatedSelection
        currentRequest = RecordingRequest(
            displayTarget: req.displayTarget,
            mode: .region(updatedSelection),
            settings: currentSettings
        )
        controlBarPanel?.updateAnchorRect(newScreenRect)
    }

    /// 供控制条及单元测试在准备态切换录制目标（全屏 / 窗口 / 区域）。
    public func selectTargetKindForReady(_ kind: RecordingTargetKind) {
        guard phase == .ready, let req = currentRequest else { return }
        switch kind {
        case .fullScreen:
            activeTargetKind = .fullScreen
            isPickingWindow = false
        case .window:
            activeTargetKind = .window
            isPickingWindow = true
        case .region:
            activeTargetKind = .region
            isPickingWindow = false
            // 主动选定自定义局部区域时关闭全屏跟拍，保证红框局部所见即所得
            if currentSettings.autoFollowEnabled {
                currentSettings.autoFollowEnabled = false
                onSettingsChanged?(currentSettings)
            }
            if savedRegionSelection == nil {
                savedRegionSelection = Self.makeDefaultCenteredRegion(on: req.displayTarget)
            }
        }
        syncReadyTargetOverlays()
        refreshUI()
    }

    /// 供悬停选窗器及单元测试在准备态锁定指定应用窗口。
    public func lockWindowTargetForReady(_ target: RecordingWindowTarget) {
        guard phase == .ready else { return }
        activeTargetKind = .window
        selectedWindowTarget = target
        isPickingWindow = false
        syncReadyTargetOverlays()
        refreshUI()
        controlBarPanel?.makeKey()
    }

    /// 供控制条及单元测试在准备态切换「3-2-1 倒计时」开关。
    public func toggleCountdownForReady() {
        guard phase == .ready else { return }
        currentSettings.countdownSeconds = (currentSettings.countdownSeconds > 0) ? 0 : 3
        onSettingsChanged?(currentSettings)
        refreshUI()
    }

    /// 供控制条及单元测试在准备态切换「智能跟拍」开关：
    /// 开启时若当前为红框区域则立刻隐藏红框切为全屏自由跟拍；关闭时若存在记忆选区则无缝还原红框与控制条锚点。
    public func setAutoFollowEnabledForReady(_ enabled: Bool) {
        guard phase == .ready, currentSettings.autoFollowEnabled != enabled else { return }
        currentSettings.autoFollowEnabled = enabled
        if enabled && activeTargetKind == .region {
            activeTargetKind = .fullScreen
        } else if !enabled && activeTargetKind == .fullScreen && savedRegionSelection != nil {
            activeTargetKind = .region
        }
        onSettingsChanged?(currentSettings)
        syncReadyTargetOverlays()
        refreshUI()
    }

    private func toggleAutoFollow() {
        setAutoFollowEnabledForReady(!currentSettings.autoFollowEnabled)
    }

    private func syncReadyTargetOverlays() {
        guard phase == .ready, let req = currentRequest else { return }

        switch activeTargetKind {
        case .fullScreen:
            dismissRegionFramePanel()
            dismissWindowPickerPanel()
            controlBarPanel?.updateAnchorRect(nil)
            controlBarPanel?.orderFrontRegardless()

        case .region:
            dismissWindowPickerPanel()
            let sel = savedRegionSelection ?? Self.makeDefaultCenteredRegion(on: req.displayTarget)
            savedRegionSelection = sel
            if regionFramePanel == nil {
                let framePanel = RecordRegionFramePanel(
                    captureRectInScreen: sel.rectInScreen,
                    screenFrame: req.displayTarget.frame,
                    scaleFactor: req.displayTarget.scaleFactor,
                    onRegionChanged: { [weak self] newScreenRect in
                        self?.handleReadyRegionChanged(newScreenRect)
                    }
                )
                framePanel.orderFrontRegardless()
                regionFramePanel = framePanel
            }
            controlBarPanel?.updateAnchorRect(sel.rectInScreen)
            controlBarPanel?.orderFrontRegardless()

        case .window:
            dismissRegionFramePanel()
            let pickerMode: RecordWindowPickerPanel.InteractionMode
            if !isPickingWindow, let locked = selectedWindowTarget {
                pickerMode = .locked(locked)
            } else {
                pickerMode = .picking
            }
            if let existing = windowPickerPanel {
                existing.apply(mode: pickerMode)
                existing.orderFrontRegardless()
            } else {
                let picker = RecordWindowPickerPanel(
                    displayTarget: req.displayTarget,
                    initialMode: pickerMode
                )
                picker.onSelectWindow = { [weak self] target in
                    self?.lockWindowTargetForReady(target)
                }
                picker.onCancel = { [weak self] in
                    self?.cancel()
                }
                picker.orderFrontRegardless()
                windowPickerPanel = picker
            }
            if case .locked(let locked) = pickerMode {
                controlBarPanel?.updateAnchorRect(locked.frameInScreen)
            } else {
                controlBarPanel?.updateAnchorRect(nil)
            }
            controlBarPanel?.orderFrontRegardless()
        }
    }

    private static func makeDefaultCenteredRegion(on displayTarget: DisplayTarget) -> CaptureSelection {
        let frame = displayTarget.frame
        let w = max(240, round(frame.width * 0.62))
        let h = max(180, round(frame.height * 0.62))
        let localRect = CGRect(
            x: round((frame.width - w) / 2),
            y: round((frame.height - h) / 2),
            width: w,
            height: h
        )
        let screenRect = CGRect(
            x: frame.minX + localRect.minX,
            y: frame.minY + localRect.minY,
            width: localRect.width,
            height: localRect.height
        )
        return CaptureSelection(rectInView: localRect, rectInScreen: screenRect, viewSize: frame.size)
    }

    private func toggleSystemAudio() {
        guard phase == .ready else { return }
        currentSettings.captureSystemAudio.toggle()
        onSettingsChanged?(currentSettings)
        refreshUI()
    }

    private func toggleMicrophone() {
        guard phase == .ready else { return }
        if currentSettings.microphoneEnabled {
            currentSettings.microphoneEnabled = false
            onSettingsChanged?(currentSettings)
            refreshUI()
            return
        }

        Task { [weak self] in
            guard let self, self.phase == .ready else { return }
            let granted = await self.audioDeviceService.ensureMicrophoneAccess()
            guard self.phase == .ready else { return }
            if granted {
                self.currentSettings.microphoneEnabled = true
                self.onSettingsChanged?(self.currentSettings)
                self.refreshUI()
            } else {
                self.presentMicrophonePermissionAlert()
            }
        }
    }

    private func selectMicrophoneDevice(_ deviceID: String?) {
        guard phase == .ready else { return }
        Task { [weak self] in
            guard let self, self.phase == .ready else { return }
            let granted = await self.audioDeviceService.ensureMicrophoneAccess()
            guard self.phase == .ready else { return }
            if granted {
                self.currentSettings.microphoneEnabled = true
                self.currentSettings.microphoneDeviceID = deviceID
                self.onSettingsChanged?(self.currentSettings)
                self.refreshUI()
            } else {
                self.presentMicrophonePermissionAlert()
            }
        }
    }

    /// 一键重录（Cap 风格 Restart）：丢弃当前片段、清理临时文件并按原目标立即重新开录。
    public func restartRecording() {
        guard phase == .recording || phase == .paused else { return }
        inputMonitor.stop()
        telemetryRecorder.cancel()
        stopTimer()
        accumulatedRecordedSeconds = 0
        currentSegmentStartDate = nil

        let oldWriter = activeWriter
        activeWriter = nil
        let oldRawTemp = activeRawTempURL
        activeRawTempURL = nil
        activeCameraEngine = nil
        phase = .finishing
        onStateChanged?()

        Task { [weak self] in
            guard let self else { return }
            await self.streamService.stopStreamOnly()
            await oldWriter?.cancel()
            if let oldRawTemp { try? FileManager.default.removeItem(at: oldRawTemp) }
            guard self.currentRequest != nil else { return }
            self.phase = .ready
            self.regionFramePanel?.setRecording(false)
            self.regionFramePanel?.setPaused(false)
            self.refreshUI()
            self.startRecording()
        }
    }

    private func startRecording() {
        guard phase == .ready, let baseRequest = currentRequest else { return }
        if activeTargetKind == .window && (isPickingWindow || selectedWindowTarget == nil) {
            return
        }

        if currentSettings.countdownSeconds > 0 {
            beginCountdown(for: baseRequest, seconds: currentSettings.countdownSeconds)
            return
        }

        beginLiveCapture(for: baseRequest)
    }

    private func beginCountdown(for baseRequest: RecordingRequest, seconds: Int) {
        phase = .countdown
        dismissWindowPickerPanel()
        controlBarPanel?.orderOut(nil)
        onStateChanged?()

        let targetCenter: CGPoint
        switch effectiveMode {
        case .region(let sel):
            targetCenter = CGPoint(x: sel.rectInScreen.midX, y: sel.rectInScreen.midY)
        case .window(let win):
            targetCenter = CGPoint(x: win.frameInScreen.midX, y: win.frameInScreen.midY)
        case .fullScreen:
            targetCenter = CGPoint(x: baseRequest.displayTarget.frame.midX, y: baseRequest.displayTarget.frame.midY)
        }

        let panel = RecordCountdownPanel(centerInScreen: targetCenter)
        countdownPanel = panel
        panel.start(
            seconds: seconds,
            onCompleted: { [weak self] in
                guard let self, self.phase == .countdown, let req = self.currentRequest else { return }
                self.countdownPanel = nil
                self.controlBarPanel?.orderFrontRegardless()
                self.beginLiveCapture(for: req)
            },
            onCancelled: { [weak self] in
                guard let self, self.phase == .countdown else { return }
                self.countdownPanel = nil
                self.phase = .ready
                self.syncReadyTargetOverlays()
                self.controlBarPanel?.orderFrontRegardless()
                self.controlBarPanel?.makeKey()
                self.refreshUI()
                self.onStateChanged?()
            }
        )
    }

    private func beginLiveCapture(for baseRequest: RecordingRequest) {
        phase = .recording
        dismissWindowPickerPanel()
        controlBarPanel?.orderFrontRegardless()
        onStateChanged?()

        let updatedRequest = RecordingRequest(
            displayTarget: baseRequest.displayTarget,
            mode: effectiveMode,
            settings: currentSettings
        )
        currentRequest = updatedRequest

        Task { [weak self] in
            guard let self, self.phase == .recording else { return }

            var effectiveMicEnabled = self.currentSettings.microphoneEnabled
            if effectiveMicEnabled {
                let granted = await self.audioDeviceService.ensureMicrophoneAccess()
                guard self.phase == .recording else { return }
                if !granted {
                    effectiveMicEnabled = false
                    self.currentSettings.microphoneEnabled = false
                    self.onSettingsChanged?(self.currentSettings)
                    self.presentMicrophonePermissionAlert()
                }
            }

            let resolvedDevice = effectiveMicEnabled
                ? self.audioDeviceService.resolveDevice(preferredID: self.currentSettings.microphoneDeviceID)
                : nil
            if effectiveMicEnabled && resolvedDevice == nil {
                effectiveMicEnabled = false
            }

            let effectiveSystemAudio = self.currentSettings.captureSystemAudio
            let audioMode: RecordingAudioMode
            switch (effectiveSystemAudio, effectiveMicEnabled) {
            case (true, true):  audioMode = .systemAndMicrophone
            case (true, false): audioMode = .systemAudioOnly
            case (false, true): audioMode = .microphoneOnly
            case (false, false): audioMode = .none
            }

            let spec = RecordingOutputSpec.compute(
                sourcePointSize: updatedRequest.sourcePointSize,
                scaleFactor: updatedRequest.displayTarget.scaleFactor,
                quality: self.currentSettings.quality,
                fps: self.currentSettings.fps,
                codec: self.currentSettings.codec
            )

            do {
                let finalOutputURL = try RecordingFileURLBuilder.makeOutputURL(
                    in: self.currentSettings.resolvedDirectoryURL,
                    prefix: self.currentSettings.fileNamePrefix,
                    fileExtension: spec.preferredFileExtension
                )

                let captureRectInScreen: CGRect
                switch updatedRequest.mode {
                case .region(let sel): captureRectInScreen = sel.rectInScreen.standardized
                case .window(let win): captureRectInScreen = win.frameInScreen.standardized
                case .fullScreen:      captureRectInScreen = updatedRequest.displayTarget.frame.standardized
                }
                self.activeCaptureRectInScreen = captureRectInScreen
                self.activeFinalOutputURL = finalOutputURL
                self.activeFinalOutputSpec = spec
                self.activeSourcePointSize = updatedRequest.sourcePointSize

                let usePostDirector = self.currentSettings.autoFollowEnabled
                self.activeUsePostDirector = usePostDirector

                if usePostDirector {
                    // 智能跟拍（事后诸葛亮模式）：
                    // 录制期零 GPU 负担直录 Retina 超采样 420v NV12 临时原片（HEVC VBR 175+ fps 无掉帧）+ 高刷遥测采样
                    let rawSize = ScreenRecordStreamService.computeSupersampledCaptureSize(
                        sourcePointSize: updatedRequest.sourcePointSize,
                        scaleFactor: updatedRequest.displayTarget.scaleFactor,
                        outputSpec: spec
                    )
                    let rawSpec = RecordingOutputSpec(
                        pixelWidth: rawSize.width,
                        pixelHeight: rawSize.height,
                        fps: spec.fps,
                        averageBitRate: max(spec.averageBitRate, 12_000_000),
                        hevcQuality: 0.70,
                        codec: .hevc
                    )
                    let rawTempURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("Tei-Raw-\(UUID().uuidString).\(spec.preferredFileExtension)", isDirectory: false)
                    self.activeRawTempURL = rawTempURL
                    self.activeCameraEngine = nil

                    let rawWriter = try VideoAssetWriter(
                        outputURL: rawTempURL,
                        spec: rawSpec,
                        audioMode: audioMode,
                        maxInFlightVideoFrames: spec.fps >= 120 ? 5 : 4
                    )
                    self.activeWriter = rawWriter

                    try await self.streamService.start(
                        request: updatedRequest,
                        spec: rawSpec,
                        writer: rawWriter,
                        microphoneEnabled: effectiveMicEnabled,
                        microphoneDeviceID: resolvedDevice?.id,
                        captureSystemAudio: effectiveSystemAudio,
                        cameraEngine: nil,
                        captureRectInScreen: captureRectInScreen,
                        hideSystemCursorForPostRender: self.currentSettings.showsCursor,
                        onError: { [weak self] error in
                            Task { @MainActor [weak self] in
                                self?.handleUnexpectedStreamError(error)
                            }
                        }
                    )

                    guard self.phase == .recording else {
                        await self.streamService.stopStreamOnly()
                        await rawWriter.cancel()
                        try? FileManager.default.removeItem(at: rawTempURL)
                        return
                    }

                    self.telemetryRecorder.start(
                        captureRectInScreen: captureRectInScreen,
                        ignoredControlBarRect: self.controlBarPanel?.frame ?? .zero,
                        sampleRateHz: spec.fps >= 120 ? 120 : 60
                    ) { [weak rawWriter] hostTime in
                        rawWriter?.currentMediaTimeSeconds(forHostTime: hostTime)
                    }
                } else {
                    // 实时零等待模式（手动 ⌥Z 聚焦 + 点击波纹）
                    self.activeRawTempURL = nil
                    let writer = try VideoAssetWriter(
                        outputURL: finalOutputURL,
                        spec: spec,
                        audioMode: audioMode,
                        maxInFlightVideoFrames: spec.fps >= 120 ? 5 : 4
                    )
                    self.activeWriter = writer

                    let cameraEngine = RecordingCameraEngine(
                        preferredZoomPreset: CGFloat(self.currentSettings.zoomScale),
                        clickRipplesEnabled: self.currentSettings.showClickRipples
                    )
                    self.activeCameraEngine = cameraEngine

                    try await self.streamService.start(
                        request: updatedRequest,
                        spec: spec,
                        writer: writer,
                        microphoneEnabled: effectiveMicEnabled,
                        microphoneDeviceID: resolvedDevice?.id,
                        captureSystemAudio: effectiveSystemAudio,
                        cameraEngine: cameraEngine,
                        captureRectInScreen: captureRectInScreen,
                        hideSystemCursorForPostRender: false,
                        onError: { [weak self] error in
                            Task { @MainActor [weak self] in
                                self?.handleUnexpectedStreamError(error)
                            }
                        }
                    )

                    guard self.phase == .recording else {
                        await self.streamService.stopStreamOnly()
                        await writer.cancel()
                        return
                    }
                }

                self.accumulatedRecordedSeconds = 0
                self.currentSegmentStartDate = Date()
                self.startInputMonitorIfRecording()
                self.regionFramePanel?.setRecording(true)
                self.startTimer()
                self.refreshUI()
                self.onStateChanged?()
            } catch RecordingError.screenPermissionDenied {
                await self.activeWriter?.cancel()
                if let rawTemp = self.activeRawTempURL { try? FileManager.default.removeItem(at: rawTemp) }
                self.activeWriter = nil
                self.finishSession(with: .cancelled)
                self.permissionChecker.requestPermission()
                self.alertPresenter.showScreenPermissionRequired(
                    onOpenSettings: { [weak self] in self?.permissionChecker.openSystemSettings() }
                )
            } catch {
                await self.activeWriter?.cancel()
                if let rawTemp = self.activeRawTempURL { try? FileManager.default.removeItem(at: rawTemp) }
                self.activeWriter = nil
                self.finishSession(with: .cancelled)
                self.alertPresenter.showError(
                    title: L10n.string(.errorRecordFailedTitle),
                    message: error.localizedDescription
                )
            }
        }
    }

    private func toggleMuteWhileRecording() {
        guard (phase == .recording || phase == .paused), let writer = activeWriter else { return }
        writer.isMicrophoneMuted.toggle()
        refreshUI()
    }

    private func startInputMonitorIfRecording() {
        guard phase == .recording else { return }
        if activeUsePostDirector {
            let recorder = telemetryRecorder
            inputMonitor.start(
                captureRectInScreen: activeCaptureRectInScreen,
                handlers: RecordingInputMonitor.Handlers(
                    onToggleZoom: { cursor in
                        recorder.recordManualZoomCue(action: .toggle, normalizedCursor: cursor)
                    },
                    onAdjustZoom: { delta, cursor in
                        recorder.recordManualZoomCue(action: .adjust(delta), normalizedCursor: cursor)
                    },
                    onClick: { normalizedPoint, kind, hostTime in
                        recorder.recordClick(normalizedPoint: normalizedPoint, kind: kind, atHostTime: hostTime)
                    },
                    isIgnoredScreenPoint: { [weak self] screenPoint in
                        self?.controlBarPanel?.frame.contains(screenPoint) ?? false
                    }
                )
            )
            return
        }

        guard let cameraEngine = activeCameraEngine else { return }
        inputMonitor.start(
            captureRectInScreen: activeCaptureRectInScreen,
            handlers: RecordingInputMonitor.Handlers(
                onToggleZoom: { [weak self] cursor in
                    self?.toggleFocusZoom(atNormalizedCursor: cursor)
                },
                onAdjustZoom: { [weak self] delta, cursor in
                    self?.adjustFocusZoom(by: delta, cursor: cursor)
                },
                onClick: { [weak cameraEngine] normalizedPoint, kind, _ in
                    cameraEngine?.triggerClickRipple(
                        atNormalizedPoint: normalizedPoint,
                        kind: kind,
                        at: CACurrentMediaTime()
                    )
                },
                isIgnoredScreenPoint: { [weak self] screenPoint in
                    self?.controlBarPanel?.frame.contains(screenPoint) ?? false
                }
            )
        )
    }

    private func toggleFocusZoomFromBar() {
        toggleFocusZoom(atNormalizedCursor: CGPoint(x: 0.5, y: 0.5))
    }

    private func toggleFocusZoom(atNormalizedCursor cursor: CGPoint?) {
        guard phase == .recording, let cameraEngine = activeCameraEngine else { return }
        _ = cameraEngine.toggleZoom(atNormalizedCursor: cursor)
        refreshUI()
    }

    private func adjustFocusZoom(by delta: CGFloat, cursor: CGPoint?) {
        guard phase == .recording, let cameraEngine = activeCameraEngine else { return }
        let result = cameraEngine.adjustZoom(by: delta, atNormalizedCursor: cursor)
        let roundedPreset = Double(result.preset)
        if abs(currentSettings.zoomScale - roundedPreset) >= 0.05 {
            currentSettings.zoomScale = roundedPreset
            onSettingsChanged?(currentSettings)
        }
        refreshUI()
    }

    private func handleUnexpectedStreamError(_ error: Error) {
        guard phase == .recording || phase == .paused else { return }
        stopAndSave()
        alertPresenter.showError(
            title: L10n.string(.errorRecordFailedTitle),
            message: error.localizedDescription
        )
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshUI()
                self?.onStateChanged?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        elapsedTimer = timer
    }

    private func stopTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func refreshUI() {
        controlBarPanel?.update(makeDisplayState())
    }

    private func makeDisplayState() -> RecordControlBarPanel.DisplayState {
        let resolvedDevice = audioDeviceService.resolveDevice(preferredID: currentSettings.microphoneDeviceID)
        return RecordControlBarPanel.DisplayState(
            isRecording: phase == .recording || phase == .paused,
            isPaused: phase == .paused,
            isFullScreen: activeTargetKind == .fullScreen,
            targetKind: activeTargetKind,
            isPickingWindow: isPickingWindow,
            countdownSeconds: currentSettings.countdownSeconds,
            captureSystemAudio: currentSettings.captureSystemAudio,
            microphoneEnabled: currentSettings.microphoneEnabled,
            microphoneMuted: activeWriter?.isMicrophoneMuted ?? false,
            selectedDeviceID: currentSettings.microphoneDeviceID,
            selectedDeviceName: resolvedDevice?.name,
            elapsedText: formattedElapsedTime,
            autoFollowEnabled: currentSettings.autoFollowEnabled,
            isZoomedIn: activeCameraEngine?.isZoomedIn ?? false,
            focusZoomScale: activeCameraEngine?.displayedZoomFactor ?? CGFloat(currentSettings.zoomScale)
        )
    }

    private func presentMicrophonePermissionAlert() {
        alertPresenter.showActionableError(
            title: L10n.string(.micPermissionAlertTitle),
            message: L10n.format(.micPermissionAlertMessage, AppConfiguration.appName),
            primaryButtonTitle: L10n.string(.permissionAlertOpenSettings),
            onPrimaryAction: { [weak self] in
                self?.audioDeviceService.openMicrophoneSettings()
            }
        )
    }

    private func dismissRegionFramePanel() {
        regionFramePanel?.orderOut(nil)
        regionFramePanel?.close()
        regionFramePanel = nil
    }

    private func dismissWindowPickerPanel() {
        windowPickerPanel?.stopAnimations()
        windowPickerPanel?.orderOut(nil)
        windowPickerPanel?.close()
        windowPickerPanel = nil
    }

    private func dismissCountdownPanel() {
        if let panel = countdownPanel {
            countdownPanel = nil
            panel.cancel()
        }
    }

    private func dismissOverlayPanels() {
        dismissCountdownPanel()
        dismissRegionFramePanel()
        dismissWindowPickerPanel()

        controlBarPanel?.orderOut(nil)
        controlBarPanel?.close()
        controlBarPanel = nil
    }

    private func finishSession(with outcome: RecordingOutcome) {
        inputMonitor.stop()
        telemetryRecorder.cancel()
        stopTimer()
        accumulatedRecordedSeconds = 0
        currentSegmentStartDate = nil
        currentRequest = nil
        activeTargetKind = .fullScreen
        savedRegionSelection = nil
        selectedWindowTarget = nil
        isPickingWindow = false
        activeWriter = nil
        activeCameraEngine = nil
        activeCaptureRectInScreen = .zero
        activeUsePostDirector = false
        activeRawTempURL = nil
        activeFinalOutputURL = nil
        activeFinalOutputSpec = nil
        activeSourcePointSize = .zero

        dismissOverlayPanels()

        let callback = completionHandler
        completionHandler = nil
        onSettingsChanged = nil
        phase = .idle
        onStateChanged?()

        callback?(outcome)
    }
}
