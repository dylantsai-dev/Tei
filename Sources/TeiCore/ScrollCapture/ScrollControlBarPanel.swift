import AppKit

/// 长截屏底部悬浮液态玻璃操作栏：( ▶ 自动滚动 / ⏸ 暂停 )   [ 📌 贴图  ⧉ 复制 ]   ( ✕ )。
/// 按钮支持 acceptsFirstMouse，用户在其他应用滚动完即可首击直接触发，无需先激活窗口。
@MainActor
public final class ScrollControlBarPanel: NSPanel {
    public struct Callbacks {
        public let onToggleAutoScroll: () -> Void
        public let onPin: () -> Void
        public let onCopy: () -> Void
        public let onCancel: () -> Void
    }

    private static let pillHeight: CGFloat = 38
    private static let innerInset: CGFloat = 4
    private static let innerButtonHeight: CGFloat = 30
    private static let gapFromRegion: CGFloat = 14
    private static let screenMargin: CGFloat = 12
    private static let shadowPadding: CGFloat = 12

    private let captureRect: CGRect
    private let screenFrame: CGRect
    private let controlView: ScrollControlBarView

    public init(captureRectInScreen: CGRect, screenFrame: CGRect, callbacks: Callbacks) {
        self.captureRect = captureRectInScreen
        self.screenFrame = screenFrame
        self.controlView = ScrollControlBarView(callbacks: callbacks)

        let initialSize = controlView.preferredSize
        let visibleRect = Self.computeFrame(
            size: initialSize,
            captureRect: captureRectInScreen,
            screenFrame: screenFrame
        )
        let panelRect = GlassPanelContainerView.expandedFrame(
            for: visibleRect,
            shadowPadding: Self.shadowPadding
        )
        super.init(
            contentRect: panelRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)

        let container = GlassPanelContainerView(
            frame: CGRect(origin: .zero, size: panelRect.size),
            surfaceView: controlView,
            shadowPadding: Self.shadowPadding
        )
        container.autoresizingMask = [.width, .height]
        contentView = container
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public func setAutoScrolling(_ active: Bool) {
        controlView.setAutoScrolling(active)
        let nextSize = controlView.preferredSize
        let visibleFrame = Self.computeFrame(
            size: nextSize,
            captureRect: captureRect,
            screenFrame: screenFrame
        )
        let nextFrame = GlassPanelContainerView.expandedFrame(
            for: visibleFrame,
            shadowPadding: Self.shadowPadding
        )
        setFrame(nextFrame, display: true, animate: false)
    }

    public override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            controlView.triggerCancel()
        case 36, 76: // Return / Enter
            controlView.triggerCopy()
        case 49: // Space
            controlView.triggerToggleAutoScroll()
        default:
            if event.charactersIgnoringModifiers?.lowercased() == "p" {
                controlView.triggerPin()
            } else {
                super.keyDown(with: event)
            }
        }
    }

    private static func computeFrame(
        size: CGSize,
        captureRect: CGRect,
        screenFrame: CGRect
    ) -> CGRect {
        let y: CGFloat
        if captureRect.minY - gapFromRegion - size.height >= screenFrame.minY + screenMargin {
            y = captureRect.minY - gapFromRegion - size.height
        } else if captureRect.maxY + gapFromRegion + size.height <= screenFrame.maxY - screenMargin {
            y = captureRect.maxY + gapFromRegion
        } else {
            y = screenFrame.minY + screenMargin
        }

        let idealX = captureRect.midX - size.width / 2
        let minX = screenFrame.minX + screenMargin
        let maxX = max(minX, screenFrame.maxX - size.width - screenMargin)
        let x = min(max(idealX, minX), maxX)
        return CGRect(x: round(x), y: round(y), width: ceil(size.width), height: ceil(size.height))
    }
}

@MainActor
private final class ScrollControlBarView: NSView {
    private static let pillHeight: CGFloat = 38
    private static let innerInset: CGFloat = 4
    private static let innerButtonHeight: CGFloat = 30

