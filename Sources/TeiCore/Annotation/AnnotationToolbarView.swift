import AppKit

/// 选区二级紧凑液态玻璃样式栏（批注工具已前置到一级栏，此处专注实时样式与历史）：
/// - 胶囊 1：10 色精选调色点 + 彩虹自定义取色器 + 外描边 / 荧光笔透明度自适应槽位，支持悬停滚轮逐格切换；
/// - 胶囊 2：画笔粗细滚轮胶囊（悬停上下滚轮自定义 1–24px，单击循环预设）；
/// - 胶囊 3：撤销 (`⌘Z`) / 重做 (`⇧⌘Z`)。
@MainActor
public final class AnnotationToolbarView: NSView {
    public static let pillHeight: CGFloat = 34
    private static let innerInset: CGFloat = 4
    private static let innerButtonHeight: CGFloat = 26

    public struct Callbacks {
        public let onSelectTool: ((AnnotationTool) -> Void)?
        public let onSelectColor: (AnnotationColor) -> Void
        public let onScrollSelectColor: ((AnnotationColor) -> Void)?
        public let onToggleColorPicker: () -> Void
        public let onToggleOutlinePopover: (() -> Void)?
        public let onScrollSelectOutline: ((AnnotationColor?) -> Void)?
        public let onToggleOpacityPopover: (() -> Void)?
        public let onScrollOpacity: ((_ delta: CGFloat, _ isPrecise: Bool) -> Void)?
        public let onScrollStrokeWidth: (_ delta: CGFloat, _ isPrecise: Bool) -> Void
        public let onCycleStrokeWidth: () -> Void
        public let onUndo: () -> Void
        public let onRedo: () -> Void

        public init(
            onSelectTool: ((AnnotationTool) -> Void)? = nil,
            onSelectColor: @escaping (AnnotationColor) -> Void,
            onScrollSelectColor: ((AnnotationColor) -> Void)? = nil,
            onToggleColorPicker: @escaping () -> Void,
            onToggleOutlinePopover: (() -> Void)? = nil,
            onScrollSelectOutline: ((AnnotationColor?) -> Void)? = nil,
            onToggleOpacityPopover: (() -> Void)? = nil,
            onScrollOpacity: ((_ delta: CGFloat, _ isPrecise: Bool) -> Void)? = nil,
            onScrollStrokeWidth: @escaping (_ delta: CGFloat, _ isPrecise: Bool) -> Void,
            onCycleStrokeWidth: @escaping () -> Void,
            onUndo: @escaping () -> Void,
            onRedo: @escaping () -> Void
        ) {
            self.onSelectTool = onSelectTool
            self.onSelectColor = onSelectColor
            self.onScrollSelectColor = onScrollSelectColor
            self.onToggleColorPicker = onToggleColorPicker
            self.onToggleOutlinePopover = onToggleOutlinePopover
            self.onScrollSelectOutline = onScrollSelectOutline
            self.onToggleOpacityPopover = onToggleOpacityPopover
            self.onScrollOpacity = onScrollOpacity
            self.onScrollStrokeWidth = onScrollStrokeWidth
            self.onCycleStrokeWidth = onCycleStrokeWidth
            self.onUndo = onUndo
            self.onRedo = onRedo
        }
    }

    private let callbacks: Callbacks
    private let groupStack = NSStackView()

