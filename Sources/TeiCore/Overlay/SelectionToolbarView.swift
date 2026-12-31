import AppKit

/// 选区底部浮动的紧凑一级液态玻璃操作栏：
/// `( ▢ 圆角 )  [ 🖱 ✎ 🖍 ↗ ▢ ○ ▦ T ① 🔍 ]  [ 📌 ⬇ ◉ 文 | ⧉ 复制 ]  ( ✕ )`
/// - 高频批注工具全部前置到一级栏，单击任意工具直接开画并顺滑展开下方紧凑样式栏，再次单击同一工具收起退出批注；
/// - 批注工具组与主操作组均支持悬停滚轮 120Hz 弹簧滑动切换。
@MainActor
public final class SelectionToolbarView: NSView {
    public static let pillHeight: CGFloat = 34
    private static let innerInset: CGFloat = 4
    private static let innerButtonHeight: CGFloat = 26

    public struct Callbacks {
        public let onToggleAnnotation: () -> Void
        public let onSelectAnnotationTool: ((AnnotationTool) -> Void)?
        public let onScrollCapture: () -> Void
        public let onRecordScreen: () -> Void
        public let onRecognizeText: () -> Void
        public let onCopy: () -> Void
        public let onPin: () -> Void
        public let onCancel: () -> Void
        public let onCornerScroll: (_ delta: CGFloat, _ isPrecise: Bool) -> Void
        public let onCornerCycle: () -> Void

        public init(
            onToggleAnnotation: @escaping () -> Void = {},
            onSelectAnnotationTool: ((AnnotationTool) -> Void)? = nil,
            onScrollCapture: @escaping () -> Void,
            onRecordScreen: @escaping () -> Void,
            onRecognizeText: @escaping () -> Void,
            onCopy: @escaping () -> Void,
            onPin: @escaping () -> Void,
            onCancel: @escaping () -> Void,
            onCornerScroll: @escaping (_ delta: CGFloat, _ isPrecise: Bool) -> Void,
            onCornerCycle: @escaping () -> Void
        ) {
            self.onToggleAnnotation = onToggleAnnotation
            self.onSelectAnnotationTool = onSelectAnnotationTool
            self.onScrollCapture = onScrollCapture
            self.onRecordScreen = onRecordScreen
            self.onRecognizeText = onRecognizeText
            self.onCopy = onCopy
            self.onPin = onPin
            self.onCancel = onCancel
            self.onCornerScroll = onCornerScroll
            self.onCornerCycle = onCornerCycle
        }
    }

    private let callbacks: Callbacks
    private let groupStack = NSStackView()
    private let cornerDial = CornerRadiusDialView(height: SelectionToolbarView.pillHeight)