    private let callbacks: ScrollControlBarPanel.Callbacks
    private let groupStack = NSStackView()
    private let autoScrollButton: LiquidGlassButton
    private let actionsContentHost = NSView()
    private let sliderLensView = SliderLensView()
    private var actionButtons: [LiquidGlassButton] = []
    private var springDriver: SpringFrameDriver?
    private weak var hoveredActionButton: LiquidGlassButton?
    private var trackingAreaRef: NSTrackingArea?

    init(callbacks: ScrollControlBarPanel.Callbacks) {
        self.callbacks = callbacks
        self.autoScrollButton = LiquidGlassButton(
            symbolName: "play.fill",
            title: L10n.string(.scrollAutoStart),
            toolTip: L10n.string(.scrollAutoStartTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            horizontalPadding: 12,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleToggleAutoScroll)
        )
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        autoScrollButton.target = self
        buildContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var preferredSize: CGSize {
        layoutSubtreeIfNeeded()
        let content = groupStack.fittingSize
        return CGSize(width: ceil(content.width), height: Self.pillHeight)
    }

    func setAutoScrolling(_ active: Bool) {
        autoScrollButton.updateContent(
            symbolName: active ? "pause.fill" : "play.fill",
            title: L10n.string(active ? .scrollAutoPause : .scrollAutoStart),
            toolTip: L10n.string(active ? .scrollAutoPauseTooltip : .scrollAutoStartTooltip)
        )
        needsLayout = true
    }

    func triggerToggleAutoScroll() { callbacks.onToggleAutoScroll() }
    func triggerPin() { callbacks.onPin() }
    func triggerCopy() { callbacks.onCopy() }
    func triggerCancel() { callbacks.onCancel() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            springDriver?.stop()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        if NSCursor.current != .arrow {
            NSCursor.arrow.set()
        }
        syncHover(from: event)
    }

    override func mouseMoved(with event: NSEvent) {
        if NSCursor.current != .arrow {
            NSCursor.arrow.set()
        }
        syncHover(from: event)
    }

    override func mouseExited(with event: NSEvent) {
        clearHover()
    }

    private func buildContent() {
        // 胶囊 0：可选自动滚动开关
        let autoCapsule = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true
        )
        let autoHost = NSView()
        autoHost.addSubview(autoScrollButton)
        let inset = Self.innerInset
        NSLayoutConstraint.activate([
            autoScrollButton.leadingAnchor.constraint(equalTo: autoHost.leadingAnchor, constant: inset),
            autoScrollButton.trailingAnchor.constraint(equalTo: autoHost.trailingAnchor, constant: -inset),
            autoScrollButton.topAnchor.constraint(equalTo: autoHost.topAnchor, constant: inset),
            autoScrollButton.bottomAnchor.constraint(equalTo: autoHost.bottomAnchor, constant: -inset),
        ])
        autoCapsule.contentView = autoHost
        autoCapsule.translatesAutoresizingMaskIntoConstraints = false
        autoCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 胶囊 1：完成动作组 [ 贴图 | 复制 ]
        let actionsCapsule = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true
        )
        actionButtons = [
            LiquidGlassButton(
                symbolName: "pin",
                title: L10n.string(.toolbarPin),
                toolTip: L10n.string(.toolbarPinTooltip),
                isPrimary: false,
                height: Self.innerButtonHeight,
                horizontalPadding: 12,
                usesSharedSlider: true,
                target: self,
                action: #selector(handlePin)
            ),
            LiquidGlassButton(
                symbolName: "doc.on.doc",
                title: L10n.string(.toolbarCopy),
                toolTip: L10n.string(.toolbarCopyTooltip),
                isPrimary: true,
                height: Self.innerButtonHeight,
                horizontalPadding: 12,
                usesSharedSlider: true,
                target: self,
                action: #selector(handleCopy)
            ),
        ]
        actionButtons.forEach { bindSlider(to: $0) }