    private let colorCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: true)
    private let colorHost = NSView()
    private let colorSelectionRingView = ColorSelectionRingView()
    private var colorSwatches: [(color: AnnotationColor, button: ColorSwatchButton)] = []
    private let customColorButton: CustomColorSwatchButton
    private let trailingStyleSlot = NSView()
    private let outlineColorButton: OutlineSwatchButton
    private let opacitySwatchButton: OpacitySwatchButton

    private let strokeWidthDial = StrokeWidthDialView(height: AnnotationToolbarView.pillHeight)
    private let undoButton: LiquidGlassButton
    private let redoButton: LiquidGlassButton

    private var springDriver: SpringFrameDriver?
    private var trackingAreaRef: NSTrackingArea?
    private var cachedPreferredSize: CGSize?
    private var lastAppliedState: AnnotationToolbarState?
    private var lastLayoutSize: CGSize = .zero
    private var colorWheelStepper = ScrollWheelStepper()
    private var outlineWheelStepper = ScrollWheelStepper()

    public init(callbacks: Callbacks) {
        self.callbacks = callbacks
        self.customColorButton = CustomColorSwatchButton(target: nil, action: #selector(handleToggleColorPicker))
        self.outlineColorButton = OutlineSwatchButton(target: nil, action: #selector(handleToggleOutlinePopover))
        self.opacitySwatchButton = OpacitySwatchButton(target: nil, action: #selector(handleToggleOpacityPopover))
        self.undoButton = LiquidGlassButton(
            symbolName: "arrow.uturn.backward",
            title: nil,
            toolTip: L10n.string(.annotationUndoTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleUndoTap)
        )
        self.redoButton = LiquidGlassButton(
            symbolName: "arrow.uturn.forward",
            title: nil,
            toolTip: L10n.string(.annotationRedoTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleRedoTap)
        )
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)
        customColorButton.target = self
        outlineColorButton.target = self
        opacitySwatchButton.target = self
        undoButton.target = self
        redoButton.target = self
        buildContent()
        apply(state: AnnotationToolbarState())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public var preferredSize: CGSize {
        if let cachedPreferredSize {
            return cachedPreferredSize
        }
        layoutSubtreeIfNeeded()
        let content = groupStack.fittingSize
        let size = CGSize(width: ceil(content.width), height: Self.pillHeight)
        cachedPreferredSize = size
        return size
    }

    /// 返回自定义取色按钮在当前工具栏坐标系中的中点位置，供二级调色盘精准对齐。
    public var customColorAnchorX: CGFloat {
        let converted = convert(customColorButton.bounds, from: customColorButton)
        return converted.midX
    }

    /// 返回外描边 / 荧光笔透明度按钮在当前工具栏坐标系中的中点位置，供子面板精准对齐。
    public var outlineColorAnchorX: CGFloat {
        let converted = convert(trailingStyleSlot.bounds, from: trailingStyleSlot)
        return converted.midX
    }

    public override func layout() {
        super.layout()
        if bounds.size != lastLayoutSize {
            lastLayoutSize = bounds.size
            colorHost.layoutSubtreeIfNeeded()
            if let state = lastAppliedState {
                syncColorSelectionRing(for: state.color, colorEnabled: state.colorControlsEnabled, animated: false)
            }
        }
    }

    public func apply(state: AnnotationToolbarState) {
        guard lastAppliedState != state else { return }
        let shouldAnimate = (lastAppliedState != nil) && !isHidden
        lastAppliedState = state

        let matchedPreset = AnnotationColor.presets.contains(where: { state.color.isApproximatelyEqual(to: $0) })
        let colorEnabled = state.colorControlsEnabled
        let outlineEnabled = state.outlineControlsEnabled
        let opacityEnabled = state.opacityControlsEnabled
        for entry in colorSwatches {
            entry.button.isSelectedSwatch = state.color.isApproximatelyEqual(to: entry.color)
            entry.button.isEnabled = colorEnabled
        }
        syncColorSelectionRing(for: state.color, colorEnabled: colorEnabled, animated: shouldAnimate)

        customColorButton.isEnabled = colorEnabled
        customColorButton.activeCustomColor = matchedPreset ? nil : state.color
        customColorButton.isPickerOpen = state.isColorPickerOpen

        outlineColorButton.isHidden = opacityEnabled
        outlineColorButton.isEnabled = outlineEnabled
        outlineColorButton.alphaValue = outlineEnabled ? 1.0 : 0.36
        outlineColorButton.fillPreviewColor = state.color
        outlineColorButton.outlineColor = state.outlineColor
        outlineColorButton.isPopoverOpen = state.isOutlinePopoverOpen

        opacitySwatchButton.isHidden = !opacityEnabled
        opacitySwatchButton.isEnabled = opacityEnabled
        opacitySwatchButton.tintColor = state.color
        opacitySwatchButton.opacityValue = state.highlighterOpacity
        opacitySwatchButton.isPopoverOpen = state.isOpacityPopoverOpen

        colorCapsule.alphaValue = colorEnabled ? 1.0 : 0.42

        strokeWidthDial.updateDisplay(
            width: state.strokeWidth,
            tintColor: state.color,
            usesColor: colorEnabled
        )

        undoButton.isEnabled = state.canUndo
        redoButton.isEnabled = state.canRedo
    }

    /// 供滚轮步进及单元测试调用：按 `step`（`+1` 下一项 / `-1` 上一项）循环切换当前批注工具。
    public func stepTool(by step: Int) {
        guard step != 0 else { return }
        let cases = AnnotationTool.allCases
        let currentTool = lastAppliedState?.activeTool ?? .brush
        let currentIndex = cases.firstIndex(of: currentTool) ?? 0
        let nextIndex = ScrollWheelStepper.steppedIndex(current: currentIndex, delta: step, count: cases.count)
        callbacks.onSelectTool?(cases[nextIndex])
    }

    /// 供滚轮步进及单元测试调用：按 `step`（`+1` 下一色 / `-1` 上一色）循环切换 10 色精选调色板。
    public func stepColor(by step: Int) {
        guard step != 0 else { return }
        if let state = lastAppliedState, !state.colorControlsEnabled {
            return
        }
        let presets = AnnotationColor.presets
        guard !presets.isEmpty else { return }
        let currentColor = lastAppliedState?.color ?? .red
        let nextIndex: Int
        if let currentIndex = presets.firstIndex(where: { currentColor.isApproximatelyEqual(to: $0) }) {
            nextIndex = ScrollWheelStepper.steppedIndex(current: currentIndex, delta: step, count: presets.count)
        } else {
            nextIndex = step > 0 ? 0 : (presets.count - 1)
        }
        (callbacks.onScrollSelectColor ?? callbacks.onSelectColor)(presets[nextIndex])
    }

    /// 供悬停在描边按钮上直接滚轮切换外描边预设（「无」+ 8 色外描边首尾循环）。
    public func stepOutlineColor(by step: Int) {
        guard step != 0 else { return }
        if let state = lastAppliedState, !state.outlineControlsEnabled {
            return
        }
        let options: [AnnotationColor?] = [nil] + AnnotationColor.outlinePresets
        let current = lastAppliedState?.outlineColor
        let currentIndex = options.firstIndex(where: { opt in
            switch (opt, current) {
            case (nil, nil): return true
            case (let a?, let b?): return a.isApproximatelyEqual(to: b)
            default: return false
            }
        }) ?? 0
        let nextIndex = ScrollWheelStepper.steppedIndex(current: currentIndex, delta: step, count: options.count)
        callbacks.onScrollSelectOutline?(options[nextIndex])
    }

    public func stopAnimations() {
        colorWheelStepper.reset()
        outlineWheelStepper.reset()
        springDriver?.stop()
        if let state = lastAppliedState {
            syncColorSelectionRing(for: state.color, colorEnabled: state.colorControlsEnabled, animated: false)
        }
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopAnimations()
        }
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
    }

    public override func mouseMoved(with event: NSEvent) {
        if NSCursor.current != .arrow { NSCursor.arrow.set() }
    }

    public override func mouseExited(with event: NSEvent) {
        colorWheelStepper.reset()
        outlineWheelStepper.reset()
    }

    public override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let isMomentum = !event.momentumPhase.isEmpty
        let shouldResetPhase = event.phase == .began || event.phase == .ended || event.phase == .cancelled

        // 优先检测是否悬停在右侧扩展圆钮（荧光笔透明度 / 外描边）上：滚轮直接实时调节
        let trailingRect = convert(trailingStyleSlot.bounds, from: trailingStyleSlot).insetBy(dx: -4, dy: -6)
        if trailingRect.contains(point) {
            if lastAppliedState?.opacityControlsEnabled == true {
                let dy = event.scrollingDeltaY
                if dy != 0 {
                    callbacks.onScrollOpacity?(dy, event.hasPreciseScrollingDeltas)
                }
                return
            }
            let step = outlineWheelStepper.consume(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas,
                isMomentum: isMomentum,
                shouldResetPhase: shouldResetPhase
            )
            if step != 0 {
                stepOutlineColor(by: step)
            }
            return
        }

        let colorRect = convert(colorCapsule.bounds, from: colorCapsule)
        if colorRect.contains(point) {
            let step = colorWheelStepper.consume(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas,
                isMomentum: isMomentum,
                shouldResetPhase: shouldResetPhase
            )
            if step != 0 {
                stepColor(by: step)
            }
            return
        }

        // 其余批注工具栏空白或撤销胶囊区域吞掉滚轮，避免误触底层画布缩放/粗细调节
    }

    private func buildContent() {
        let inset = Self.innerInset

        // 胶囊 1：10 色精选调色点 + 彩虹自定义取色器 + 外描边/透明度槽位
        colorSwatches = AnnotationColor.presets.enumerated().map { idx, color in
            let btn = ColorSwatchButton(color: color, target: self, action: #selector(handleColorTap(_:)))
            btn.tag = idx
            return (color, btn)
        }
        var paletteViews: [NSView] = colorSwatches.map(\.button)
        let colorDivider = NSView()
        colorDivider.wantsLayer = true
        colorDivider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        colorDivider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            colorDivider.widthAnchor.constraint(equalToConstant: 1),
            colorDivider.heightAnchor.constraint(equalToConstant: 14),
        ])
        paletteViews.append(colorDivider)
        paletteViews.append(customColorButton)

        let outlineDivider = NSView()
        outlineDivider.wantsLayer = true
        outlineDivider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        outlineDivider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            outlineDivider.widthAnchor.constraint(equalToConstant: 1),
            outlineDivider.heightAnchor.constraint(equalToConstant: 14),
        ])
        paletteViews.append(outlineDivider)
        trailingStyleSlot.wantsLayer = true
        trailingStyleSlot.translatesAutoresizingMaskIntoConstraints = false
        trailingStyleSlot.addSubview(outlineColorButton)
        trailingStyleSlot.addSubview(opacitySwatchButton)
        opacitySwatchButton.isHidden = true
        NSLayoutConstraint.activate([
            trailingStyleSlot.widthAnchor.constraint(equalToConstant: 20),
            trailingStyleSlot.heightAnchor.constraint(equalToConstant: 20),
            outlineColorButton.centerXAnchor.constraint(equalTo: trailingStyleSlot.centerXAnchor),
            outlineColorButton.centerYAnchor.constraint(equalTo: trailingStyleSlot.centerYAnchor),
            opacitySwatchButton.centerXAnchor.constraint(equalTo: trailingStyleSlot.centerXAnchor),
            opacitySwatchButton.centerYAnchor.constraint(equalTo: trailingStyleSlot.centerYAnchor),
        ])
        paletteViews.append(trailingStyleSlot)

        let paletteStack = NSStackView(views: paletteViews)
        paletteStack.orientation = .horizontal
        paletteStack.alignment = .centerY
        paletteStack.spacing = 4
        paletteStack.translatesAutoresizingMaskIntoConstraints = false

        colorHost.wantsLayer = true
        colorHost.addSubview(paletteStack)
        colorHost.addSubview(colorSelectionRingView)
        NSLayoutConstraint.activate([
            paletteStack.leadingAnchor.constraint(equalTo: colorHost.leadingAnchor, constant: 10),
            paletteStack.trailingAnchor.constraint(equalTo: colorHost.trailingAnchor, constant: -10),
            paletteStack.topAnchor.constraint(equalTo: colorHost.topAnchor, constant: inset),
            paletteStack.bottomAnchor.constraint(equalTo: colorHost.bottomAnchor, constant: -inset),
        ])
        colorCapsule.contentView = colorHost
        colorCapsule.translatesAutoresizingMaskIntoConstraints = false
        colorCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 胶囊 3：滚轮画笔粗细调节胶囊（1–24px 无级自定义）
        strokeWidthDial.onScrollAdjust = { [weak self] delta, isPrecise in
            self?.callbacks.onScrollStrokeWidth(delta, isPrecise)
        }
        strokeWidthDial.onClickCycle = { [weak self] in
            self?.callbacks.onCycleStrokeWidth()
        }

        // 胶囊 4：撤销 / 重做
        let historyCapsule = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true
        )
        let historyStack = NSStackView(views: [undoButton, redoButton])
        historyStack.orientation = .horizontal
        historyStack.alignment = .centerY
        historyStack.spacing = 2
        historyStack.translatesAutoresizingMaskIntoConstraints = false

        let historyHost = NSView()
        historyHost.addSubview(historyStack)
        NSLayoutConstraint.activate([
            historyStack.leadingAnchor.constraint(equalTo: historyHost.leadingAnchor, constant: inset),
            historyStack.trailingAnchor.constraint(equalTo: historyHost.trailingAnchor, constant: -inset),
            historyStack.topAnchor.constraint(equalTo: historyHost.topAnchor, constant: inset),
            historyStack.bottomAnchor.constraint(equalTo: historyHost.bottomAnchor, constant: -inset),
        ])
        historyCapsule.contentView = historyHost
        historyCapsule.translatesAutoresizingMaskIntoConstraints = false
        historyCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        groupStack.orientation = .horizontal
        groupStack.alignment = .centerY
        groupStack.spacing = 6
        groupStack.addArrangedSubview(colorCapsule)
        groupStack.addArrangedSubview(strokeWidthDial)
        groupStack.addArrangedSubview(historyCapsule)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let container = NSGlassEffectContainerView()
            container.spacing = 0
            container.contentView = groupStack
            attachRoot(container)
        } else {
            attachRoot(groupStack)
        }
        #else
        attachRoot(groupStack)
        #endif

        springDriver = SpringFrameDriver(hostView: self)
        springDriver?.stiffness = 410
        springDriver?.damping = 28
    }

    private func syncColorSelectionRing(for color: AnnotationColor, colorEnabled: Bool, animated: Bool) {
        guard colorEnabled,
              let targetButton = colorSwatches.first(where: { color.isApproximatelyEqual(to: $0.color) })?.button else {
            colorSelectionRingView.setVisible(false, animated: animated)
            return
        }
        let targetFrame = colorHost.convert(targetButton.bounds, from: targetButton)
        guard targetFrame.width > 1, targetFrame.height > 1 else { return }

        let redraw: (CGRect) -> Void = { [weak self] _ in
            self?.colorSelectionRingView.needsDisplay = true
        }
        let wasVisible = colorSelectionRingView.isVisuallyVisible && !colorSelectionRingView.frame.isEmpty
        if animated && wasVisible {
            springDriver?.animate(colorSelectionRingView, to: targetFrame, onFrameApplied: redraw)
        } else {
            springDriver?.snap(colorSelectionRingView, to: targetFrame, onFrameApplied: redraw)
        }
        colorSelectionRingView.setVisible(true, animated: animated && !wasVisible)
    }

    private func attachRoot(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @objc private func handleColorTap(_ sender: NSButton) {
        let presets = AnnotationColor.presets
        guard sender.tag >= 0, sender.tag < presets.count else { return }
        callbacks.onSelectColor(presets[sender.tag])
    }

    @objc private func handleToggleColorPicker() { callbacks.onToggleColorPicker() }
    @objc private func handleToggleOutlinePopover() { callbacks.onToggleOutlinePopover?() }
    @objc private func handleToggleOpacityPopover() { callbacks.onToggleOpacityPopover?() }
    @objc private func handleUndoTap() { callbacks.onUndo() }
    @objc private func handleRedoTap() { callbacks.onRedo() }
}

