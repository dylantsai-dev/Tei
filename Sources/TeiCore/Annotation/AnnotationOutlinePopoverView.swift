import AppKit

/// 浮于截屏遮罩层内的液态玻璃「外描边 / 外边框」子面板：
/// - 顶部快捷栏提供「无描边」与 8 个高对比度描边色（白/黑/红/橙/黄/绿/蓝/紫），支持点击与悬停滚轮逐格切换；
/// - 中部内置饱和度/明度二维选色面板 + 彩虹色相滑条，支持任意自定义描边颜色实时预览；
/// - 底部提供 0.5px–10px 描边粗细滑条（支持点击/拖拽及悬停滚轮 0.5px 精细步进）。
@MainActor
public final class AnnotationOutlinePopoverView: NSView {
    public static let preferredPanelSize = CGSize(width: 244, height: 256)

    /// `coalesceUndo = true` 用于连续 HSV 拖拽或滚轮滚动，将连续调色合并为单步撤销。
    public var onSelectOutline: ((_ color: AnnotationColor?, _ coalesceUndo: Bool) -> Void)?
    public var onSelectOutlineWidth: ((_ width: AnnotationOutlineWidth, _ coalesceUndo: Bool) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let presetStripHost = NSView()
    private var presetButtons: [(color: AnnotationColor?, button: OutlinePresetOptionButton)] = []
    private let sbPad = SaturationBrightnessPadView()
    private let hueBar = HueSliderBarView()
    private let widthRowHost = NSView()
    private let widthTitleLabel = NSTextField(labelWithString: "")
    private let widthSlider = OutlineWidthSliderView()
    private let widthValueLabel = NSTextField(labelWithString: "2.5px")

    private var currentOutline: AnnotationColor?
    private var currentOutlineWidth: AnnotationOutlineWidth = .default
    private var hue: CGFloat = 0
    private var saturation: CGFloat = 0
    private var brightness: CGFloat = 1.0
    private var presetWheelStepper = ScrollWheelStepper()
    private var widthWheelStepper = ScrollWheelStepper(preciseThreshold: 14.0)

    public init() {
        super.init(frame: CGRect(origin: .zero, size: Self.preferredPanelSize))
        wantsLayer = true
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)
        buildContent()
        apply(outlineColor: nil, outlineWidth: .default)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func apply(outlineColor: AnnotationColor?, outlineWidth: AnnotationOutlineWidth) {
        currentOutline = outlineColor
        currentOutlineWidth = outlineWidth
        if let outlineColor {
            let hsb = outlineColor.hsb
            if hsb.saturation > 0.01 && hsb.brightness > 0.01 {
                hue = hsb.hue
            }
            saturation = hsb.saturation
            brightness = hsb.brightness
        }
        syncUI()
    }

    public func applyOutlineColor(_ color: AnnotationColor?) {
        apply(outlineColor: color, outlineWidth: currentOutlineWidth)
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    public override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let isMomentum = !event.momentumPhase.isEmpty
        let shouldResetPhase = event.phase == .began || event.phase == .ended || event.phase == .cancelled

        // 1. 悬停在底部粗细行上：滚轮 0.5px 精细调节外描边粗细（向上滚/向右滑变粗）
        let widthRect = convert(widthRowHost.bounds, from: widthRowHost).insetBy(dx: -4, dy: -4)
        if widthRect.contains(point) {
            let step = widthWheelStepper.consume(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas,
                isMomentum: isMomentum,
                shouldResetPhase: shouldResetPhase
            )
            guard step != 0 else { return }
            // 垂直滚轮向上(deltaY > 0 -> step = -1)增粗，水平向右(deltaX < 0 -> step = +1)增粗
            let deltaPoints: CGFloat
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
                deltaPoints = CGFloat(step) * 0.5
            } else {
                deltaPoints = CGFloat(-step) * 0.5
            }
            let nextWidth = AnnotationOutlineWidth(points: currentOutlineWidth.points + deltaPoints)
            guard nextWidth != currentOutlineWidth else { return }
            currentOutlineWidth = nextWidth
            syncUI()
            onSelectOutlineWidth?(nextWidth, true)
            return
        }

        // 2. 悬停在顶部快捷预设行上：滚轮逐格切换「无 + 8 色描边」
        let stripRect = convert(presetStripHost.bounds, from: presetStripHost)
        guard stripRect.contains(point) else { return }

        let step = presetWheelStepper.consume(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            isPrecise: event.hasPreciseScrollingDeltas,
            isMomentum: isMomentum,
            shouldResetPhase: shouldResetPhase
        )
        guard step != 0 else { return }

        let options: [AnnotationColor?] = [nil] + AnnotationColor.outlinePresets
        let currentIdx = options.firstIndex(where: { opt in
            switch (opt, currentOutline) {
            case (nil, nil): return true
            case (let a?, let b?): return a.isApproximatelyEqual(to: b)
            default: return false
            }
        }) ?? 0
        let nextIdx = ScrollWheelStepper.steppedIndex(current: currentIdx, delta: step, count: options.count)
        let next = options[nextIdx]
        apply(outlineColor: next, outlineWidth: currentOutlineWidth)
        onSelectOutline?(next, true)
    }

