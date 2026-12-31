import AppKit
import QuartzCore

/// 液态玻璃胶囊内的无框按钮：归零 alignmentRectInsets 消除系统默认上下偏移，
/// 保证四边严格对称。
@MainActor
public final class LiquidGlassButton: NSButton {
    public var onHoverChanged: ((_ button: LiquidGlassButton, _ hovered: Bool) -> Void)?
    public var onPressChanged: ((_ button: LiquidGlassButton, _ pressed: Bool) -> Void)?

    public var isActive: Bool = false {
        didSet {
            guard isActive != oldValue else { return }
            updateVisualState(animated: true)
        }
    }

    public override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled {
                isHovered = false
                isPressed = false
            }
            alphaValue = isEnabled ? 1.0 : 0.36
            updateVisualState(animated: false)
        }
    }

    private let isPrimary: Bool
    private let isDestructive: Bool
    private let buttonHeight: CGFloat
    private let horizontalPadding: CGFloat
    private let usesSharedSlider: Bool
    private let usesExternalActiveIndicator: Bool

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?
    private var lastAppliedTitle: String?
    private var lastAppliedForeground: NSColor?

    public init(
        symbolName: String,
        title: String? = nil,
        toolTip: String,
        isPrimary: Bool = false,
        isDestructive: Bool = false,
        height: CGFloat = 30,
        horizontalPadding: CGFloat = 12,
        usesSharedSlider: Bool = false,
        usesExternalActiveIndicator: Bool = false,
        target: AnyObject?,
        action: Selector
    ) {
        self.isPrimary = isPrimary
        self.isDestructive = isDestructive
        self.buttonHeight = height
        self.horizontalPadding = horizontalPadding
        self.usesSharedSlider = usesSharedSlider
        self.usesExternalActiveIndicator = usesExternalActiveIndicator
        super.init(frame: .zero)

        self.target = target
        self.action = action
        self.toolTip = toolTip
        self.isBordered = false
        self.wantsLayer = true
        self.focusRingType = .none
        self.layer?.cornerRadius = height / 2
        self.layer?.masksToBounds = true

        let symbolPointSize: CGFloat = height <= 27 ? 12.5 : 13.5
        let fontSize: CGFloat = height <= 27 ? 12.0 : 12.5
        self.image = Self.makeSymbolImage(symbolName: symbolName, pointSize: symbolPointSize, accessibilityDescription: toolTip)
        self.imagePosition = (title == nil) ? .imageOnly : .imageLeading
        self.imageHugsTitle = true
        self.font = NSFont.systemFont(ofSize: fontSize, weight: isPrimary ? .semibold : .medium)
        self.title = title ?? ""

        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
        if title == nil {
            widthAnchor.constraint(equalToConstant: height).isActive = true
        }

        updateVisualState(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 动态更新图标、标题与悬停提示（用于自动滚动 / 暂停等状态切换按钮）。
    public func updateContent(symbolName: String, title: String?, toolTip: String) {
        let symbolPointSize: CGFloat = buttonHeight <= 27 ? 12.5 : 13.5
        self.image = Self.makeSymbolImage(symbolName: symbolName, pointSize: symbolPointSize, accessibilityDescription: toolTip)
        self.title = title ?? ""
        self.lastAppliedTitle = nil
        self.imagePosition = (title == nil) ? .imageOnly : .imageLeading
        self.toolTip = toolTip
        updateVisualState(animated: false)
        invalidateIntrinsicContentSize()
    }

    /// 归零默认 alignmentRectInsets，彻底解决 NSButton 上下间距不对称
    public override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsetsZero
    }

    /// 允许未激活悬浮窗（如桌面贴图外部工具栏）首击直接响应，无需先点一次激活
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        if title.isEmpty {
            return NSSize(width: buttonHeight, height: buttonHeight)
        }
        return NSSize(width: ceil(base.width) + horizontalPadding * 2, height: buttonHeight)
    }

    public override func layout() {
        super.layout()
        let radius = bounds.height / 2
        if let layer, abs(layer.cornerRadius - radius) > 0.01 {
            layer.cornerRadius = radius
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
        if NSCursor.current != .arrow {
            NSCursor.arrow.set()
        }
        guard isEnabled else { return }
        isHovered = true
        updateVisualState(animated: true)
        onHoverChanged?(self, true)
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateVisualState(animated: true)
        onHoverChanged?(self, false)
    }

    public override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        updateVisualState(animated: true)
        onPressChanged?(self, true)
        super.mouseDown(with: event)
        isPressed = false
        updateVisualState(animated: true)
        onPressChanged?(self, false)
    }

    private func updateVisualState(animated: Bool) {
        let fg = (isPrimary || isHovered || isActive)
            ? LiquidGlassPalette.primaryForeground
            : LiquidGlassPalette.secondaryForeground
        let foregroundChanged = (lastAppliedForeground != fg)
        if foregroundChanged {
            contentTintColor = fg
        }

        if !title.isEmpty {
            if lastAppliedTitle != title || foregroundChanged {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font ?? NSFont.systemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: fg,
                ]
                attributedTitle = NSAttributedString(string: title, attributes: attributes)
                lastAppliedTitle = title
            }
        } else {
            lastAppliedTitle = nil
        }
        lastAppliedForeground = fg

        let showSelfActiveFill = isActive && !usesExternalActiveIndicator
        let targetBorderWidth: CGFloat = showSelfActiveFill ? 0.75 : 0
        let targetBorderColor: CGColor = showSelfActiveFill
            ? NSColor.white.withAlphaComponent(0.30).cgColor
            : NSColor.clear.cgColor
        if let layer {
            if abs(layer.borderWidth - targetBorderWidth) > 0.01 {
                layer.borderWidth = targetBorderWidth
            }
            layer.borderColor = targetBorderColor
        }

        let targetColor: CGColor
        if usesSharedSlider {
            targetColor = showSelfActiveFill
                ? NSColor.white.withAlphaComponent(0.22).cgColor
                : NSColor.clear.cgColor
        } else if isDestructive {
            let redAlpha: CGFloat = isPressed ? 0.90 : (isHovered ? 0.78 : 0.0)
            targetColor = NSColor(srgbRed: 1.0, green: 0.24, blue: 0.22, alpha: redAlpha).cgColor
        } else {
            let fillAlpha: CGFloat = isPressed ? 0.24 : (showSelfActiveFill ? 0.22 : (isHovered ? 0.13 : 0.0))
            targetColor = NSColor.white.withAlphaComponent(fillAlpha).cgColor
        }

        guard animated, let layer else {
            layer?.backgroundColor = targetColor
            return
        }

        let duration: CFTimeInterval = isPressed ? 0.10 : (isHovered ? 0.26 : 0.24)
        let fromColor = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? NSColor.clear.cgColor
        let anim = CABasicAnimation(keyPath: "backgroundColor")
        anim.fromValue = fromColor
        anim.toValue = targetColor
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = targetColor
        CATransaction.commit()

        layer.add(anim, forKey: "liquid.backgroundColor")
    }

    /// 构造按钮图标：macOS 27 的 SF Symbol `magnifyingglass` 在 1x 外接屏栅格化时会被横向压扁（镜圈 12×9px，W/H≈1.33），
    /// 此处改用纯矢量 1:1 模板图像，保证在 1x / 2x / 3x 任意屏幕下镜圈均为严格正圆且线宽与周边 SF Symbols 一致。
    static func makeSymbolImage(
        symbolName: String,
        pointSize: CGFloat,
        accessibilityDescription: String?
    ) -> NSImage? {
        if symbolName == "magnifyingglass" || symbolName == "plus.magnifyingglass" {
            return makeMagnifierTemplateImage(pointSize: pointSize, accessibilityDescription: accessibilityDescription)
        }
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        return NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(symbolConfig)
    }

    private static func makeMagnifierTemplateImage(
        pointSize: CGFloat,
        accessibilityDescription: String?
    ) -> NSImage {
        let side: CGFloat = (pointSize <= 12.6) ? 15.0 : 16.0
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            let scale = side / 15.0
            let strokeW: CGFloat = 1.45 * scale
            let lensRadius: CGFloat = 4.35 * scale
            let center = CGPoint(x: 6.35 * scale, y: 6.35 * scale)
            let diag: CGFloat = 0.70710678
            let handleStart = CGPoint(x: center.x + lensRadius * diag, y: center.y + lensRadius * diag)
            let handleEnd = CGPoint(x: 13.05 * scale, y: 13.05 * scale)

            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            ctx.setLineWidth(strokeW)
            ctx.strokeEllipse(in: CGRect(
                x: center.x - lensRadius,
                y: center.y - lensRadius,
                width: lensRadius * 2,
                height: lensRadius * 2
            ))

            ctx.setLineWidth(strokeW * 1.12)
            ctx.move(to: handleStart)
            ctx.addLine(to: handleEnd)
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}
