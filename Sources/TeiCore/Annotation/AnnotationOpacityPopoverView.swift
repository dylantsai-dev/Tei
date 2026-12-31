import AppKit

/// 荧光笔「不透明度」液态玻璃弹出子面板：
/// - 顶部显示标题与当前实时百分比（`10%` – `90%`）；
/// - 中段提供 5 档高频一键预设（`20% / 35% / 50% / 70% / 85%`）；
/// - 底部棋盘格渐变滑条支持自由拖拽与悬停滚轮连续微调，选中已有荧光笔时实时联动并合并单步 `⌘Z` 撤销。
@MainActor
public final class AnnotationOpacityPopoverView: NSView {
    public static let preferredPanelSize = CGSize(width: 224, height: 108)

    public var onSelectOpacity: ((_ opacity: AnnotationHighlighterOpacity, _ coalesceUndo: Bool) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "38%")
    private var presetButtons: [(alpha: CGFloat, button: OpacityPresetPillButton)] = []
    private let sliderBar = OpacitySliderBarView()

    private var currentOpacity: AnnotationHighlighterOpacity = .default
    private var previewColor: AnnotationColor = .yellow

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)
        buildContent()
        syncUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func apply(opacity: AnnotationHighlighterOpacity, tintColor: AnnotationColor) {
        let changed = (opacity != currentOpacity) || (tintColor != previewColor)
        guard changed else { return }
        currentOpacity = opacity
        previewColor = tintColor
        syncUI()
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    public override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        let step: CGFloat
        if event.hasPreciseScrollingDeltas {
            step = delta * 0.004
        } else {
            step = delta > 0 ? 0.05 : -0.05
        }
        let next = AnnotationHighlighterOpacity(alpha: currentOpacity.alpha + step)
        guard next != currentOpacity else { return }
        currentOpacity = next
        syncUI()
        onSelectOpacity?(next, true)
    }

    private func buildContent() {
        let host = NSView()
        host.wantsLayer = true
        host.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = L10n.string(.annotationOpacityTitle)
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = LiquidGlassPalette.primaryForeground
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        valueLabel.textColor = LiquidGlassPalette.secondaryForeground
        valueLabel.alignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        presetButtons = AnnotationHighlighterOpacity.presets.enumerated().map { idx, alpha in
            let btn = OpacityPresetPillButton(
                percent: Int((alpha * 100).rounded()),
                target: self,
                action: #selector(handlePresetTap(_:))
            )
            btn.tag = idx
            return (alpha, btn)
        }
        let presetStack = NSStackView(views: presetButtons.map(\.button))
        presetStack.orientation = .horizontal
        presetStack.alignment = .centerY
        presetStack.distribution = .fillEqually
        presetStack.spacing = 4
        presetStack.translatesAutoresizingMaskIntoConstraints = false

        sliderBar.translatesAutoresizingMaskIntoConstraints = false
        sliderBar.onPickRatio = { [weak self] ratio in
            guard let self else { return }
            let next = AnnotationHighlighterOpacity.fromNormalized(ratio)
            guard next != self.currentOpacity else { return }
            self.currentOpacity = next
            self.syncUI()
            self.onSelectOpacity?(next, true)
        }

        host.addSubview(titleLabel)
        host.addSubview(valueLabel)
        host.addSubview(presetStack)
        host.addSubview(sliderBar)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: host.topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),

            valueLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            valueLabel.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),

            presetStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 10),
            presetStack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            presetStack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            presetStack.heightAnchor.constraint(equalToConstant: 24),

            sliderBar.topAnchor.constraint(equalTo: presetStack.bottomAnchor, constant: 12),
            sliderBar.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            sliderBar.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            sliderBar.heightAnchor.constraint(equalToConstant: 18),
            sliderBar.bottomAnchor.constraint(lessThanOrEqualTo: host.bottomAnchor, constant: -10),
        ])

        let glass = LiquidGlassSurfaceView(
            cornerRadius: 14,
            isCapsule: false,
            style: .regular,
            isInteractive: false
        )
        glass.contentView = host
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func syncUI() {
        valueLabel.stringValue = "\(currentOpacity.displayPercent)%"
        for entry in presetButtons {
            entry.button.isSelectedPreset = abs(entry.alpha - currentOpacity.alpha) <= 0.015
        }
        sliderBar.tintColor = previewColor
        sliderBar.ratio = currentOpacity.normalizedRatio
    }

    @objc private func handlePresetTap(_ sender: NSButton) {
        let presets = AnnotationHighlighterOpacity.presets
        guard sender.tag >= 0, sender.tag < presets.count else { return }
        let next = AnnotationHighlighterOpacity(alpha: presets[sender.tag])
        currentOpacity = next
        syncUI()
        onSelectOpacity?(next, false)
    }
}