    private func buildContent() {
        let host = NSView(frame: CGRect(origin: .zero, size: Self.preferredPanelSize))
        host.wantsLayer = true
        host.appearance = NSAppearance(named: .darkAqua)

        titleLabel.stringValue = L10n.string(.annotationOutlineTitle)
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = LiquidGlassPalette.primaryForeground
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = NSFont.monospacedSystemFont(ofSize: 11.0, weight: .medium)
        statusLabel.textColor = LiquidGlassPalette.secondaryForeground
        statusLabel.alignment = .right
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let options: [AnnotationColor?] = [nil] + AnnotationColor.outlinePresets
        presetButtons = options.enumerated().map { idx, color in
            let btn = OutlinePresetOptionButton(color: color, target: self, action: #selector(handlePresetTap(_:)))
            btn.tag = idx
            return (color, btn)
        }

        let presetStack = NSStackView(views: presetButtons.map(\.button))
        presetStack.orientation = .horizontal
        presetStack.alignment = .centerY
        presetStack.spacing = 0
        presetStack.distribution = .equalSpacing
        presetStack.translatesAutoresizingMaskIntoConstraints = false

        presetStripHost.wantsLayer = true
        presetStripHost.translatesAutoresizingMaskIntoConstraints = false
        presetStripHost.addSubview(presetStack)
        NSLayoutConstraint.activate([
            presetStack.leadingAnchor.constraint(equalTo: presetStripHost.leadingAnchor),
            presetStack.trailingAnchor.constraint(equalTo: presetStripHost.trailingAnchor),
            presetStack.topAnchor.constraint(equalTo: presetStripHost.topAnchor),
            presetStack.bottomAnchor.constraint(equalTo: presetStripHost.bottomAnchor),
        ])

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        sbPad.translatesAutoresizingMaskIntoConstraints = false
        sbPad.onPick = { [weak self] s, b in
            guard let self else { return }
            self.saturation = s
            self.brightness = b
            self.emitCustomHSVColor()
        }

        hueBar.translatesAutoresizingMaskIntoConstraints = false
        hueBar.onPickHue = { [weak self] h in
            guard let self else { return }
            self.hue = h
            self.emitCustomHSVColor()
        }

        // 底部描边粗细滑条行（0.5px – 10px）
        widthTitleLabel.stringValue = L10n.string(.annotationOutlineWidthLabel)
        widthTitleLabel.font = NSFont.systemFont(ofSize: 11.0, weight: .medium)
        widthTitleLabel.textColor = LiquidGlassPalette.secondaryForeground
        widthTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        widthTitleLabel.setContentHuggingPriority(.required, for: .horizontal)
        widthTitleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        widthSlider.translatesAutoresizingMaskIntoConstraints = false
        widthSlider.onPickRatio = { [weak self] ratio in
            guard let self else { return }
            let nextWidth = AnnotationOutlineWidth.fromNormalized(ratio)
            guard nextWidth != self.currentOutlineWidth else { return }
            self.currentOutlineWidth = nextWidth
            self.syncUI()
            self.onSelectOutlineWidth?(nextWidth, true)
        }

        widthValueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium)
        widthValueLabel.textColor = LiquidGlassPalette.primaryForeground
        widthValueLabel.alignment = .right
        widthValueLabel.translatesAutoresizingMaskIntoConstraints = false
        widthValueLabel.widthAnchor.constraint(equalToConstant: 36).isActive = true

        widthRowHost.wantsLayer = true
        widthRowHost.translatesAutoresizingMaskIntoConstraints = false
        widthRowHost.addSubview(widthTitleLabel)
        widthRowHost.addSubview(widthSlider)
        widthRowHost.addSubview(widthValueLabel)
        NSLayoutConstraint.activate([
            widthTitleLabel.leadingAnchor.constraint(equalTo: widthRowHost.leadingAnchor),
            widthTitleLabel.centerYAnchor.constraint(equalTo: widthRowHost.centerYAnchor),

            widthSlider.leadingAnchor.constraint(equalTo: widthTitleLabel.trailingAnchor, constant: 8),
            widthSlider.trailingAnchor.constraint(equalTo: widthValueLabel.leadingAnchor, constant: -8),
            widthSlider.centerYAnchor.constraint(equalTo: widthRowHost.centerYAnchor),
            widthSlider.heightAnchor.constraint(equalToConstant: 18),

            widthValueLabel.trailingAnchor.constraint(equalTo: widthRowHost.trailingAnchor),
            widthValueLabel.centerYAnchor.constraint(equalTo: widthRowHost.centerYAnchor),
        ])

        host.addSubview(titleLabel)
        host.addSubview(statusLabel)
        host.addSubview(presetStripHost)
        host.addSubview(divider)
        host.addSubview(sbPad)
        host.addSubview(hueBar)
        host.addSubview(widthRowHost)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: host.topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),

            statusLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),

            presetStripHost.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 9),
            presetStripHost.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            presetStripHost.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            presetStripHost.heightAnchor.constraint(equalToConstant: 22),

            divider.topAnchor.constraint(equalTo: presetStripHost.bottomAnchor, constant: 9),
            divider.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            divider.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            divider.heightAnchor.constraint(equalToConstant: 1),

            sbPad.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 10),
            sbPad.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            sbPad.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            sbPad.heightAnchor.constraint(equalToConstant: 104),

            hueBar.topAnchor.constraint(equalTo: sbPad.bottomAnchor, constant: 10),
            hueBar.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            hueBar.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            hueBar.heightAnchor.constraint(equalToConstant: 14),

            widthRowHost.topAnchor.constraint(equalTo: hueBar.bottomAnchor, constant: 10),
            widthRowHost.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            widthRowHost.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            widthRowHost.heightAnchor.constraint(equalToConstant: 20),
            widthRowHost.bottomAnchor.constraint(lessThanOrEqualTo: host.bottomAnchor, constant: -10),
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

    private func emitCustomHSVColor() {
        let color = AnnotationColor(hue: hue, saturation: saturation, brightness: brightness)
        currentOutline = color
        syncUI()
        onSelectOutline?(color, true)
    }

    private func syncUI() {
        for entry in presetButtons {
            switch (entry.color, currentOutline) {
            case (nil, nil):
                entry.button.isSelectedOption = true
            case (let preset?, let active?):
                entry.button.isSelectedOption = preset.isApproximatelyEqual(to: active)
            default:
                entry.button.isSelectedOption = false
            }
        }
        sbPad.hue = hue
        sbPad.saturation = saturation
        sbPad.brightness = brightness
        hueBar.hue = hue
        statusLabel.stringValue = currentOutline?.hexString ?? L10n.string(.annotationOutlineNone)

        widthSlider.ratio = currentOutlineWidth.normalizedRatio
        widthSlider.accentColor = currentOutline?.nsColor ?? NSColor.white.withAlphaComponent(0.75)
        widthValueLabel.stringValue = currentOutlineWidth.displayText
        widthRowHost.alphaValue = currentOutline != nil ? 1.0 : 0.62
    }

    @objc private func handlePresetTap(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < presetButtons.count else { return }
        let selected = presetButtons[sender.tag].color
        apply(outlineColor: selected, outlineWidth: currentOutlineWidth)
        onSelectOutline?(selected, false)
    }
}

// MARK: - 外描边粗细液态玻璃滑条（支持点击/拖拽）