// MARK: - 颜色预设圆点、120Hz 滑动选环 & 彩虹自定义色轮按钮

@MainActor
private final class ColorSelectionRingView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isVisuallyVisible: Bool {
        if let presentationOpacity = layer?.presentation()?.opacity {
            return presentationOpacity > 0.05
        }
        return alphaValue > 0.05
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 4, bounds.height > 4 else { return }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let ringRect = CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.96).cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: ringRect)
    }

    func setVisible(_ visible: Bool, animated: Bool) {
        let target: CGFloat = visible ? 1 : 0
        if visible { needsDisplay = true }
        guard animated else {
            alphaValue = target
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = visible ? 0.12 : 0.16
            animator().alphaValue = target
        }
    }
}

@MainActor
private final class ColorSwatchButton: NSButton {
    private let swatchColor: AnnotationColor
    var isSelectedSwatch = false {
        didSet {
            guard isSelectedSwatch != oldValue else { return }
            needsDisplay = true
        }
    }

    init(color: AnnotationColor, target: AnyObject?, action: Selector) {
        self.swatchColor = color
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.title = ""
        self.isBordered = false
        self.focusRingType = .none
        self.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 18),
            heightAnchor.constraint(equalToConstant: 18),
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
        let dotDiameter: CGFloat = isSelectedSwatch ? 10.5 : 12.0
        let dotRect = CGRect(
            x: center.x - dotDiameter / 2,
            y: center.y - dotDiameter / 2,
            width: dotDiameter,
            height: dotDiameter
        )
        ctx.setFillColor(swatchColor.cgColor)
        ctx.fillEllipse(in: dotRect)

