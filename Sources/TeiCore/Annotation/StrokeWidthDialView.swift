import AppKit

/// 批注栏里的液态玻璃画笔粗细滚轮胶囊（与圆角滚轮胶囊同源交互）：
/// 鼠标悬停后滚动滚轮即可在 1–24px 之间丝滑自定义调节粗细，单击循环切换常用预设。
@MainActor
public final class StrokeWidthDialView: NSView {
    public var onScrollAdjust: ((_ delta: CGFloat, _ isPrecise: Bool) -> Void)?
    public var onClickCycle: (() -> Void)?

    private let glassSurface: LiquidGlassSurfaceView
    private let hoverBackdrop = SliderLensView()
    private let dotGlyph = StrokeSizeDotView()
    private let valueLabel = NSTextField(labelWithString: "4px")
    private let contentHost = NSView()

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var lastDisplayedText = "4px"
    private var lastActiveColorState = false

    public init(height: CGFloat = AnnotationToolbarView.pillHeight) {
        self.glassSurface = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true
        )
        super.init(frame: .zero)

        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        toolTip = L10n.string(.annotationStrokeDialTooltip)

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        valueLabel.textColor = LiquidGlassPalette.secondaryForeground
        valueLabel.alignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.widthAnchor.constraint(equalToConstant: 32).isActive = true

        let stack = NSStackView(views: [dotGlyph, valueLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        contentHost.wantsLayer = true
        hoverBackdrop.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(hoverBackdrop)
        contentHost.addSubview(stack)

        NSLayoutConstraint.activate([
            hoverBackdrop.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor, constant: 4),
            hoverBackdrop.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor, constant: -4),
            hoverBackdrop.topAnchor.constraint(equalTo: contentHost.topAnchor, constant: 4),
            hoverBackdrop.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor, constant: -4),

            stack.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor, constant: 11),
            stack.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor, constant: -11),
            stack.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),
        ])

        glassSurface.contentView = contentHost
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)

        NSLayoutConstraint.activate([
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: height),
            widthAnchor.constraint(equalToConstant: 74),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func updateDisplay(
        width: AnnotationStrokeWidth,
        tintColor: AnnotationColor,
        usesColor: Bool
    ) {
        dotGlyph.normalizedSize = width.normalizedRatio
        dotGlyph.dotColor = usesColor ? tintColor.nsColor : LiquidGlassPalette.primaryForeground

        let nextText = "\(width.displayPixels)px"
        if nextText != lastDisplayedText {
            lastDisplayedText = nextText
            valueLabel.stringValue = nextText
        }
        updateLabelColor(active: isHovered)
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
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        if NSCursor.current != .arrow { NSCursor.arrow.set() }
        isHovered = true
        hoverBackdrop.setVisible(true, animated: true)
        updateLabelColor(active: true)
    }

    public override func mouseMoved(with event: NSEvent) {
        if NSCursor.current != .arrow { NSCursor.arrow.set() }
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        hoverBackdrop.setPressed(false)
        hoverBackdrop.setVisible(false, animated: true)
        updateLabelColor(active: false)
    }

    public override func mouseDown(with event: NSEvent) {
        hoverBackdrop.setPressed(true)
    }

    public override func mouseUp(with event: NSEvent) {
        hoverBackdrop.setPressed(false)
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClickCycle?()
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        onScrollAdjust?(delta, event.hasPreciseScrollingDeltas)
    }

    private func updateLabelColor(active: Bool) {
        guard active != lastActiveColorState else { return }
        lastActiveColorState = active
        valueLabel.textColor = active ? LiquidGlassPalette.primaryForeground : LiquidGlassPalette.secondaryForeground
    }
}

/// 随画笔粗细在 4–14pt 之间实时无级缩放的圆形预览点（自动着色，黑色/白色带柔和描边防隐身）。
@MainActor
private final class StrokeSizeDotView: NSView {
    var normalizedSize: CGFloat = 0.15 {
        didSet {
            if abs(normalizedSize - oldValue) > 0.005 { needsDisplay = true }
        }
    }

    var dotColor: NSColor = AnnotationColor.red.nsColor {
        didSet {
            if dotColor != oldValue { needsDisplay = true }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 14),
            heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let diameter = 4.0 + min(max(normalizedSize, 0), 1) * 9.5
        let rect = CGRect(
            x: bounds.midX - diameter / 2,
            y: bounds.midY - diameter / 2,
            width: diameter,
            height: diameter
        )
        ctx.setFillColor(dotColor.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokeEllipse(in: rect)
    }
}