    private let toolsCapsule = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: true)
    private let toolsContentHost = NSView()
    private let activeToolLensView = SliderLensView(emphasis: .active)
    private let toolHoverLensView = SliderLensView(emphasis: .hover)
    private var toolButtons: [(tool: AnnotationTool, button: LiquidGlassButton)] = []
    private weak var hoveredToolButton: LiquidGlassButton?
    private var toolWheelStepper = ScrollWheelStepper()
    private var isAnnotationEnabled = false
    private var activeAnnotationTool: AnnotationTool = .brush

    private let actionsContentHost = NSView()
    private let sliderLensView = SliderLensView()
    private var actionButtons: [LiquidGlassButton] = []
    private weak var hoveredActionButton: LiquidGlassButton?
    private var wheelSelectedActionIndex: Int?
    private var actionWheelStepper = ScrollWheelStepper()

    private var springDriver: SpringFrameDriver?
    private var trackingAreaRef: NSTrackingArea?
    private var cachedPreferredSize: CGSize?
    private var lastLayoutSize: CGSize = .zero

    public init(callbacks: Callbacks) {
        self.callbacks = callbacks
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        appearance = NSAppearance(named: .darkAqua)
        buildContent()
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

    public func updateCornerDisplay(ratio: CGFloat, radiusPoints: CGFloat, isCircle: Bool) {
        let textChanged = cornerDial.updateDisplay(ratio: ratio, radiusPoints: radiusPoints, isCircle: isCircle)
        if textChanged {
            cachedPreferredSize = nil
        }
    }

    public func setAnnotationActive(_ active: Bool) {
        updateAnnotationState(isEnabled: active, activeTool: activeAnnotationTool)
    }

    public func updateAnnotationState(isEnabled: Bool, activeTool: AnnotationTool) {
        let stateChanged = (isEnabled != isAnnotationEnabled) || (activeTool != activeAnnotationTool)
        guard stateChanged else { return }
        let shouldAnimate = !isHidden && isAnnotationEnabled && isEnabled && !activeToolLensView.frame.isEmpty
        isAnnotationEnabled = isEnabled
        activeAnnotationTool = activeTool

        for entry in toolButtons {
            entry.button.isActive = isEnabled && (entry.tool == activeTool)
        }
        syncActiveToolIndicator(animated: shouldAnimate)
    }

    public func stopAnimations() {
        hoveredToolButton = nil
        hoveredActionButton = nil
        wheelSelectedActionIndex = nil
        toolWheelStepper.reset()
        actionWheelStepper.reset()
        toolHoverLensView.setVisible(false, animated: false)
        sliderLensView.setVisible(false, animated: false)
        springDriver?.stop()
        syncActiveToolIndicator(animated: false)
    }

    /// 悬停在一级栏批注工具组上滚轮循环切换 10 项批注工具（未开批注时首滚自动切入批注）。
    public func stepAnnotationTool(by step: Int) {
        guard step != 0 else { return }
        let cases = AnnotationTool.allCases
        let currentIdx = isAnnotationEnabled
            ? (cases.firstIndex(of: activeAnnotationTool) ?? 0)
            : (step > 0 ? (cases.count - 1) : 0)
        let nextIdx = ScrollWheelStepper.steppedIndex(current: currentIdx, delta: step, count: cases.count)
        clearToolHover()
        callbacks.onSelectAnnotationTool?(cases[nextIdx])
    }

    /// 悬停在主操作组（贴图/长截屏/录屏/识字/复制）上时滚轮逐格滑动高亮，原地单击或按回车直接触发。
    public func stepHighlightedAction(by step: Int) {
        guard step != 0, !actionButtons.isEmpty else { return }
        let currentIdx: Int
        if let wheelIdx = wheelSelectedActionIndex {
            currentIdx = wheelIdx
        } else if let hovered = hoveredActionButton,
                  let idx = actionButtons.firstIndex(where: { $0 === hovered }) {
            currentIdx = idx
        } else {
            currentIdx = step > 0 ? (actionButtons.count - 1) : 0
        }
        let nextIdx = ScrollWheelStepper.steppedIndex(current: currentIdx, delta: step, count: actionButtons.count)
        wheelSelectedActionIndex = nextIdx
        activateActionHover(on: actionButtons[nextIdx])
    }

    /// 若当前通过滚轮在主操作组选中了某项按钮，执行它并返回 `true`。
    @discardableResult
    public func triggerWheelHighlightedAction() -> Bool {
        guard let idx = wheelSelectedActionIndex, idx >= 0, idx < actionButtons.count else { return false }
        wheelSelectedActionIndex = nil
        actionButtons[idx].performClick(nil)
        return true
    }

    public override func layout() {
        super.layout()
        if bounds.size != lastLayoutSize || (isAnnotationEnabled && activeToolLensView.frame.isEmpty) {
            lastLayoutSize = bounds.size
            toolsContentHost.layoutSubtreeIfNeeded()
            syncActiveToolIndicator(animated: false)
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
        wheelSelectedActionIndex = nil
        syncHover(from: event)
    }

    public override func mouseMoved(with event: NSEvent) {
        if NSCursor.current != .arrow { NSCursor.arrow.set() }
        wheelSelectedActionIndex = nil
        syncHover(from: event)
    }

    public override func mouseExited(with event: NSEvent) {
        wheelSelectedActionIndex = nil
        toolWheelStepper.reset()
        actionWheelStepper.reset()
        clearToolHover()
        clearActionHover()
    }

    public override func scrollWheel(with event: NSEvent) {
        let isMomentum = !event.momentumPhase.isEmpty
        let shouldResetPhase = event.phase == .began || event.phase == .ended || event.phase == .cancelled

        let pointInTools = toolsContentHost.convert(event.locationInWindow, from: nil)
        if toolsContentHost.bounds.insetBy(dx: -4, dy: -4).contains(pointInTools) {
            let step = toolWheelStepper.consume(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas,
                isMomentum: isMomentum,
                shouldResetPhase: shouldResetPhase
            )
            if step != 0 {
                stepAnnotationTool(by: step)
            }
            return
        }

        let pointInActions = actionsContentHost.convert(event.locationInWindow, from: nil)
        if actionsContentHost.bounds.insetBy(dx: -4, dy: -4).contains(pointInActions) {
            let step = actionWheelStepper.consume(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas,
                isMomentum: isMomentum,
                shouldResetPhase: shouldResetPhase
            )
            if step != 0 {
                stepHighlightedAction(by: step)
            }
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        if wheelSelectedActionIndex != nil,
           let currentEvent = NSApp.currentEvent,
           currentEvent.type == .leftMouseDown {
            let localPoint = convert(point, from: superview)
            let hostRect = convert(actionsContentHost.bounds, from: actionsContentHost)
            if hostRect.contains(localPoint) {
                return self
            }
        }
        return super.hitTest(point)
    }

    public override func mouseDown(with event: NSEvent) {
        guard wheelSelectedActionIndex != nil else {
            super.mouseDown(with: event)
            return
        }
        sliderLensView.setPressed(true)
    }

    public override func mouseUp(with event: NSEvent) {
        guard wheelSelectedActionIndex != nil else {
            super.mouseUp(with: event)
            return
        }
        sliderLensView.setPressed(false)
        _ = triggerWheelHighlightedAction()
    }

    private func buildContent() {
        let inset = Self.innerInset

        // 胶囊 0：左侧圆角滚轮胶囊
        cornerDial.onScrollAdjust = { [weak self] delta, isPrecise in
            self?.callbacks.onCornerScroll(delta, isPrecise)
        }
        cornerDial.onClickCycle = { [weak self] in
            self?.callbacks.onCornerCycle()
        }

        // 胶囊 1：前置批注工具组（全部 10 项批注工具一键直达，悬停滚轮 120Hz 滑动切换）
        toolButtons = AnnotationTool.allCases.enumerated().map { idx, tool in
            let btn = LiquidGlassButton(
                symbolName: tool.symbolName,
                title: nil,
                toolTip: L10n.string(tool.tooltipKey),
                isPrimary: false,
                height: Self.innerButtonHeight,
                usesSharedSlider: true,
                usesExternalActiveIndicator: true,
                target: self,
                action: #selector(handleAnnotationToolTap(_:))
            )
            btn.tag = idx
            bindToolSlider(to: btn)
            return (tool, btn)
        }
        let toolsStack = NSStackView(views: toolButtons.map(\.button))
        toolsStack.orientation = .horizontal
        toolsStack.alignment = .centerY
        toolsStack.spacing = 2
        toolsStack.translatesAutoresizingMaskIntoConstraints = false

        toolsContentHost.wantsLayer = true
        toolsContentHost.addSubview(activeToolLensView)
        toolsContentHost.addSubview(toolHoverLensView)
        toolsContentHost.addSubview(toolsStack)
        NSLayoutConstraint.activate([
            toolsStack.leadingAnchor.constraint(equalTo: toolsContentHost.leadingAnchor, constant: inset),
            toolsStack.trailingAnchor.constraint(equalTo: toolsContentHost.trailingAnchor, constant: -inset),
            toolsStack.topAnchor.constraint(equalTo: toolsContentHost.topAnchor, constant: inset),
            toolsStack.bottomAnchor.constraint(equalTo: toolsContentHost.bottomAnchor, constant: -inset),
        ])
        toolsCapsule.contentView = toolsContentHost
        toolsCapsule.translatesAutoresizingMaskIntoConstraints = false
        toolsCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 胶囊 2：紧凑动作组（贴图 / 长截屏 / 录屏 / 识字 图标紧凑排布 + 分割线 + 主按钮「复制」）
        let actionsCapsule = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true
        )

        let pinBtn = LiquidGlassButton(
            symbolName: "pin",
            title: nil,
            toolTip: L10n.string(.toolbarPinTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: true,
            target: self,
            action: #selector(handlePinTap)
        )
        let scrollBtn = LiquidGlassButton(
            symbolName: "arrow.down.to.line",
            title: nil,
            toolTip: L10n.string(.toolbarScrollCaptureTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: true,
            target: self,
            action: #selector(handleScrollCaptureTap)
        )
        let recordBtn = LiquidGlassButton(
            symbolName: "record.circle",
            title: nil,
            toolTip: L10n.string(.toolbarRecordTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: true,
            target: self,
            action: #selector(handleRecordScreenTap)
        )
        let ocrBtn = LiquidGlassButton(
            symbolName: "text.viewfinder",
            title: nil,
            toolTip: L10n.string(.toolbarOCRTooltip),
            isPrimary: false,
            height: Self.innerButtonHeight,
            usesSharedSlider: true,
            target: self,
            action: #selector(handleRecognizeTextTap)
        )
        let copyBtn = LiquidGlassButton(
            symbolName: "doc.on.doc",
            title: L10n.string(.toolbarCopy),
            toolTip: L10n.string(.toolbarCopyTooltip),
            isPrimary: true,
            height: Self.innerButtonHeight,
            horizontalPadding: 9,
            usesSharedSlider: true,
            target: self,
            action: #selector(handleCopyTap)
        )
        self.actionButtons = [pinBtn, scrollBtn, recordBtn, ocrBtn, copyBtn]
        actionButtons.forEach { bindActionSlider(to: $0) }

        let actionDivider = NSView()
        actionDivider.wantsLayer = true
        actionDivider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        actionDivider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            actionDivider.widthAnchor.constraint(equalToConstant: 1),
            actionDivider.heightAnchor.constraint(equalToConstant: 14),
        ])

        let actionsStack = NSStackView(views: [pinBtn, scrollBtn, recordBtn, ocrBtn, actionDivider, copyBtn])
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 2
        actionsStack.setCustomSpacing(5, after: ocrBtn)
        actionsStack.setCustomSpacing(5, after: actionDivider)
        actionsStack.translatesAutoresizingMaskIntoConstraints = false

        actionsContentHost.wantsLayer = true
        actionsContentHost.addSubview(sliderLensView)
        actionsContentHost.addSubview(actionsStack)
        NSLayoutConstraint.activate([
            actionsStack.leadingAnchor.constraint(equalTo: actionsContentHost.leadingAnchor, constant: inset),
            actionsStack.trailingAnchor.constraint(equalTo: actionsContentHost.trailingAnchor, constant: -inset),
            actionsStack.topAnchor.constraint(equalTo: actionsContentHost.topAnchor, constant: inset),
            actionsStack.bottomAnchor.constraint(equalTo: actionsContentHost.bottomAnchor, constant: -inset),
        ])
        actionsCapsule.contentView = actionsContentHost
        actionsCapsule.translatesAutoresizingMaskIntoConstraints = false
        actionsCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight).isActive = true

        // 胶囊 3：纯净液态玻璃正圆关闭球
        let closeCapsule = LiquidGlassSurfaceView(
            isCapsule: true,
            style: .regular,
            isInteractive: true,
            tintColor: nil
        )
        let closeButton = LiquidGlassButton(
            symbolName: "xmark",
            title: nil,
            toolTip: L10n.string(.toolbarCancelTooltip),
            isPrimary: false,
            isDestructive: true,
            height: Self.pillHeight,
            usesSharedSlider: false,
            target: self,
            action: #selector(handleCancelTap)
        )
        closeCapsule.contentView = closeButton
        closeCapsule.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            closeCapsule.widthAnchor.constraint(equalToConstant: Self.pillHeight),
            closeCapsule.heightAnchor.constraint(equalToConstant: Self.pillHeight),
        ])

        groupStack.orientation = .horizontal
        groupStack.alignment = .centerY
        groupStack.spacing = 6
        groupStack.addArrangedSubview(cornerDial)
        groupStack.addArrangedSubview(toolsCapsule)
        groupStack.addArrangedSubview(actionsCapsule)
        groupStack.addArrangedSubview(closeCapsule)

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
        springDriver?.stiffness = 400
        springDriver?.damping = 27
    }

    private func syncActiveToolIndicator(animated: Bool) {
        guard isAnnotationEnabled,
              let targetButton = toolButtons.first(where: { $0.tool == activeAnnotationTool })?.button else {
            activeToolLensView.setVisible(false, animated: animated)
            return
        }
        let targetFrame = toolsContentHost.convert(targetButton.bounds, from: targetButton)
        guard targetFrame.width > 1, targetFrame.height > 1 else { return }
        let redraw: (CGRect) -> Void = { [weak self] _ in self?.activeToolLensView.needsDisplay = true }
        if animated && !activeToolLensView.frame.isEmpty {
            springDriver?.animate(activeToolLensView, to: targetFrame, onFrameApplied: redraw)
        } else {
            springDriver?.snap(activeToolLensView, to: targetFrame, onFrameApplied: redraw)
        }
        activeToolLensView.setVisible(true, animated: false)
    }

    private func bindToolSlider(to button: LiquidGlassButton) {
        button.onHoverChanged = { [weak self] target, hovered in
            guard let self else { return }
            if hovered {
                self.activateToolHover(on: target)
            } else if self.hoveredToolButton === target {
                self.clearToolHoverIfOutside()
            }
        }
        button.onPressChanged = { [weak self] target, pressed in
            guard let self, self.hoveredToolButton === target else { return }
            self.toolHoverLensView.setPressed(pressed)
        }
    }

    private func bindActionSlider(to button: LiquidGlassButton) {
        button.onHoverChanged = { [weak self] target, hovered in
            guard let self else { return }
            if hovered {
                self.activateActionHover(on: target)
            } else if self.hoveredActionButton === target {
                self.clearActionHoverIfOutside()
            }
        }
        button.onPressChanged = { [weak self] target, pressed in
            guard let self, self.hoveredActionButton === target else { return }
            self.sliderLensView.setPressed(pressed)
        }
    }

    private func syncHover(from event: NSEvent) {
        let pointInTools = toolsContentHost.convert(event.locationInWindow, from: nil)
        if toolsContentHost.bounds.contains(pointInTools) {
            clearActionHover()
            for entry in toolButtons {
                let rect = toolsContentHost.convert(entry.button.bounds, from: entry.button)
                if rect.contains(pointInTools) {
                    activateToolHover(on: entry.button)
                    return
                }
            }
            return
        }
        clearToolHover()

        let pointInActions = actionsContentHost.convert(event.locationInWindow, from: nil)
        guard actionsContentHost.bounds.contains(pointInActions) else {
            clearActionHover()
            return
        }
        var nearestButton: LiquidGlassButton?
        var minDistance = CGFloat.greatestFiniteMagnitude
        for button in actionButtons {
            let rect = actionsContentHost.convert(button.bounds, from: button)
            if rect.contains(pointInActions) {
                activateActionHover(on: button)
                return
            }
            let distance = abs(pointInActions.x - rect.midX)
            if distance < minDistance {
                minDistance = distance
                nearestButton = button
            }
        }
        if let nearestButton {
            activateActionHover(on: nearestButton)
        }
    }

    private func clearToolHoverIfOutside() {
        guard let window else { clearToolHover(); return }
        let pt = toolsContentHost.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if !toolsContentHost.bounds.contains(pt) {
            clearToolHover()
        }
    }

    private func clearActionHoverIfOutside() {
        guard let window else { clearActionHover(); return }
        let pt = actionsContentHost.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if !actionsContentHost.bounds.contains(pt) {
            clearActionHover()
        }
    }

    private func activateToolHover(on target: LiquidGlassButton) {
        guard hoveredToolButton !== target else { return }
        let shouldSlide = hoveredToolButton != nil || toolHoverLensView.isVisuallyVisible
        hoveredToolButton = target
        let targetFrame = toolsContentHost.convert(target.bounds, from: target)
        let redraw: (CGRect) -> Void = { [weak self] _ in self?.toolHoverLensView.needsDisplay = true }
        if shouldSlide {
            springDriver?.animate(toolHoverLensView, to: targetFrame, onFrameApplied: redraw)
        } else {
            springDriver?.snap(toolHoverLensView, to: targetFrame, onFrameApplied: redraw)
        }
        toolHoverLensView.setVisible(true, animated: true)
    }

    private func clearToolHover() {
        guard hoveredToolButton != nil || toolHoverLensView.isVisuallyVisible else { return }
        hoveredToolButton = nil
        toolHoverLensView.setVisible(false, animated: true)
    }

    private func activateActionHover(on target: LiquidGlassButton) {
        guard hoveredActionButton !== target else { return }
        let shouldSlide = hoveredActionButton != nil || sliderLensView.isVisuallyVisible
        hoveredActionButton = target
        let targetFrame = actionsContentHost.convert(target.bounds, from: target)
        let redraw: (CGRect) -> Void = { [weak self] _ in self?.sliderLensView.needsDisplay = true }
        if shouldSlide {
            springDriver?.animate(sliderLensView, to: targetFrame, onFrameApplied: redraw)
        } else {
            springDriver?.snap(sliderLensView, to: targetFrame, onFrameApplied: redraw)
        }
        sliderLensView.setVisible(true, animated: true)
    }

    private func clearActionHover() {
        guard hoveredActionButton != nil else { return }
        hoveredActionButton = nil
        sliderLensView.setVisible(false, animated: true)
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

    @objc private func handleAnnotationToolTap(_ sender: NSButton) {
        let cases = AnnotationTool.allCases
        guard sender.tag >= 0, sender.tag < cases.count else { return }
        if let onSelect = callbacks.onSelectAnnotationTool {
            onSelect(cases[sender.tag])
        } else {
            callbacks.onToggleAnnotation()
        }
    }

    @objc private func handleScrollCaptureTap() { callbacks.onScrollCapture() }
    @objc private func handleRecordScreenTap() { callbacks.onRecordScreen() }
    @objc private func handleRecognizeTextTap() { callbacks.onRecognizeText() }
    @objc private func handleCopyTap() { callbacks.onCopy() }
    @objc private func handlePinTap() { callbacks.onPin() }
    @objc private func handleCancelTap() { callbacks.onCancel() }
}
