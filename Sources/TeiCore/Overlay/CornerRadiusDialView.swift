import AppKit

/// 选区操作栏左侧的液态玻璃圆角滚轮胶囊：
/// 鼠标悬停后滚动滚轮即可实时将选区从直角平滑变圆角直至正圆，单击可循环切换预设。
@MainActor
public final class CornerRadiusDialView: NSView {
    public var onScrollAdjust: ((_ delta: CGFloat, _ isPrecise: Bool) -> Void)?
    public var onClickCycle: (() -> Void)?

    private let glassSurface: LiquidGlassSurfaceView
    private let hoverBackdrop = SliderLensView()
    private let shapeGlyph = CornerShapeGlyphView()
    private let valueLabel = NSTextField(labelWithString: L10n.string(.cornerRadiusLabel))
    private let contentHost = NSView()

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var lastDisplayedText: String = L10n.string(.cornerRadiusLabel)
    private var lastActiveColorState = false

    public init(height: CGFloat = SelectionToolbarView.pillHeight) {
        self.glassSurface = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true
        )
        super.init(frame: .zero)

        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        toolTip = L10n.string(.cornerDialTooltip)

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        valueLabel.textColor = LiquidGlassPalette.secondaryForeground
        valueLabel.alignment = .center

        let stack = NSStackView(views: [shapeGlyph, valueLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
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

            stack.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor, constant: -10),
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
            widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @discardableResult
    public func updateDisplay(ratio: CGFloat, radiusPoints: CGFloat, isCircle: Bool) -> Bool {
        if abs(shapeGlyph.cornerRatio - ratio) > 0.001 {
            shapeGlyph.cornerRatio = ratio
        }

        let nextText: String
        if isCircle || ratio >= 0.995 {
            nextText = L10n.string(.cornerCircleLabel)
        } else if radiusPoints < 1 {
            nextText = L10n.string(.cornerRadiusLabel)
        } else {
            nextText = "\(Int(radiusPoints.rounded()))px"
        }

        let textChanged = nextText != lastDisplayedText
        if textChanged {
            lastDisplayedText = nextText
            valueLabel.stringValue = nextText
        }

        updateLabelColor(active: isHovered || ratio >= 0.01)
        return textChanged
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
        if NSCursor.current != .arrow {
            NSCursor.arrow.set()
        }
        isHovered = true
        hoverBackdrop.setVisible(true, animated: true)
        updateLabelColor(active: true)
    }

    public override func mouseMoved(with event: NSEvent) {
        if NSCursor.current != .arrow {
            NSCursor.arrow.set()
        }
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        hoverBackdrop.setPressed(false)
        hoverBackdrop.setVisible(false, animated: true)
        updateLabelColor(active: shapeGlyph.cornerRatio >= 0.01)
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
        let color = active ? LiquidGlassPalette.primaryForeground : LiquidGlassPalette.secondaryForeground
        valueLabel.textColor = color
        shapeGlyph.strokeColor = color
    }
}

/// 随圆角比例实时从直角方框渐变到正圆的 14x14 矢量图标
@MainActor
private final class CornerShapeGlyphView: NSView {
    var cornerRatio: CGFloat = 0 {
        didSet {
            if abs(cornerRatio - oldValue) > 0.001 {
                needsDisplay = true
            }
        }
    }

    var strokeColor: NSColor = LiquidGlassPalette.secondaryForeground {
        didSet {
            if strokeColor != oldValue {
                needsDisplay = true
            }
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
        let rect = bounds.insetBy(dx: 1.25, dy: 1.25)
        let maxR = min(rect.width, rect.height) / 2.0
        let r = min(max(cornerRatio, 0), 1) * maxR
        let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        path.lineWidth = 1.5
        strokeColor.setStroke()
        path.stroke()
    }
}
