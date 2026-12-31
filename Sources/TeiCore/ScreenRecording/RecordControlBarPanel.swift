import AppKit

/// 录屏底部悬浮液态玻璃控制条（严格遵循 `hasShadow = false` + `GlassPanelContainerView(shadowPadding: 12)`）：
/// - 准备态：`[ 🖥 全屏 | 🪟 窗口 | ⬚ 区域 ]   [ ✨ 智能跟拍 | ⏱ 3s | 🔊 | 🎤 | ▾ ]   [ ● 开始录制 ]   ( ✕ )`
/// - 录制态：`[ ⋮⋮ 🔴/🟠 00:12  🎤  🔍/✨ ]   [ ↻ 重录 | ⏸ 暂停 / ▶ 继续 | ⏹ 停止保存 ]   ( ✕ )`（支持按住自由拖动到屏幕任意位置）
@MainActor
public final class RecordControlBarPanel: NSPanel {
    public struct Callbacks {
        public let onSelectTargetKind: ((RecordingTargetKind) -> Void)?
        public let onToggleCountdown: (() -> Void)?
        public let onToggleSystemAudio: () -> Void
        public let onToggleMicrophone: () -> Void
        public let onSelectMicrophoneDevice: (_ deviceID: String?) -> Void
        public let onAvailableDevices: () -> [AudioInputDevice]
        public let onToggleAutoFollow: (() -> Void)?
        public let onStart: () -> Void
        public let onTogglePause: () -> Void
        public let onRestart: (() -> Void)?
        public let onStop: () -> Void
        public let onToggleMute: () -> Void
        public let onToggleFocusZoom: (() -> Void)?
        public let onStepFocusZoom: ((_ delta: CGFloat) -> Void)?
        public let onCancel: () -> Void

        public init(
            onSelectTargetKind: ((RecordingTargetKind) -> Void)? = nil,
            onToggleCountdown: (() -> Void)? = nil,
            onToggleSystemAudio: @escaping () -> Void,
            onToggleMicrophone: @escaping () -> Void,
            onSelectMicrophoneDevice: @escaping (_ deviceID: String?) -> Void,
            onAvailableDevices: @escaping () -> [AudioInputDevice],
            onToggleAutoFollow: (() -> Void)? = nil,
            onStart: @escaping () -> Void,
            onTogglePause: @escaping () -> Void,
            onRestart: (() -> Void)? = nil,
            onStop: @escaping () -> Void,
            onToggleMute: @escaping () -> Void,
            onToggleFocusZoom: (() -> Void)? = nil,
            onStepFocusZoom: ((_ delta: CGFloat) -> Void)? = nil,
            onCancel: @escaping () -> Void
        ) {
            self.onSelectTargetKind = onSelectTargetKind
            self.onToggleCountdown = onToggleCountdown
            self.onToggleSystemAudio = onToggleSystemAudio
            self.onToggleMicrophone = onToggleMicrophone
            self.onSelectMicrophoneDevice = onSelectMicrophoneDevice
            self.onAvailableDevices = onAvailableDevices
            self.onToggleAutoFollow = onToggleAutoFollow
            self.onStart = onStart
            self.onTogglePause = onTogglePause
            self.onRestart = onRestart
            self.onStop = onStop
            self.onToggleMute = onToggleMute
            self.onToggleFocusZoom = onToggleFocusZoom
            self.onStepFocusZoom = onStepFocusZoom
            self.onCancel = onCancel
        }
    }

    public struct DisplayState: Equatable {
        public let isRecording: Bool
        public let isPaused: Bool
        public let isFullScreen: Bool
        public let targetKind: RecordingTargetKind
        public let isPickingWindow: Bool
        public let countdownSeconds: Int
        public let captureSystemAudio: Bool
        public let microphoneEnabled: Bool
        public let microphoneMuted: Bool
        public let selectedDeviceID: String?
        public let selectedDeviceName: String?
        public let elapsedText: String
        public let autoFollowEnabled: Bool
        public let isZoomedIn: Bool
        public let focusZoomScale: CGFloat

