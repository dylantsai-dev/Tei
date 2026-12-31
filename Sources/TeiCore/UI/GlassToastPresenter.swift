import AppKit

/// 非阻塞的液态玻璃轻提示胶囊，透明浮窗合成真正 WindowServer 玻璃折射，用完自动销毁；
/// 传入 `onClick` 时自动变为可点击直达胶囊（悬停自动暂停倒计时，单击触发回调如打开 Finder 定位视频）。
@MainActor
public final class GlassToastPresenter {
    private static let shadowPadding: CGFloat = 12

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var currentDuration: TimeInterval = 1.25
    private var progressLabel: NSTextField?
    private var progressFillLayer: CALayer?
    private var progressTrackView: NSView?

    public init() {}

    public func show(
        symbolName: String,
        message: String,
        on screen: NSScreen? = nil,
        duration: TimeInterval = 1.25,
        onClick: (() -> Void)? = nil
    ) {
        dismissImmediately()

        let targetScreen = screen ?? NSScreen.screenUnderMouse() ?? NSScreen.main
        guard let targetScreen else { return }

        let isClickable = (onClick != nil)
        currentDuration = duration

        let toastContent = makeToastContent(
            symbolName: symbolName,
            message: message,
            showsActionChevron: isClickable
        )
        let glass = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: isClickable
        )
        glass.contentView = toastContent
        glass.translatesAutoresizingMaskIntoConstraints = false

        let fitting = toastContent.fittingSize
        let pillSize = CGSize(width: max(124, ceil(fitting.width) + 4), height: 36)
        let pad = Self.shadowPadding
        let panelSize = CGSize(width: pillSize.width + pad * 2, height: pillSize.height + pad * 2)

        let origin = CGPoint(
            x: targetScreen.visibleFrame.midX - panelSize.width / 2,
            y: targetScreen.visibleFrame.maxY - panelSize.height - 14
        )