        // 纯黑与纯白圆点加淡描边，在玻璃底色上边界更清晰
        if (swatchColor == .black || swatchColor == .white) && !isSelectedSwatch {
            let rim = swatchColor == .black
                ? NSColor.white.withAlphaComponent(0.36).cgColor
                : NSColor.black.withAlphaComponent(0.28).cgColor
            ctx.setStrokeColor(rim)
            ctx.setLineWidth(0.75)
            ctx.strokeEllipse(in: dotRect)
        }
    }
}

@MainActor
private final class CustomColorSwatchButton: NSButton {
    var activeCustomColor: AnnotationColor? {
        didSet {
            guard activeCustomColor != oldValue else { return }
            needsDisplay = true
        }
    }

    var isPickerOpen = false {
        didSet {
            guard isPickerOpen != oldValue else { return }
            needsDisplay = true
        }
    }

    init(target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.title = ""
        self.toolTip = L10n.string(.annotationCustomColorTooltip)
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
        let ringRadius: CGFloat = 7.2
        let segments = 24
        for i in 0..<segments {
            let start = CGFloat(i) / CGFloat(segments) * 2.0 * .pi
            let end = CGFloat(i + 1) / CGFloat(segments) * 2.0 * .pi + 0.04
            let segColor = AnnotationColor(hue: CGFloat(i) / CGFloat(segments), saturation: 0.92, brightness: 1.0)
            ctx.setStrokeColor(segColor.cgColor)
            ctx.setLineWidth(2.4)
            ctx.addArc(center: center, radius: ringRadius, startAngle: start, endAngle: end, clockwise: false)
            ctx.strokePath()
        }

        if let custom = activeCustomColor {
            let dotRect = CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)
            ctx.setFillColor(custom.cgColor)
            ctx.fillEllipse(in: dotRect)
        }