        public init(
            isRecording: Bool,
            isPaused: Bool = false,
            isFullScreen: Bool,
            targetKind: RecordingTargetKind? = nil,
            isPickingWindow: Bool = false,
            countdownSeconds: Int = 3,
            captureSystemAudio: Bool = false,
            microphoneEnabled: Bool,
            microphoneMuted: Bool,
            selectedDeviceID: String?,
            selectedDeviceName: String?,
            elapsedText: String,
            autoFollowEnabled: Bool = true,
            isZoomedIn: Bool = false,
            focusZoomScale: CGFloat = 1.0
        ) {
            self.isRecording = isRecording
            self.isPaused = isPaused
            let resolvedKind = targetKind ?? (isFullScreen ? .fullScreen : .region)
            self.targetKind = resolvedKind
            self.isFullScreen = (resolvedKind == .fullScreen)
            self.isPickingWindow = isPickingWindow
            self.countdownSeconds = countdownSeconds
            self.captureSystemAudio = captureSystemAudio
            self.microphoneEnabled = microphoneEnabled
            self.microphoneMuted = microphoneMuted
            self.selectedDeviceID = selectedDeviceID
            self.selectedDeviceName = selectedDeviceName
            self.elapsedText = elapsedText
            self.autoFollowEnabled = autoFollowEnabled
            self.isZoomedIn = isZoomedIn
            self.focusZoomScale = focusZoomScale
        }
    }

    private static let shadowPadding: CGFloat = 12
    private static let gapFromRegion: CGFloat = 14
    private static let screenMargin: CGFloat = 14

    private var anchorRect: CGRect?
    private var userDraggedVisibleOrigin: CGPoint?
    private let screenFrame: CGRect
    private let barView: RecordControlBarView
    private var currentState: DisplayState

