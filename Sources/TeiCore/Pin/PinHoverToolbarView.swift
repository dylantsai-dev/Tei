import AppKit
import QuartzCore

/// 贴图外部悬浮的液态玻璃控制条：复制 / 外边框开关 / 半透明 / 关闭。
@MainActor
public final class PinHoverToolbarView: NSView {
    public struct Callbacks {
        public let onCopy: () -> Void
        public let onToggleBorder: () -> Void
        public let onToggleOpacity: () -> Void
        public let onClose: () -> Void
    }

    public static let preferredWidth: CGFloat = 128

    public var onHoverChanged: ((Bool) -> Void)?

    private let callbacks: Callbacks
    private let copyButton: LiquidGlassButton
    private let borderButton: LiquidGlassButton
    private let opacityButton: LiquidGlassButton
    private let closeButton: LiquidGlassButton
    private var trackingAreaRef: NSTrackingArea?
    private var isCurrentlyVisible = false

    public init(callbacks: Callbacks) {
        self.callbacks = callbacks
        self.copyButton = LiquidGlassButton(
            symbolName: "doc.on.doc",
            toolTip: L10n.string(.pinCopyTooltip),
            height: 26,
            target: nil,
            action: #selector(copyTapped)
        )
        self.borderButton = LiquidGlassButton(
            symbolName: "square",
            toolTip: L10n.string(.pinHideBorderTooltip),
            height: 26,
            target: nil,
            action: #selector(borderTapped)
        )
        self.opacityButton = LiquidGlassButton(
            symbolName: "circle.lefthalf.filled",
            toolTip: L10n.string(.pinToggleOpacityTooltip),
            height: 26,
            target: nil,
            action: #selector(opacityTapped)
        )
        self.closeButton = LiquidGlassButton(
            symbolName: "xmark",
            toolTip: L10n.string(.pinCloseTooltip),
            isDestructive: true,
            height: 26,
            target: nil,
            action: #selector(closeTapped)
        )
        super.init(frame: .zero)
        wantsLayer = true
        alphaValue = 0
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false

        copyButton.target = self
        borderButton.target = self
        opacityButton.target = self
        closeButton.target = self

        let stack = NSStackView(views: [copyButton, borderButton, opacityButton, closeButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)

        let glass = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true
        )
        glass.contentView = stack
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.heightAnchor.constraint(equalToConstant: PinLayout.toolbarHeight),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func updateBorderState(showsBorder: Bool) {
        let symbolName = showsBorder ? "square" : "square.dashed"
        let tip = L10n.string(showsBorder ? .pinHideBorderTooltip : .pinShowBorderTooltip)
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        borderButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tip)?
            .withSymbolConfiguration(config)
        borderButton.toolTip = tip
    }

    public func refreshLocalizedStrings(showsBorder: Bool) {
        copyButton.toolTip = L10n.string(.pinCopyTooltip)
        opacityButton.toolTip = L10n.string(.pinToggleOpacityTooltip)
        closeButton.toolTip = L10n.string(.pinCloseTooltip)
        updateBorderState(showsBorder: showsBorder)
    }

    public func setVisible(_ visible: Bool, fromTopEdge: Bool, animated: Bool = true) {
        guard isCurrentlyVisible != visible || !animated else { return }
        isCurrentlyVisible = visible

        if visible {
            isHidden = false
            guard animated else {
                alphaValue = 1
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
            if let layer {
                let anim = CASpringAnimation(keyPath: "transform.translation.y")
                anim.fromValue = fromTopEdge ? -5.0 : 5.0
                anim.toValue = 0.0
                anim.mass = 0.65
                anim.stiffness = 380
                anim.damping = 24
                anim.duration = anim.settlingDuration
                layer.add(anim, forKey: "pinToolbar.reveal")
            }
        } else {
            guard animated else {
                alphaValue = 0
                isHidden = true
                return
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, !self.isCurrentlyVisible else { return }
                    self.isHidden = true
                }
            })
        }
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
        onHoverChanged?(true)
    }

    public override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    @objc private func copyTapped() { callbacks.onCopy() }
    @objc private func borderTapped() { callbacks.onToggleBorder() }
    @objc private func opacityTapped() { callbacks.onToggleOpacity() }
    @objc private func closeTapped() { callbacks.onClose() }
}