        if isPickerOpen || activeCustomColor != nil {
            let outer = CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.3)
            ctx.strokeEllipse(in: outer)
        }
    }
}

/// 工具栏内紧凑的「外描边 / 外边框」入口圆环：
/// 无描边时呈现柔和斜杠环，启用描边后以实色粗环 + 中心主色点直观呈现内外配色对比，支持单击展开子面板与悬停滚轮秒切。
@MainActor
private final class OutlineSwatchButton: NSButton {
    var fillPreviewColor: AnnotationColor = .red {
        didSet {
            if fillPreviewColor != oldValue { needsDisplay = true }
        }
    }

    var outlineColor: AnnotationColor? {
        didSet {
            if outlineColor != oldValue { needsDisplay = true }
        }
    }

    var isPopoverOpen = false {
        didSet {
            if isPopoverOpen != oldValue { needsDisplay = true }
        }
    }

    init(target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.title = ""
        self.toolTip = L10n.string(.annotationOutlineTooltip)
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

        if let outlineColor {
            // 开启外描边：外圈粗环显示描边色 + 中心圆点显示主色，直观呈现“黑字配白边”等真实配色效果
            let ringRadius: CGFloat = 6.6
            let ringRect = CGRect(
                x: center.x - ringRadius,
                y: center.y - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            )
            if outlineColor == .black {
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
                ctx.setLineWidth(3.6)
                ctx.strokeEllipse(in: ringRect)
            }
            ctx.setStrokeColor(outlineColor.cgColor)
            ctx.setLineWidth(2.6)
            ctx.strokeEllipse(in: ringRect)

            let innerDot = CGRect(x: center.x - 3.6, y: center.y - 3.6, width: 7.2, height: 7.2)
            ctx.setFillColor(fillPreviewColor.cgColor)
            ctx.fillEllipse(in: innerDot)
        } else {
            // 关闭外描边：淡白空心环 + 细斜杠
            let ringRadius: CGFloat = 6.2
            let ringRect = CGRect(
                x: center.x - ringRadius,
                y: center.y - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            )
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.58).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: ringRect)