@MainActor
private final class OpacityPresetPillButton: NSButton {
    private let percentText: String
    var isSelectedPreset = false {
        didSet {
            if isSelectedPreset != oldValue { needsDisplay = true }
        }
    }

    init(percent: Int, target: AnyObject?, action: Selector) {
        self.percentText = "\(percent)%"
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.title = ""
        self.isBordered = false
        self.focusRingType = .none
        self.translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let pill = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = CGPath(roundedRect: pill, cornerWidth: pill.height * 0.5, cornerHeight: pill.height * 0.5, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(
            (isSelectedPreset
                ? NSColor.white.withAlphaComponent(0.24)
                : NSColor.white.withAlphaComponent(0.08)).cgColor
        )
        ctx.fillPath()

        if isSelectedPreset {
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.72).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokePath()
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: isSelectedPreset ? .semibold : .medium),
            .foregroundColor: isSelectedPreset ? LiquidGlassPalette.primaryForeground : LiquidGlassPalette.secondaryForeground,
        ]
        let str = NSAttributedString(string: percentText, attributes: attrs)
        let size = str.size()
        let textPoint = CGPoint(
            x: round((bounds.width - size.width) * 0.5),
            y: round((bounds.height - size.height) * 0.5)
        )
        str.draw(at: textPoint)
    }
}

/// 棋盘格 -> 当前荧光色渐变的不透明度滑条（支持点击拖拽）。
@MainActor
private final class OpacitySliderBarView: NSView {
    var onPickRatio: ((CGFloat) -> Void)?
    var tintColor: AnnotationColor = .yellow {
        didSet {
            if tintColor != oldValue { needsDisplay = true }
        }
    }
    var ratio: CGFloat = AnnotationHighlighterOpacity.default.normalizedRatio {
        didSet {
            if abs(ratio - oldValue) > 0.002 { needsDisplay = true }
        }
    }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 16 else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let padX: CGFloat = 7
        let trackH: CGFloat = 7
        let trackRect = CGRect(
            x: padX,
            y: round((bounds.height - trackH) * 0.5),
            width: bounds.width - padX * 2,
            height: trackH
        )
        let trackPath = CGPath(roundedRect: trackRect, cornerWidth: trackH * 0.5, cornerHeight: trackH * 0.5, transform: nil)

        // 1. 棋盘格底纹（直观传达透明度）
        ctx.saveGState()
        ctx.addPath(trackPath)
        ctx.clip()
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        ctx.fill(trackRect)
        let cell: CGFloat = 3.5
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.24).cgColor)
        var x = trackRect.minX
        var col = 0
        while x < trackRect.maxX {
            var y = trackRect.minY
            var row = 0
            while y < trackRect.maxY {
                if (row + col) % 2 == 0 {
                    ctx.fill(CGRect(x: x, y: y, width: cell, height: cell))
                }
                y += cell
                row += 1
            }
            x += cell
            col += 1
        }

        // 2. 从 10% 到 90% 的当前荧光色渐变叠加
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let startColor = tintColor.nsColor.withAlphaComponent(AnnotationHighlighterOpacity.minAlpha).cgColor
        let endColor = tintColor.nsColor.withAlphaComponent(AnnotationHighlighterOpacity.maxAlpha).cgColor
        if let grad = CGGradient(colorsSpace: space, colors: [startColor, endColor] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: trackRect.minX, y: trackRect.midY),
                end: CGPoint(x: trackRect.maxX, y: trackRect.midY),
                options: []
            )
        }
        ctx.restoreGState()

        ctx.addPath(trackPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()

        // 3. 白色指示圆钮
        let clamped = min(max(ratio, 0), 1)
        let thumbX = trackRect.minX + clamped * trackRect.width
        let thumbRadius: CGFloat = 6.2
        let thumbRect = CGRect(
            x: thumbX - thumbRadius,
            y: bounds.midY - thumbRadius,
            width: thumbRadius * 2,
            height: thumbRadius * 2
        )
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: thumbRect)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(0.9)
        ctx.strokeEllipse(in: thumbRect)
    }

    override func mouseDown(with event: NSEvent) { pick(from: event) }
    override func mouseDragged(with event: NSEvent) { pick(from: event) }

    private func pick(from event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let padX: CGFloat = 7
        let span = max(1, bounds.width - padX * 2)
        let nextRatio = min(max((pt.x - padX) / span, 0), 1)
        ratio = nextRatio
        onPickRatio?(nextRatio)
    }
}