@MainActor
private final class OutlineWidthSliderView: NSView {
    var ratio: CGFloat = 0.21 {
        didSet {
            if abs(ratio - oldValue) > 0.001 { needsDisplay = true }
        }
    }

    var accentColor: NSColor = .white {
        didSet {
            if accentColor != oldValue { needsDisplay = true }
        }
    }

    var onPickRatio: ((_ ratio: CGFloat) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func mouseDown(with event: NSEvent) { pick(with: event) }
    override func mouseDragged(with event: NSEvent) { pick(with: event) }

    private func pick(with event: NSEvent) {
        let inset: CGFloat = 6
        let usableW = max(1, bounds.width - inset * 2)
        let pt = convert(event.locationInWindow, from: nil)
        let r = min(max((pt.x - (bounds.minX + inset)) / usableW, 0), 1)
        onPickRatio?(r)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 12 else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let inset: CGFloat = 6
        let trackH: CGFloat = 4
        let trackRect = CGRect(
            x: bounds.minX + inset,
            y: bounds.midY - trackH / 2,
            width: bounds.width - inset * 2,
            height: trackH
        )
        let trackPath = CGPath(roundedRect: trackRect, cornerWidth: trackH / 2, cornerHeight: trackH / 2, transform: nil)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.20).cgColor)
        ctx.addPath(trackPath)
        ctx.fillPath()

        let thumbX = trackRect.minX + min(max(ratio, 0), 1) * trackRect.width
        let filledW = max(trackH, thumbX - trackRect.minX)
        let filledRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: min(trackRect.width, filledW), height: trackH)
        let filledPath = CGPath(roundedRect: filledRect, cornerWidth: trackH / 2, cornerHeight: trackH / 2, transform: nil)
        // 若描边色过暗（纯黑）则用高光白填充轨道，避免轨道在暗色玻璃上不可见
        let trackFillColor = (accentColor == AnnotationColor.black.nsColor)
            ? NSColor.white.withAlphaComponent(0.80).cgColor
            : accentColor.withAlphaComponent(0.92).cgColor
        ctx.setFillColor(trackFillColor)
        ctx.addPath(filledPath)
        ctx.fillPath()

        let thumbR: CGFloat = 5.5
        let thumbRect = CGRect(x: thumbX - thumbR, y: bounds.midY - thumbR, width: thumbR * 2, height: thumbR * 2)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: thumbRect)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: thumbRect)
    }
}

// MARK: - 描边子面板内的单个预设按钮（「无描边」斜杠环 / 彩色空心环）

@MainActor
private final class OutlinePresetOptionButton: NSButton {
    private let swatchColor: AnnotationColor?
    var isSelectedOption = false {
        didSet {
            guard isSelectedOption != oldValue else { return }
            needsDisplay = true
        }
    }

    init(color: AnnotationColor?, target: AnyObject?, action: Selector) {
        self.swatchColor = color
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.title = ""
        self.toolTip = color?.hexString ?? L10n.string(.annotationOutlineNone)
        self.isBordered = false
        self.focusRingType = .none
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 20),
            heightAnchor.constraint(equalToConstant: 20),
        ])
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

        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        if isSelectedOption {
            let outer = CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: outer)
        }

        let ringRadius: CGFloat = isSelectedOption ? 5.6 : 6.4
        let ringRect = CGRect(
            x: center.x - ringRadius,
            y: center.y - ringRadius,
            width: ringRadius * 2,
            height: ringRadius * 2
        )

        if let swatchColor {
            // 纯黑描边环外补一层微亮边，防止在暗色玻璃上隐身
            if swatchColor == .black {
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
                ctx.setLineWidth(3.6)
                ctx.strokeEllipse(in: ringRect)
            }
            ctx.setStrokeColor(swatchColor.cgColor)
            ctx.setLineWidth(2.6)
            ctx.strokeEllipse(in: ringRect)
        } else {
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.60).cgColor)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: ringRect)

            let offset = ringRadius * 0.68
            ctx.setStrokeColor(NSColor(srgbRed: 1.0, green: 0.36, blue: 0.32, alpha: 0.92).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: center.x - offset, y: center.y + offset))
            ctx.addLine(to: CGPoint(x: center.x + offset, y: center.y - offset))
            ctx.strokePath()
        }
    }
}