            let offset = ringRadius * 0.65
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.58).cgColor)
            ctx.setLineWidth(1.3)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: center.x - offset, y: center.y + offset))
            ctx.addLine(to: CGPoint(x: center.x + offset, y: center.y - offset))
            ctx.strokePath()
        }

        if isPopoverOpen {
            let outer = CGRect(x: center.x - 9.2, y: center.y - 9.2, width: 18.4, height: 18.4)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.3)
            ctx.strokeEllipse(in: outer)
        }
    }
}

/// 荧光笔激活/选中时在右侧固定槽位呈现的「不透明度」入口钮：
/// 底层棋盘格 + 当前不透明度实色叠层，直观反馈通透度，支持单击展开子面板与悬停滚轮直接调透明度。
@MainActor
private final class OpacitySwatchButton: NSButton {
    var tintColor: AnnotationColor = .yellow {
        didSet {
            if tintColor != oldValue { needsDisplay = true }
        }
    }

    var opacityValue: AnnotationHighlighterOpacity = .default {
        didSet {
            if opacityValue != oldValue { needsDisplay = true }
        }
    }

    var isPopoverOpen = false {
        didSet {
            if isPopoverOpen != oldValue { needsDisplay = true }
        }
    }

    init(target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.title = ""
        self.toolTip = L10n.string(.annotationOpacityTooltip)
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
        let r: CGFloat = 6.8
        let circle = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        let clipPath = CGPath(ellipseIn: circle, transform: nil)

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()

        // 棋盘格底纹
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.fill(circle)
        let cell: CGFloat = 3.4
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.38).cgColor)
        for row in 0..<5 {
            for col in 0..<5 where (row + col) % 2 == 0 {
                ctx.fill(CGRect(
                    x: circle.minX + CGFloat(col) * cell,
                    y: circle.minY + CGFloat(row) * cell,
                    width: cell,
                    height: cell
                ))
            }
        }

        // 当前荧光笔不透明度叠加层
        ctx.setFillColor(tintColor.nsColor.withAlphaComponent(opacityValue.alpha).cgColor)
        ctx.fill(circle)
        ctx.restoreGState()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(isPopoverOpen ? 0.96 : 0.72).cgColor)
        ctx.setLineWidth(isPopoverOpen ? 1.5 : 1.1)
        ctx.strokeEllipse(in: circle)

        if isPopoverOpen {
            let outer = CGRect(x: center.x - 9.2, y: center.y - 9.2, width: 18.4, height: 18.4)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: outer)
        }
    }
}
