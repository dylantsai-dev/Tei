import AppKit

/// 浮于截屏遮罩层内的轻量液态玻璃自定义调色盘（饱和度/明度二维面板 + 彩虹色相滑条 + Hex 预览）。
/// 直接挂载于 Overlay 顶层视图中，无系统颜色面板层级遮挡与窗口焦点抢占问题。
@MainActor
public final class AnnotationColorPickerView: NSView {
    public static let preferredPanelSize = CGSize(width: 216, height: 174)

    public var onSelectColor: ((AnnotationColor) -> Void)?

    private let sbPad = SaturationBrightnessPadView()
    private let hueBar = HueSliderBarView()
    private let previewDot = NSView()
    private let hexLabel = NSTextField(labelWithString: "#FF3B30")

    private var hue: CGFloat = 0
    private var saturation: CGFloat = 0.81
    private var brightness: CGFloat = 1.0

    public init() {
        super.init(frame: CGRect(origin: .zero, size: Self.preferredPanelSize))
        wantsLayer = true
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)
        buildContent()
        applyColor(.red)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func applyColor(_ color: AnnotationColor) {
        let hsb = color.hsb
        // 当处于纯黑/纯白等零饱和度点时保留已有色相，避免滑条跳回红色
        if hsb.saturation > 0.01 && hsb.brightness > 0.01 {
            hue = hsb.hue
        }
        saturation = hsb.saturation
        brightness = hsb.brightness
        syncControls(with: color)
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    public override func scrollWheel(with event: NSEvent) {
        // 吞掉滚轮事件，避免在调色盘上滚动误触底层画布
    }

    private func buildContent() {
        let host = NSView(frame: CGRect(origin: .zero, size: Self.preferredPanelSize))
        host.wantsLayer = true
        host.appearance = NSAppearance(named: .darkAqua)

        sbPad.translatesAutoresizingMaskIntoConstraints = false
        sbPad.onPick = { [weak self] s, b in
            guard let self else { return }
            self.saturation = s
            self.brightness = b
            self.emitCurrentColor()
        }

        hueBar.translatesAutoresizingMaskIntoConstraints = false
        hueBar.onPickHue = { [weak self] h in
            guard let self else { return }
            self.hue = h
            self.emitCurrentColor()
        }

        previewDot.wantsLayer = true
        previewDot.layer?.cornerRadius = 7
        previewDot.layer?.borderWidth = 1.0
        previewDot.layer?.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
        previewDot.translatesAutoresizingMaskIntoConstraints = false

        hexLabel.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
        hexLabel.textColor = LiquidGlassPalette.primaryForeground
        hexLabel.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSStackView(views: [previewDot, hexLabel])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 7
        footer.translatesAutoresizingMaskIntoConstraints = false

        host.addSubview(sbPad)
        host.addSubview(hueBar)
        host.addSubview(footer)

        NSLayoutConstraint.activate([
            previewDot.widthAnchor.constraint(equalToConstant: 14),
            previewDot.heightAnchor.constraint(equalToConstant: 14),

            sbPad.topAnchor.constraint(equalTo: host.topAnchor, constant: 12),
            sbPad.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            sbPad.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            sbPad.heightAnchor.constraint(equalToConstant: 108),

            hueBar.topAnchor.constraint(equalTo: sbPad.bottomAnchor, constant: 10),
            hueBar.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            hueBar.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            hueBar.heightAnchor.constraint(equalToConstant: 14),

            footer.topAnchor.constraint(equalTo: hueBar.bottomAnchor, constant: 8),
            footer.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            footer.bottomAnchor.constraint(lessThanOrEqualTo: host.bottomAnchor, constant: -10),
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

    private func emitCurrentColor() {
        let color = AnnotationColor(hue: hue, saturation: saturation, brightness: brightness)
        syncControls(with: color)
        onSelectColor?(color)
    }

    private func syncControls(with color: AnnotationColor) {
        sbPad.hue = hue
        sbPad.saturation = saturation
        sbPad.brightness = brightness
        hueBar.hue = hue
        previewDot.layer?.backgroundColor = color.cgColor
        hexLabel.stringValue = color.hexString
    }
}

// MARK: - 饱和度 / 明度二维选色面板

@MainActor
final class SaturationBrightnessPadView: NSView {
    var hue: CGFloat = 0 { didSet { if abs(hue - oldValue) > 0.001 { needsDisplay = true } } }
    var saturation: CGFloat = 1 { didSet { if abs(saturation - oldValue) > 0.001 { needsDisplay = true } } }
    var brightness: CGFloat = 1 { didSet { if abs(brightness - oldValue) > 0.001 { needsDisplay = true } } }
    var onPick: ((_ saturation: CGFloat, _ brightness: CGFloat) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) { pick(with: event) }
    override func mouseDragged(with event: NSEvent) { pick(with: event) }

    private func pick(with event: NSEvent) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let s = min(max(pt.x / bounds.width, 0), 1)
        let b = min(max(pt.y / bounds.height, 0), 1)
        onPick?(s, b)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        // 1. 水平方向：白 -> 当前纯色相
        let pure = AnnotationColor(hue: hue, saturation: 1, brightness: 1).cgColor
        let white = CGColor(colorSpace: space, components: [1, 1, 1, 1])!
        if let hGrad = CGGradient(colorsSpace: space, colors: [white, pure] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(
                hGrad,
                start: CGPoint(x: bounds.minX, y: bounds.midY),
                end: CGPoint(x: bounds.maxX, y: bounds.midY),
                options: []
            )
        }

        // 2. 垂直方向：顶透明 -> 底纯黑
        let clearBlack = CGColor(colorSpace: space, components: [0, 0, 0, 0])!
        let solidBlack = CGColor(colorSpace: space, components: [0, 0, 0, 1])!
        if let vGrad = CGGradient(colorsSpace: space, colors: [clearBlack, solidBlack] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(
                vGrad,
                start: CGPoint(x: bounds.midX, y: bounds.maxY),
                end: CGPoint(x: bounds.midX, y: bounds.minY),
                options: []
            )
        }

        // 3. 选色十字准星环
        let cx = bounds.minX + saturation * bounds.width
        let cy = bounds.minY + brightness * bounds.height
        let outer = CGRect(x: cx - 6, y: cy - 6, width: 12, height: 12)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(2.6)
        ctx.strokeEllipse(in: outer)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: outer)
    }
}

// MARK: - 彩虹色相滑条

@MainActor
final class HueSliderBarView: NSView {
    var hue: CGFloat = 0 { didSet { if abs(hue - oldValue) > 0.001 { needsDisplay = true } } }
    var onPickHue: ((_ hue: CGFloat) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = false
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
        guard bounds.width > 0 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let h = min(max(pt.x / bounds.width, 0), 1)
        onPickHue?(h)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        let trackRect = bounds.insetBy(dx: 0, dy: 2)
        let clipPath = CGPath(roundedRect: trackRect, cornerWidth: trackRect.height / 2, cornerHeight: trackRect.height / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()

        let stops: [CGFloat] = [0.0, 1.0 / 6.0, 2.0 / 6.0, 3.0 / 6.0, 4.0 / 6.0, 5.0 / 6.0, 1.0]
        let colors = stops.map { AnnotationColor(hue: $0, saturation: 1, brightness: 1).cgColor } as CFArray
        if let grad = CGGradient(colorsSpace: space, colors: colors, locations: stops) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: trackRect.minX, y: trackRect.midY),
                end: CGPoint(x: trackRect.maxX, y: trackRect.midY),
                options: []
            )
        }
        ctx.restoreGState()

        // 滑块圆环
        let thumbX = min(max(bounds.minX + hue * bounds.width, bounds.minX + 6), bounds.maxX - 6)
        let thumbRect = CGRect(x: thumbX - 6, y: bounds.midY - 6, width: 12, height: 12)
        ctx.setFillColor(AnnotationColor(hue: hue, saturation: 1, brightness: 1).cgColor)
        ctx.fillEllipse(in: thumbRect)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(2.4)
        ctx.strokeEllipse(in: thumbRect)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: thumbRect)
    }
}