        let panel = NSPanel(
            contentRect: CGRect(origin: origin, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = !isClickable
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.alphaValue = 0

        let root: NSView
        if let onClick {
            let interactiveRoot = ClickableToastRootView(
                frame: CGRect(origin: .zero, size: panelSize),
                hitInset: pad,
                onHoverChanged: { [weak self] hovered in
                    guard let self else { return }
                    if hovered {
                        self.dismissTask?.cancel()
                        self.dismissTask = nil
                    } else {
                        self.scheduleDismiss(after: 1.2)
                    }
                },
                onClick: { [weak self] in
                    self?.dismissImmediately()
                    onClick()
                }
            )
            root = interactiveRoot
        } else {
            root = NSView(frame: CGRect(origin: .zero, size: panelSize))
        }

        root.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            glass.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -pad),
            glass.topAnchor.constraint(equalTo: root.topAnchor, constant: pad),
            glass.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -pad),
        ])
        panel.contentView = root
        self.panel = panel

        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            panel.animator().alphaValue = 1
        }

        scheduleDismiss(after: duration)
    }

    /// 持续展示/原地刷新液态玻璃进度胶囊（用于「事后诸葛亮」1–2 秒硬件精修进度，零闪烁不重建窗口）。
    public func showProgress(
        symbolName: String,
        message: String,
        progress: Double,
        on screen: NSScreen? = nil
    ) {
        let clamped = min(max(progress, 0.0), 1.0)
        dismissTask?.cancel()
        dismissTask = nil

        if let label = progressLabel, let track = progressTrackView, let fill = progressFillLayer, panel != nil {
            label.stringValue = message
            let trackW = max(1.0, track.bounds.width)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.frame = CGRect(x: 0, y: 0, width: round(trackW * CGFloat(clamped)), height: track.bounds.height)
            CATransaction.commit()
            return
        }

        dismissImmediately()

        let targetScreen = screen ?? NSScreen.screenUnderMouse() ?? NSScreen.main
        guard let targetScreen else { return }

        let iconView = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = NSColor(srgbRed: 0.32, green: 0.72, blue: 1.0, alpha: 1.0)

        let label = NSTextField(labelWithString: message)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        label.textColor = LiquidGlassPalette.primaryForeground

        let track = NSView(frame: CGRect(x: 0, y: 0, width: 64, height: 4))
        track.wantsLayer = true
        track.layer?.cornerRadius = 2
        track.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        track.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            track.widthAnchor.constraint(equalToConstant: 64),
            track.heightAnchor.constraint(equalToConstant: 4),
        ])

        let fill = CALayer()
        fill.cornerRadius = 2
        fill.backgroundColor = NSColor(srgbRed: 0.25, green: 0.68, blue: 1.0, alpha: 0.96).cgColor
        fill.frame = CGRect(x: 0, y: 0, width: round(64.0 * CGFloat(clamped)), height: 4)
        track.layer?.addSublayer(fill)

        let stack = NSStackView(views: [iconView, label, track])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 16, bottom: 7, right: 16)

        let glass = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: false)
        glass.contentView = stack
        glass.translatesAutoresizingMaskIntoConstraints = false

        let fitting = stack.fittingSize
        let pillSize = CGSize(width: max(220, ceil(fitting.width) + 12), height: 36)
        let pad = Self.shadowPadding
        let panelSize = CGSize(width: pillSize.width + pad * 2, height: pillSize.height + pad * 2)

        let origin = CGPoint(
            x: targetScreen.visibleFrame.midX - panelSize.width / 2,
            y: targetScreen.visibleFrame.maxY - panelSize.height - 14
        )

        let panel = NSPanel(
            contentRect: CGRect(origin: origin, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.alphaValue = 0

        let root = NSView(frame: CGRect(origin: .zero, size: panelSize))
        root.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            glass.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -pad),
            glass.topAnchor.constraint(equalTo: root.topAnchor, constant: pad),
            glass.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -pad),
        ])
        panel.contentView = root
        self.panel = panel
        self.progressLabel = label
        self.progressTrackView = track
        self.progressFillLayer = fill

        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 1
        }
    }

    public func dismissImmediately() {
        dismissTask?.cancel()
        dismissTask = nil
        progressLabel = nil
        progressTrackView = nil
        progressFillLayer = nil
        guard let panel else { return }
        panel.orderOut(nil)
        panel.close()
        self.panel = nil
    }

    private func scheduleDismiss(after duration: TimeInterval) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.fadeOutAndDismiss()
        }
    }

    private func fadeOutAndDismiss() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.dismissImmediately()
            }
        })
    }

    private func makeToastContent(
        symbolName: String,
        message: String,
        showsActionChevron: Bool
    ) -> NSStackView {
        let iconView = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = LiquidGlassPalette.primaryForeground

        let label = NSTextField(labelWithString: message)
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = LiquidGlassPalette.primaryForeground

        var arranged: [NSView] = [iconView, label]
        if showsActionChevron {
            let chevron = NSImageView()
            let chevronCfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
                .withSymbolConfiguration(chevronCfg)
            chevron.contentTintColor = LiquidGlassPalette.secondaryForeground
            arranged.append(chevron)
        }

        let stack = NSStackView(views: arranged)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 16, bottom: 7, right: showsActionChevron ? 13 : 16)
        return stack
    }
}

@MainActor
private final class ClickableToastRootView: NSView {
    private let hitInset: CGFloat
    private let onHoverChanged: (Bool) -> Void
    private let onClick: () -> Void
    private var trackingAreaRef: NSTrackingArea?

    init(
        frame: CGRect,
        hitInset: CGFloat,
        onHoverChanged: @escaping (Bool) -> Void,
        onClick: @escaping () -> Void
    ) {
        self.hitInset = hitInset
        self.onHoverChanged = onHoverChanged
        self.onClick = onClick
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let pillRect = bounds.insetBy(dx: hitInset, dy: hitInset)
        guard pillRect.contains(point) else { return nil }
        return self
    }

    override func resetCursorRects() {
        addCursorRect(bounds.insetBy(dx: hitInset, dy: hitInset), cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds.insetBy(dx: hitInset, dy: hitInset),
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.pointingHand.set()
        onHoverChanged(true)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        onHoverChanged(false)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.insetBy(dx: hitInset, dy: hitInset).contains(pt) {
            onClick()
        }
    }
}