        let actionsStack = NSStackView(views: actionButtons)
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 2
        actionsStack.translatesAutoresizingMaskIntoConstraints = false

        actionsContentHost.wantsLayer = true
        actionsContentHost.addSubview(sliderLensView)
        actionsContentHost.addSubview(actionsStack)
        NSLayoutConstraint.activate([
            actionsStack.leadingAnchor.constraint(equalTo: actionsContentHost.leadingAnchor, constant: inset),
            actionsStack.trailingAnchor.constraint(equalTo: actionsContentHost.trailingAnchor, constant: -inset),
            actionsStack.topAnchor.constraint(equalTo: actionsContentHost.topAnchor, constant: inset),
            actionsStack.bottomAnchor.constraint(equalTo: actionsContentHost.bottomAnchor, constant: -inset),
        ])
        actionsCapsule.contentView = actionsContentHost
        actionsCapsule.translatesAutoresizingMaskIntoConstraints = false
        actionsCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 胶囊 2：纯净无色液态玻璃关闭球
        let closeCapsule = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true,
            tintColor: nil
        )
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
        groupStack.spacing = 8
        groupStack.addArrangedSubview(autoCapsule)
        groupStack.addArrangedSubview(actionsCapsule)
        groupStack.addArrangedSubview(closeCapsule)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let container = NSGlassEffectContainerView()
            container.spacing = 0
            container.contentView = groupStack
            attachRoot(container)
        } else {
            attachRoot(groupStack)
        }
        #else
        attachRoot(groupStack)
        #endif

        springDriver = SpringFrameDriver(hostView: self)
        springDriver?.stiffness = 380
        springDriver?.damping = 26
    }

    private func bindSlider(to button: LiquidGlassButton) {
        button.onHoverChanged = { [weak self] target, hovered in
            guard let self else { return }
            if hovered {
                self.activateHover(on: target)
            } else if self.hoveredActionButton === target {
                self.clearHoverIfOutside()
            }
        }
        button.onPressChanged = { [weak self] target, pressed in
            guard let self, self.hoveredActionButton === target else { return }
            self.sliderLensView.setPressed(pressed)
        }
    }

    private func syncHover(from event: NSEvent) {
        let pt = actionsContentHost.convert(event.locationInWindow, from: nil)
        guard actionsContentHost.bounds.contains(pt) else {
            clearHover()
            return
        }
        for button in actionButtons {
            let rect = actionsContentHost.convert(button.bounds, from: button)
            if rect.contains(pt) {
                activateHover(on: button)
                return
            }
        }
    }

    private func clearHoverIfOutside() {
        guard let window else { clearHover(); return }
        let pt = actionsContentHost.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if !actionsContentHost.bounds.contains(pt) {
            clearHover()
        }
    }

    private func activateHover(on target: LiquidGlassButton) {
        guard hoveredActionButton !== target else { return }
        let shouldSlide = hoveredActionButton != nil || sliderLensView.isVisuallyVisible
        hoveredActionButton = target
        let targetFrame = actionsContentHost.convert(target.bounds, from: target)
        let redraw: (CGRect) -> Void = { [weak self] _ in self?.sliderLensView.needsDisplay = true }
        if shouldSlide {
            springDriver?.animate(sliderLensView, to: targetFrame, onFrameApplied: redraw)
        } else {
            springDriver?.snap(sliderLensView, to: targetFrame, onFrameApplied: redraw)
        }
        sliderLensView.setVisible(true, animated: true)
    }

    private func clearHover() {
        guard hoveredActionButton != nil else { return }
        hoveredActionButton = nil
        sliderLensView.setVisible(false, animated: true)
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

    @objc private func handleToggleAutoScroll() { callbacks.onToggleAutoScroll() }
    @objc private func handlePin() { callbacks.onPin() }
    @objc private func handleCopy() { callbacks.onCopy() }
    @objc private func handleCancel() { callbacks.onCancel() }
}
