import AppKit

/// 胶囊内 120Hz 弹簧滑动的通透镜面高光层：使用 CoreGraphics 直接绘制顶部镜面渐变与亮白高光边，
/// 彻底避免 layer 背景被 AppKit 刷新清空。
@MainActor
public final class SliderLensView: NSView {
    public enum Emphasis {
        case hover
        case active
    }

    private let emphasis: Emphasis
    private var isPressed = false

    public init(frame frameRect: NSRect = .zero, emphasis: Emphasis = .hover) {
        self.emphasis = emphasis
        super.init(frame: frameRect)
        wantsLayer = true
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isOpaque: Bool { false }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    public var isVisuallyVisible: Bool {
        if let presentationOpacity = layer?.presentation()?.opacity {
            return presentationOpacity > 0.05
        }
        return alphaValue > 0.05
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 1, bounds.height > 1 else { return }

        let radius = bounds.height / 2
        let fillPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)

        let topAlpha: CGFloat
        let bottomAlpha: CGFloat
        let strokeAlpha: CGFloat
        switch emphasis {
        case .hover:
            topAlpha = isPressed ? 0.34 : 0.24
            bottomAlpha = isPressed ? 0.18 : 0.10
            strokeAlpha = isPressed ? 0.48 : 0.34
        case .active:
            topAlpha = 0.30
            bottomAlpha = 0.15
            strokeAlpha = 0.44
        }
        if let gradient = NSGradient(
            starting: NSColor.white.withAlphaComponent(topAlpha),
            ending: NSColor.white.withAlphaComponent(bottomAlpha)
        ) {
            gradient.draw(in: fillPath, angle: -90)
        }

        let strokeRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let strokeRadius = max(0, radius - 0.5)
        let strokePath = NSBezierPath(roundedRect: strokeRect, xRadius: strokeRadius, yRadius: strokeRadius)
        strokePath.lineWidth = emphasis == .active ? 0.9 : 0.75
        NSColor.white.withAlphaComponent(strokeAlpha).setStroke()
        strokePath.stroke()
    }

    public func setVisible(_ visible: Bool, animated: Bool) {
        let target: CGFloat = visible ? 1 : 0
        if visible {
            needsDisplay = true
        }
        guard animated else {
            alphaValue = target
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = visible ? 0.12 : 0.16
            animator().alphaValue = target
        }
    }

    public func setPressed(_ pressed: Bool) {
        isPressed = pressed
        needsDisplay = true
    }
}