    public init(
        anchorRectInScreen: CGRect?,
        screenFrame: CGRect,
        initialState: DisplayState,
        callbacks: Callbacks
    ) {
        self.anchorRect = anchorRectInScreen
        self.screenFrame = screenFrame
        self.currentState = initialState
        self.barView = RecordControlBarView(initialState: initialState, callbacks: callbacks)

        let visibleSize = barView.preferredSize
        let visibleFrame = Self.computeVisibleFrame(
            size: visibleSize,
            anchorRect: anchorRectInScreen,
            screenFrame: screenFrame
        )
        let panelFrame = GlassPanelContainerView.expandedFrame(
            for: visibleFrame,
            shadowPadding: Self.shadowPadding
        )
        super.init(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // 严格高于 RecordRegionFramePanel（.statusBar），保证拖动/点击红框时控制条永远浮在最顶层可点
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)

        let container = GlassPanelContainerView(
            surfaceView: barView,
            shadowPadding: Self.shadowPadding
        )
        container.frame = CGRect(origin: .zero, size: panelFrame.size)
        container.autoresizingMask = [.width, .height]
        contentView = container

        barView.onDragByDelta = { [weak self] dx, dy in
            self?.moveByDragDelta(dx: dx, dy: dy)
        }
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    /// 避免 12pt 透明阴影留白触发 AppKit 边缘纠偏，保证控制条与选区框严格对齐。
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// 准备态拖动/缩放选区框或切换全屏跟拍时，让底部液态玻璃条实时顺滑跟随或居中落位。
    public func updateAnchorRect(_ newAnchorRect: CGRect?) {
        anchorRect = newAnchorRect
        userDraggedVisibleOrigin = nil
        repositionToCurrentAnchor(display: false)
    }

    /// 供用户手动拖动悬浮条到屏幕任意角落，自动钳制在屏幕安全范围内，不挡底部按钮。
    public func moveByDragDelta(dx: CGFloat, dy: CGFloat) {
        let currentVisible = frame.insetBy(dx: Self.shadowPadding, dy: Self.shadowPadding)
        let minX = screenFrame.minX + Self.screenMargin
        let maxX = max(minX, screenFrame.maxX - currentVisible.width - Self.screenMargin)
        let minY = screenFrame.minY + Self.screenMargin
        let maxY = max(minY, screenFrame.maxY - currentVisible.height - Self.screenMargin)
        let nextVisibleOrigin = CGPoint(
            x: round(min(max(currentVisible.minX + dx, minX), maxX)),
            y: round(min(max(currentVisible.minY + dy, minY), maxY))
        )
        userDraggedVisibleOrigin = nextVisibleOrigin
        let nextVisibleFrame = CGRect(origin: nextVisibleOrigin, size: currentVisible.size)
        let nextPanelFrame = GlassPanelContainerView.expandedFrame(
            for: nextVisibleFrame,
            shadowPadding: Self.shadowPadding
        )
        setFrameOrigin(nextPanelFrame.origin)
    }

    public func update(_ state: DisplayState) {
        let structuralChanged = (state.isRecording != currentState.isRecording)
            || (state.isPaused != currentState.isPaused)
            || (state.targetKind != currentState.targetKind)
            || (state.isPickingWindow != currentState.isPickingWindow)
            || (state.countdownSeconds != currentState.countdownSeconds)
            || (state.microphoneEnabled != currentState.microphoneEnabled)
            || (state.selectedDeviceName != currentState.selectedDeviceName)
        if state.isRecording != currentState.isRecording {
            userDraggedVisibleOrigin = nil
        }
        currentState = state
        barView.apply(state)

        if structuralChanged {
            repositionToCurrentAnchor(display: true)
        }
    }

    public override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            barView.triggerCancel()
        case 36, 76: // Return / Enter
            if currentState.isRecording {
                barView.triggerStop()
            } else {
                barView.triggerStart()
            }
        case 49: // Space：准备态开始录制，录制中暂停/继续
            if currentState.isRecording {
                barView.triggerTogglePause()
            } else {
                barView.triggerStart()
            }
        default:
            super.keyDown(with: event)
        }
    }

    private func repositionToCurrentAnchor(display: Bool) {
        let nextVisibleSize = barView.preferredSize
        let nextVisibleFrame: CGRect
        if let customOrigin = userDraggedVisibleOrigin {
            let minX = screenFrame.minX + Self.screenMargin
            let maxX = max(minX, screenFrame.maxX - nextVisibleSize.width - Self.screenMargin)
            let minY = screenFrame.minY + Self.screenMargin
            let maxY = max(minY, screenFrame.maxY - nextVisibleSize.height - Self.screenMargin)
            nextVisibleFrame = CGRect(
                x: round(min(max(customOrigin.x, minX), maxX)),
                y: round(min(max(customOrigin.y, minY), maxY)),
                width: ceil(nextVisibleSize.width),
                height: ceil(nextVisibleSize.height)
            )
            userDraggedVisibleOrigin = nextVisibleFrame.origin
        } else {
            nextVisibleFrame = Self.computeVisibleFrame(
                size: nextVisibleSize,
                anchorRect: anchorRect,
                screenFrame: screenFrame
            )
        }
        let nextPanelFrame = GlassPanelContainerView.expandedFrame(
            for: nextVisibleFrame,
            shadowPadding: Self.shadowPadding
        )
        if frame.size == nextPanelFrame.size {
            if frame.origin != nextPanelFrame.origin {
                setFrameOrigin(nextPanelFrame.origin)
            }
        } else {
            setFrame(nextPanelFrame, display: display, animate: false)
        }
    }

    private static func computeVisibleFrame(
        size: CGSize,
        anchorRect: CGRect?,
        screenFrame: CGRect
    ) -> CGRect {
        let x: CGFloat
        let y: CGFloat
        if let anchor = anchorRect {
            if anchor.minY - gapFromRegion - size.height >= screenFrame.minY + screenMargin {
                y = anchor.minY - gapFromRegion - size.height
            } else if anchor.maxY + gapFromRegion + size.height <= screenFrame.maxY - screenMargin {
                y = anchor.maxY + gapFromRegion
            } else {
                y = screenFrame.minY + screenMargin
            }
            let idealX = anchor.midX - size.width / 2
            let minX = screenFrame.minX + screenMargin
            let maxX = max(minX, screenFrame.maxX - size.width - screenMargin)
            x = min(max(idealX, minX), maxX)
        } else {
            x = screenFrame.midX - size.width / 2
            y = screenFrame.minY + 28
        }
        return CGRect(x: round(x), y: round(y), width: ceil(size.width), height: ceil(size.height))
    }
}

@MainActor
private final class RecordControlBarView: NSView {
    private static let pillHeight: CGFloat = 38
    private static let innerInset: CGFloat = 4
    private static let innerButtonHeight: CGFloat = 30

    private let callbacks: RecordControlBarPanel.Callbacks
    private var state: RecordControlBarPanel.DisplayState
    var onDragByDelta: ((CGFloat, CGFloat) -> Void)?
    private var lastDragScreenLocation: CGPoint?

    private let groupStack = NSStackView()

