import AppKit
import QuartzCore

/// 长截屏选区高亮边框悬浮窗：完全穿透鼠标与滚轮事件（ignoresMouseEvents = true），
/// 边框绘制在选区外缘，绝不遮挡或侵入被截取内容 1px。
@MainActor
public final class ScrollRegionFramePanel: NSPanel {
    private static let outerPadding: CGFloat = 6
    private let frameView = ScrollRegionBorderView()

    public init(captureRectInScreen: CGRect, cornerRadius: CGFloat = 0) {
        let expanded = captureRectInScreen.insetBy(dx: -Self.outerPadding, dy: -Self.outerPadding)
        super.init(
            contentRect: expanded,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        frameView.frame = CGRect(origin: .zero, size: expanded.size)
        frameView.autoresizingMask = [.width, .height]
        frameView.outerPadding = Self.outerPadding
        frameView.cornerRadius = cornerRadius
        contentView = frameView
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func setAutoScrolling(_ active: Bool) {
        frameView.setAutoScrolling(active)
    }

    public func pulseStitchFeedback() {
        frameView.pulseStitchFeedback()
    }
}

@MainActor
private final class ScrollRegionBorderView: NSView {
    var outerPadding: CGFloat = 6
    var cornerRadius: CGFloat = 0

    private let borderLayer = CAShapeLayer()
    private var isAutoScrolling = false
    private var lastLaidOutBounds: CGRect = .zero
    private var lastLaidOutOuterPadding: CGFloat = -1
    private var lastLaidOutCornerRadius: CGFloat = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 2.0
        borderLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        borderLayer.shadowColor = NSColor(srgbRed: 0.35, green: 0.78, blue: 1.0, alpha: 1.0).cgColor
        borderLayer.shadowRadius = 4.0
        borderLayer.shadowOffset = .zero
        borderLayer.shadowOpacity = 0.65
        layer?.addSublayer(borderLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard bounds != lastLaidOutBounds
            || outerPadding != lastLaidOutOuterPadding
            || cornerRadius != lastLaidOutCornerRadius
        else {
            return
        }
        lastLaidOutBounds = bounds
        lastLaidOutOuterPadding = outerPadding
        lastLaidOutCornerRadius = cornerRadius

        borderLayer.frame = bounds
        // 描边中心放在选区外 1.5pt 处，保证内侧像素 100% 干净不被边框侵入
        let inset = max(1.0, outerPadding - 1.5)
        let strokeRect = bounds.insetBy(dx: inset, dy: inset)
        let r = cornerRadius > 0 ? cornerRadius + 1.5 : 3.0
        let path = CGPath(roundedRect: strokeRect, cornerWidth: r, cornerHeight: r, transform: nil)
        borderLayer.path = path
        borderLayer.shadowPath = path.copy(
            strokingWithWidth: borderLayer.lineWidth,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 10
        )
    }

    func setAutoScrolling(_ active: Bool) {
        guard isAutoScrolling != active else { return }
        isAutoScrolling = active

        if active {
            let cyan = NSColor(srgbRed: 0.36, green: 0.84, blue: 1.0, alpha: 0.96).cgColor
            borderLayer.strokeColor = cyan
            borderLayer.shadowColor = cyan

            let pulse = CABasicAnimation(keyPath: "shadowOpacity")
            pulse.fromValue = 0.45
            pulse.toValue = 0.95
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            borderLayer.add(pulse, forKey: "autoscroll.pulse")
        } else {
            borderLayer.removeAnimation(forKey: "autoscroll.pulse")
            borderLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
            borderLayer.shadowColor = NSColor(srgbRed: 0.35, green: 0.78, blue: 1.0, alpha: 1.0).cgColor
            borderLayer.shadowOpacity = 0.65
        }
    }

    func pulseStitchFeedback() {
        guard !isAutoScrolling else { return }
        let anim = CABasicAnimation(keyPath: "shadowOpacity")
        anim.fromValue = 0.95
        anim.toValue = 0.55
        anim.duration = 0.28
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        borderLayer.add(anim, forKey: "stitch.pulse")
    }
}