    // 准备态组件：Cap 风格目标切换胶囊（全屏 / 窗口 / 区域）
    private let readyTargetCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: true)
    private let fullScreenTargetButton: LiquidGlassButton
    private let windowTargetButton: LiquidGlassButton
    private let regionTargetButton: LiquidGlassButton

    // 准备态组件：智能跟拍 + 倒计时 + 系统声 + 麦克风
    private let readyAudioCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: true)
    private let autoFollowButton: LiquidGlassButton
    private let countdownButton: LiquidGlassButton
    private let systemAudioButton: LiquidGlassButton
    private let readyMicButton: LiquidGlassButton
    private let deviceMenuButton: LiquidGlassButton
    private let startCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: true)
    private let startButton: LiquidGlassButton

    // 录制态组件（含可拖拽抓手 + 一键重录）
    private let statusCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: false)
    private let dragGripIcon = NSImageView()
    private let recordDot = NSView()
    private let timerLabel = NSTextField(labelWithString: "00:00")
    private let muteButton: LiquidGlassButton
    private let focusZoomButton: LiquidGlassButton
    private var zoomWheelStepper = ScrollWheelStepper()
    private let liveActionsCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: true)
    private let restartButton: LiquidGlassButton
    private let pauseButton: LiquidGlassButton
    private let stopButton: LiquidGlassButton

    private let closeCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: true)

    init(initialState: RecordControlBarPanel.DisplayState, callbacks: RecordControlBarPanel.Callbacks) {
        self.state = initialState
        self.callbacks = callbacks

        self.fullScreenTargetButton = LiquidGlassButton(
            symbolName: "display",
            title: L10n.string(.recordTargetFullScreen),
            toolTip: L10n.string(.recordTargetFullScreen),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 9,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleSelectFullScreenTarget)
        )
        self.windowTargetButton = LiquidGlassButton(
            symbolName: "macwindow",
            title: L10n.string(.recordTargetWindow),
            toolTip: L10n.string(.recordPickWindowHint),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 9,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleSelectWindowTarget)
        )
        self.regionTargetButton = LiquidGlassButton(
            symbolName: "rectangle.dashed",
            title: L10n.string(.recordTargetRegion),
            toolTip: L10n.string(.recordTargetRegion),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 9,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleSelectRegionTarget)
        )
        self.autoFollowButton = LiquidGlassButton(
            symbolName: "sparkles",
            title: L10n.string(.recordAutoFollow),
            toolTip: L10n.string(.recordAutoFollowTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 9,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleToggleAutoFollow)
        )
        self.countdownButton = LiquidGlassButton(
            symbolName: "timer",
            title: initialState.countdownSeconds > 0 ? "\(initialState.countdownSeconds)s" : nil,
            toolTip: L10n.string(.recordCountdownTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 8,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleToggleCountdown)
        )
        self.systemAudioButton = LiquidGlassButton(
            symbolName: "speaker.slash",
            title: nil,
            toolTip: L10n.string(.recordSystemAudioTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleToggleSystemAudio)
        )
        self.readyMicButton = LiquidGlassButton(
            symbolName: "mic.slash",
            title: L10n.string(.recordMicOff),
            toolTip: L10n.string(.recordMicToggleTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 9,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleToggleMic)
        )
        self.deviceMenuButton = LiquidGlassButton(
            symbolName: "chevron.down",
            title: nil,
            toolTip: L10n.string(.recordMicSelectTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleOpenDeviceMenu)
        )
        self.startButton = LiquidGlassButton(
            symbolName: "record.circle.fill",
            title: L10n.string(initialState.isFullScreen ? .recordStartFullScreen : .recordStart),
            toolTip: L10n.string(.recordStartTooltip),
            isPrimary: true,
            height: Self.innerButtonHeight,
            horizontalPadding: 13,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleStart)
        )
        self.muteButton = LiquidGlassButton(
            symbolName: "mic.fill",
            title: nil,
            toolTip: L10n.string(.recordMuteTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleToggleMute)
        )
        self.focusZoomButton = LiquidGlassButton(
            symbolName: "magnifyingglass",
            title: "1.0×",
            toolTip: L10n.string(.recordFocusZoomTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 9,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleToggleFocusZoom)
        )
        self.restartButton = LiquidGlassButton(
            symbolName: "arrow.counterclockwise",
            title: nil,
            toolTip: L10n.string(.recordRestartTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleRestart)
        )
        self.pauseButton = LiquidGlassButton(
            symbolName: "pause.fill",
            title: L10n.string(.recordPause),
            toolTip: L10n.string(.recordPauseTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 10,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleTogglePause)
        )
        self.stopButton = LiquidGlassButton(
            symbolName: "stop.fill",
            title: L10n.string(.recordStopAndSave),
            toolTip: L10n.string(.recordStopTooltip),
            isPrimary: true,
            height: Self.innerButtonHeight,
            horizontalPadding: 13,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleStop)
        )

        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)

        fullScreenTargetButton.target = self
        windowTargetButton.target = self
        regionTargetButton.target = self
        autoFollowButton.target = self
        countdownButton.target = self
        systemAudioButton.target = self
        readyMicButton.target = self
        deviceMenuButton.target = self
        startButton.target = self
        muteButton.target = self
        focusZoomButton.target = self
        restartButton.target = self
        pauseButton.target = self
        stopButton.target = self

        buildContent()
        apply(initialState)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var preferredSize: CGSize {
        layoutSubtreeIfNeeded()
        let content = groupStack.fittingSize
        return CGSize(width: max(220, ceil(content.width)), height: Self.pillHeight)
    }

    func apply(_ next: RecordControlBarPanel.DisplayState) {
        state = next

        readyTargetCapsule.isHidden = next.isRecording
        readyAudioCapsule.isHidden = next.isRecording
        startCapsule.isHidden = next.isRecording
        statusCapsule.isHidden = !next.isRecording
        liveActionsCapsule.isHidden = !next.isRecording

        if !next.isRecording {
            fullScreenTargetButton.isActive = (next.targetKind == .fullScreen)
            windowTargetButton.isActive = (next.targetKind == .window)
            regionTargetButton.isActive = (next.targetKind == .region)

            autoFollowButton.updateContent(
                symbolName: "sparkles",
                title: L10n.string(.recordAutoFollow),
                toolTip: L10n.string(.recordAutoFollowTooltip)
            )
            autoFollowButton.isActive = next.autoFollowEnabled

            let countdownEnabled = next.countdownSeconds > 0
            countdownButton.updateContent(
                symbolName: "timer",
                title: countdownEnabled ? "\(next.countdownSeconds)s" : nil,
                toolTip: L10n.string(.recordCountdownTooltip)
            )
            countdownButton.isActive = countdownEnabled

            systemAudioButton.updateContent(
                symbolName: next.captureSystemAudio ? "speaker.wave.2.fill" : "speaker.slash",
                title: nil,
                toolTip: L10n.string(.recordSystemAudioTooltip)
            )
            systemAudioButton.isActive = next.captureSystemAudio

            let micSymbol = next.microphoneEnabled ? "mic.fill" : "mic.slash"
            let micTitle: String
            if next.microphoneEnabled {
                micTitle = Self.compactDeviceTitle(next.selectedDeviceName) ?? L10n.string(.recordMicOn)
            } else {
                micTitle = L10n.string(.recordMicOff)
            }
            readyMicButton.updateContent(
                symbolName: micSymbol,
                title: micTitle,
                toolTip: L10n.string(.recordMicToggleTooltip)
            )
            readyMicButton.isActive = next.microphoneEnabled

            let startTitleKey: L10nKey
            switch next.targetKind {
            case .fullScreen: startTitleKey = .recordStartFullScreen
            case .window:     startTitleKey = .recordStartWindow
            case .region:     startTitleKey = .recordStart
            }
            startButton.updateContent(
                symbolName: "record.circle.fill",
                title: L10n.string(startTitleKey),
                toolTip: L10n.string(.recordStartTooltip)
            )
            startButton.isEnabled = !(next.targetKind == .window && next.isPickingWindow)
            stopRecordingDotPulse()
        } else {
            timerLabel.stringValue = next.elapsedText
            muteButton.isHidden = !next.microphoneEnabled
            if next.microphoneEnabled {
                let symbol = next.microphoneMuted ? "mic.slash" : "mic.fill"
                muteButton.updateContent(
                    symbolName: symbol,
                    title: nil,
                    toolTip: L10n.string(next.microphoneMuted ? .recordUnmuteTooltip : .recordMuteTooltip)
                )
                muteButton.isActive = !next.microphoneMuted
            }

            if next.autoFollowEnabled {
                focusZoomButton.updateContent(
                    symbolName: "sparkles",
                    title: L10n.string(.recordAutoFollow),
                    toolTip: L10n.string(.recordAutoFollowTooltip)
                )
                focusZoomButton.isActive = true
                focusZoomButton.isEnabled = false
            } else {
                let shownZoom = next.isZoomedIn ? next.focusZoomScale : 1.0
                focusZoomButton.updateContent(
                    symbolName: "magnifyingglass",
                    title: String(format: "%.1f×", Double(shownZoom)),
                    toolTip: L10n.string(.recordFocusZoomTooltip)
                )
                focusZoomButton.isActive = next.isZoomedIn
                focusZoomButton.isEnabled = !next.isPaused
            }

            if next.isPaused {
                pauseButton.updateContent(
                    symbolName: "play.fill",
                    title: L10n.string(.recordResume),
                    toolTip: L10n.string(.recordResumeTooltip)
                )
                pauseButton.isActive = true
                stopRecordingDotPulse()
                recordDot.layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 0.65, blue: 0.12, alpha: 1.0).cgColor
            } else {
                pauseButton.updateContent(
                    symbolName: "pause.fill",
                    title: L10n.string(.recordPause),
                    toolTip: L10n.string(.recordPauseTooltip)
                )
                pauseButton.isActive = false
                recordDot.layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 0.25, blue: 0.22, alpha: 1.0).cgColor
                startRecordingDotPulse()
            }
        }

        needsLayout = true
    }

    func triggerStart() { callbacks.onStart() }
    func triggerTogglePause() { callbacks.onTogglePause() }
    func triggerStop() { callbacks.onStop() }
    func triggerCancel() { callbacks.onCancel() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func mouseDown(with event: NSEvent) {
        lastDragScreenLocation = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard let prev = lastDragScreenLocation else {
            lastDragScreenLocation = NSEvent.mouseLocation
            return
        }
        let curr = NSEvent.mouseLocation
        let dx = curr.x - prev.x
        let dy = curr.y - prev.y
        lastDragScreenLocation = curr
        if abs(dx) > 0.1 || abs(dy) > 0.1 {
            onDragByDelta?(dx, dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        lastDragScreenLocation = nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard state.isRecording, !state.isPaused, !state.autoFollowEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        let zoomRect = convert(focusZoomButton.bounds, from: focusZoomButton).insetBy(dx: -4, dy: -6)
        guard zoomRect.contains(point) else { return }
        let step = zoomWheelStepper.consume(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            isPrecise: event.hasPreciseScrollingDeltas,
            isMomentum: !event.momentumPhase.isEmpty,
            shouldResetPhase: event.phase == .began || event.phase == .ended || event.phase == .cancelled
        )
        if step != 0 {
            // 向上滚（step < 0）推近放大，向下滚（step > 0）拉远缩小
            callbacks.onStepFocusZoom?(step < 0 ? 0.2 : -0.2)
        }
    }

    private func buildContent() {
        let inset = Self.innerInset

        // 0. 准备态：Cap 风格目标切换胶囊（全屏 / 窗口 / 区域）
        let targetStack = NSStackView(views: [
            fullScreenTargetButton,
            makeDivider(),
            windowTargetButton,
            makeDivider(),
            regionTargetButton,
        ])
        targetStack.orientation = .horizontal
        targetStack.alignment = .centerY
        targetStack.spacing = 2
        targetStack.translatesAutoresizingMaskIntoConstraints = false

        let targetHost = NSView()
        targetHost.addSubview(targetStack)
        NSLayoutConstraint.activate([
            targetStack.leadingAnchor.constraint(equalTo: targetHost.leadingAnchor, constant: inset),
            targetStack.trailingAnchor.constraint(equalTo: targetHost.trailingAnchor, constant: -inset),
            targetStack.topAnchor.constraint(equalTo: targetHost.topAnchor, constant: inset),
            targetStack.bottomAnchor.constraint(equalTo: targetHost.bottomAnchor, constant: -inset),
        ])
        readyTargetCapsule.contentView = targetHost
        readyTargetCapsule.translatesAutoresizingMaskIntoConstraints = false
        readyTargetCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 1. 准备态：智能跟拍 + 3秒倒计时 + 系统声 + 麦克风 + 设备下拉
        let audioStack = NSStackView(views: [
            autoFollowButton,
            makeDivider(),
            countdownButton,
            makeDivider(),
            systemAudioButton,
            makeDivider(),
            readyMicButton,
            makeDivider(),
            deviceMenuButton,
        ])
        audioStack.orientation = .horizontal
        audioStack.alignment = .centerY
        audioStack.spacing = 2
        audioStack.translatesAutoresizingMaskIntoConstraints = false

        let audioHost = NSView()
        audioHost.addSubview(audioStack)
        NSLayoutConstraint.activate([
            audioStack.leadingAnchor.constraint(equalTo: audioHost.leadingAnchor, constant: inset),
            audioStack.trailingAnchor.constraint(equalTo: audioHost.trailingAnchor, constant: -inset),
            audioStack.topAnchor.constraint(equalTo: audioHost.topAnchor, constant: inset),
            audioStack.bottomAnchor.constraint(equalTo: audioHost.bottomAnchor, constant: -inset),
        ])
        readyAudioCapsule.contentView = audioHost
        readyAudioCapsule.translatesAutoresizingMaskIntoConstraints = false
        readyAudioCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 2. 准备态：开始录制主按钮
        let startHost = NSView()
        startHost.addSubview(startButton)
        NSLayoutConstraint.activate([
            startButton.leadingAnchor.constraint(equalTo: startHost.leadingAnchor, constant: inset),
            startButton.trailingAnchor.constraint(equalTo: startHost.trailingAnchor, constant: -inset),
            startButton.topAnchor.constraint(equalTo: startHost.topAnchor, constant: inset),
            startButton.bottomAnchor.constraint(equalTo: startHost.bottomAnchor, constant: -inset),
        ])
        startCapsule.contentView = startHost
        startCapsule.translatesAutoresizingMaskIntoConstraints = false
        startCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 3. 录制态：拖拽抓手 + 指示点 + 计时器 + 可选静音键 + 跟拍/放大状态
        let gripConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        dragGripIcon.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?
            .withSymbolConfiguration(gripConfig)
        dragGripIcon.contentTintColor = NSColor.white.withAlphaComponent(0.38)
        dragGripIcon.toolTip = L10n.string(.recordDragBarTooltip)
        dragGripIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dragGripIcon.widthAnchor.constraint(equalToConstant: 12),
            dragGripIcon.heightAnchor.constraint(equalToConstant: 14),
        ])

        recordDot.wantsLayer = true
        recordDot.layer?.cornerRadius = 4.5
        recordDot.layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 0.25, blue: 0.22, alpha: 1.0).cgColor
        recordDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            recordDot.widthAnchor.constraint(equalToConstant: 9),
            recordDot.heightAnchor.constraint(equalToConstant: 9),
        ])

        timerLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        timerLabel.textColor = LiquidGlassPalette.primaryForeground
        timerLabel.translatesAutoresizingMaskIntoConstraints = false

        let statusStack = NSStackView(views: [dragGripIcon, recordDot, timerLabel, muteButton, focusZoomButton])
        statusStack.orientation = .horizontal
        statusStack.alignment = .centerY
        statusStack.spacing = 6
        statusStack.translatesAutoresizingMaskIntoConstraints = false

        let statusHost = NSView()
        statusHost.addSubview(statusStack)
        NSLayoutConstraint.activate([
            statusStack.leadingAnchor.constraint(equalTo: statusHost.leadingAnchor, constant: 10),
            statusStack.trailingAnchor.constraint(equalTo: statusHost.trailingAnchor, constant: -8),
            statusStack.topAnchor.constraint(equalTo: statusHost.topAnchor, constant: inset),
            statusStack.bottomAnchor.constraint(equalTo: statusHost.bottomAnchor, constant: -inset),
        ])
        statusCapsule.contentView = statusHost
        statusCapsule.translatesAutoresizingMaskIntoConstraints = false
        statusCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 4. 录制态：一键重录 + 暂停/继续 + 停止保存
        let liveStack = NSStackView(views: [restartButton, makeDivider(), pauseButton, makeDivider(), stopButton])
        liveStack.orientation = .horizontal
        liveStack.alignment = .centerY
        liveStack.spacing = 3
        liveStack.translatesAutoresizingMaskIntoConstraints = false

        let liveHost = NSView()
        liveHost.addSubview(liveStack)
        NSLayoutConstraint.activate([
            liveStack.leadingAnchor.constraint(equalTo: liveHost.leadingAnchor, constant: inset),
            liveStack.trailingAnchor.constraint(equalTo: liveHost.trailingAnchor, constant: -inset),
            liveStack.topAnchor.constraint(equalTo: liveHost.topAnchor, constant: inset),
            liveStack.bottomAnchor.constraint(equalTo: liveHost.bottomAnchor, constant: -inset),
        ])
        liveActionsCapsule.contentView = liveHost
        liveActionsCapsule.translatesAutoresizingMaskIntoConstraints = false
        liveActionsCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 5. 通用关闭/取消球
        let closeButton = LiquidGlassButton(
            symbolName: "xmark",
            title: nil,
            toolTip: L10n.string(.toolbarCancelTooltip),
            isPrimary: false,
            isDestructive: true,
            height: Self.pillHeight,
            usesSharedSlider: false,
            target: self,
            action: #selector(handleCancel)
        )
        closeCapsule.contentView = closeButton
        closeCapsule.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            closeCapsule.widthAnchor.constraint(equalToConstant: Self.pillHeight),
            closeCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight),
        ])

        groupStack.orientation = .horizontal
        groupStack.alignment = .centerY
        groupStack.spacing = 7
        groupStack.addArrangedSubview(readyTargetCapsule)
        groupStack.addArrangedSubview(readyAudioCapsule)
        groupStack.addArrangedSubview(startCapsule)
        groupStack.addArrangedSubview(statusCapsule)
        groupStack.addArrangedSubview(liveActionsCapsule)
        groupStack.addArrangedSubview(closeCapsule)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let container = NSGlassEffectContainerView()
            container.spacing = 0
            container.contentView = groupStack
            attachRoot(container)
            return
        }
        #endif
        attachRoot(groupStack)
    }

    private func makeDivider() -> NSView {
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.20).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 16),
        ])
        return divider
    }

    private func attachRoot(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func startRecordingDotPulse() {
        guard let layer = recordDot.layer, layer.animation(forKey: "record.pulse") == nil else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.28
        anim.duration = 0.75
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "record.pulse")
    }

    private func stopRecordingDotPulse() {
        recordDot.layer?.removeAnimation(forKey: "record.pulse")
        recordDot.layer?.opacity = 1.0
    }

    private static func compactDeviceTitle(_ rawName: String?) -> String? {
        guard let raw = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.count <= 14 {
            return raw
        }
        return String(raw.prefix(13)) + "…"
    }

    @objc private func handleSelectFullScreenTarget() { callbacks.onSelectTargetKind?(.fullScreen) }
    @objc private func handleSelectWindowTarget() { callbacks.onSelectTargetKind?(.window) }
    @objc private func handleSelectRegionTarget() { callbacks.onSelectTargetKind?(.region) }
    @objc private func handleToggleAutoFollow() { callbacks.onToggleAutoFollow?() }
    @objc private func handleToggleCountdown() { callbacks.onToggleCountdown?() }
    @objc private func handleToggleSystemAudio() { callbacks.onToggleSystemAudio() }
    @objc private func handleToggleMic() { callbacks.onToggleMicrophone() }
    @objc private func handleStart() { callbacks.onStart() }
    @objc private func handleRestart() { callbacks.onRestart?() }
    @objc private func handleTogglePause() { callbacks.onTogglePause() }
    @objc private func handleStop() { callbacks.onStop() }
    @objc private func handleToggleMute() { callbacks.onToggleMute() }
    @objc private func handleToggleFocusZoom() { callbacks.onToggleFocusZoom?() }
    @objc private func handleCancel() { callbacks.onCancel() }

    @objc private func handleOpenDeviceMenu() {
        let menu = NSMenu()

        let offItem = NSMenuItem(
            title: L10n.string(.recordMicOff),
            action: #selector(handleMenuDisableMic),
            keyEquivalent: ""
        )
        offItem.target = self
        offItem.state = state.microphoneEnabled ? .off : .on
        menu.addItem(offItem)
        menu.addItem(.separator())

        let devices = callbacks.onAvailableDevices()
        let defaultName = devices.first(where: { $0.isDefault })?.name ?? L10n.string(.recordMicSystemDefaultFallback)
        let systemItem = NSMenuItem(
            title: L10n.format(.recordMicSystemDefault, defaultName),
            action: #selector(handleMenuSelectSystemDefault),
            keyEquivalent: ""
        )
        systemItem.target = self
        systemItem.state = (state.microphoneEnabled && state.selectedDeviceID == nil) ? .on : .off
        menu.addItem(systemItem)

        if !devices.isEmpty {
            menu.addItem(.separator())
            for device in devices {
                let item = NSMenuItem(
                    title: device.name,
                    action: #selector(handleMenuSelectDevice(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = device.id
                item.state = (state.microphoneEnabled && state.selectedDeviceID == device.id) ? .on : .off
                menu.addItem(item)
            }
        }

        let origin = NSPoint(x: 0, y: deviceMenuButton.bounds.maxY + 6)
        menu.popUp(positioning: nil, at: origin, in: deviceMenuButton)
    }

    @objc private func handleMenuDisableMic() {
        if state.microphoneEnabled {
            callbacks.onToggleMicrophone()
        }
    }

    @objc private func handleMenuSelectSystemDefault() {
        callbacks.onSelectMicrophoneDevice(nil)
    }

    @objc private func handleMenuSelectDevice(_ sender: NSMenuItem) {
        guard let deviceID = sender.representedObject as? String else { return }
        callbacks.onSelectMicrophoneDevice(deviceID)
    }
}
