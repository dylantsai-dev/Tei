import AppKit
import QuartzCore

/// 截屏选区画布视图：串联几何交互、120Hz 滚轮缩放、120Hz 圆角/正圆过渡与纯 GPU 图层合成渲染。
@MainActor
public final class SelectionCanvasView: NSView {
    private enum CursorKind: Equatable {
        case arrow
        case openHand
        case closedHand
        case crosshair
        case iBeam
        case handle(SelectionHandle)
    }

    private struct OverlayRenderState: Equatable {
        let bounds: CGRect
        let alignedRect: CGRect?
        let radius: CGFloat
        let showHandles: Bool
        let glow: CGFloat

        func isVisuallyEquivalent(to other: OverlayRenderState) -> Bool {
            bounds == other.bounds
                && alignedRect == other.alignedRect
                && showHandles == other.showHandles
                && abs(radius - other.radius) < 0.05
                && abs(glow - other.glow) < 0.002
        }
    }

    private let snapshot: CapturedDisplay
    private let detectedWindows: [DetectedSnapRegion]
    private let elementProbe: AccessibilityElementProbe
    private let isOverToolbar: (_ localPoint: CGPoint) -> Bool
    private let onTriggerWheelToolbarAction: () -> Bool
    private let onAnnotationSettingsChanged: (AnnotationSettings) -> Void
    private let onChromeUpdate: (SelectionChromeState) -> Void
    private let onComplete: (SelectionOutcome) -> Void

    private var engine = SelectionInteractionEngine()
    private var annotationSession: AnnotationSession
    private var lastPersistedAnnotationSettings: AnnotationSettings
    private let annotationLayerController: AnnotationLayerController
    private var activeTextEditor: AnnotationTextEditor?
    private var editingTextItemID: UUID?
    private var lastAnnotationPoint: CGPoint?
    private struct WheelRotateLatch {
        let itemID: UUID
        let anchorPoint: CGPoint
    }
    private var wheelRotateLatch: WheelRotateLatch?
    private var lastRotateAnchorClick: (itemID: UUID, anchorPoint: CGPoint, timestamp: TimeInterval)?
    private var wheelRotateHideTask: Task<Void, Never>?
    private var isHoveringRotateHandle = false
    private var textScaleAnimator: AnnotationTextScaleAnimator?
    private var liveTextScaleItemID: UUID?
    private var liveTextVisualFontSize: CGFloat?
    private var zoomController: SelectionZoomController?
    private var cornerAnimator: CornerRadiusAnimator?
    private var dragMotionController: SelectionDragMotionController?
    private var snapPreviewAnimator: SnapPreviewAnimator?

    private var hoveredSnapCandidates: [DetectedSnapRegion] = []
    private var hoveredSnapIndex: Int = 0
    private var latestAXElements: [DetectedSnapRegion] = []
    private var latestAXWindowNumber: Int?
    private var lastHoverPoint: CGPoint?
    private var preferWindowOnlySnap = false
    private var userSteppedSnapLevel = false
    private var snapWheelStepper = ScrollWheelStepper()
    private var snapLevelBadgeText: String?
    private var snapLevelBadgeHideTask: Task<Void, Never>?
    private var pendingSnapRect: CGRect?
    private var pendingMouseDownPoint: CGPoint?

    private let rootLayer = CALayer()
    private let snapshotLayer = CALayer()
    private let maskLayer = CAShapeLayer()
    private let outerGlowLayer = CAShapeLayer()
    private let innerGlowLayer = CAShapeLayer()
    private let borderContrastLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let bracketsContrastLayer = CAShapeLayer()
    private let bracketsLayer = CAShapeLayer()
    private let brushPreviewContrastLayer = CAShapeLayer()
    private let brushPreviewLayer = CAShapeLayer()
    private var brushPreviewHideTask: Task<Void, Never>?
    private var showStrokeWidthHUD = false
    private var counterNumberStepper = ScrollWheelStepper()
    private var counterBadgeHUDText: String?
    private var counterBadgeHUDHideTask: Task<Void, Never>?
    private var opacityHUDText: String?
    private var opacityHUDHideTask: Task<Void, Never>?
    private var magnifierZoomHUDText: String?
    private var magnifierZoomHUDHideTask: Task<Void, Never>?
    private var magnifierCornerHUDText: String?
    private var magnifierCornerHUDHideTask: Task<Void, Never>?
    private var lastLayerBounds: CGRect = .zero
    private var lastRenderState: OverlayRenderState?

    private var renderedRect: CGRect = .zero
    private var zoomGlow: CGFloat = 0
    private var cornerGlow: CGFloat = 0
    private var dragLiftGlow: CGFloat = 0
    private var snapGlow: CGFloat = 0
    private var cornerRatio: CGFloat = 0
    private var isCircleMode = false
    private var activeScalePercent: Int?
    private var showCornerHUD = false
    private var lastDragPoint: CGPoint?
    private var trackingAreaRef: NSTrackingArea?
    private var lastCursorKind: CursorKind?
    private var lastAppliedCursor: NSCursor?

    public init(
        snapshot: CapturedDisplay,
        detectedWindows: [DetectedSnapRegion] = [],
        initialAnnotationSettings: AnnotationSettings = .default,
        isOverToolbar: @escaping (_ localPoint: CGPoint) -> Bool,
        onTriggerWheelToolbarAction: @escaping () -> Bool = { false },
        onAnnotationSettingsChanged: @escaping (AnnotationSettings) -> Void = { _ in },
        onChromeUpdate: @escaping (SelectionChromeState) -> Void,
        onComplete: @escaping (SelectionOutcome) -> Void
    ) {
        self.snapshot = snapshot
        self.detectedWindows = detectedWindows
        self.elementProbe = AccessibilityElementProbe(displayFrame: snapshot.frame)
        self.isOverToolbar = isOverToolbar
        self.onTriggerWheelToolbarAction = onTriggerWheelToolbarAction
        self.onAnnotationSettingsChanged = onAnnotationSettingsChanged
        self.onChromeUpdate = onChromeUpdate
        self.onComplete = onComplete
        self.annotationSession = AnnotationSession(settings: initialAnnotationSettings)
        self.lastPersistedAnnotationSettings = initialAnnotationSettings
        self.annotationLayerController = AnnotationLayerController(
            snapshotImage: snapshot.image,
            scaleFactor: snapshot.scaleFactor
        )
        super.init(frame: CGRect(origin: .zero, size: snapshot.frame.size))

        setupLayerPipeline()

        self.zoomController = SelectionZoomController(hostView: self) { [weak self] frame in
            self?.applyZoomFrame(frame)
        }
        self.cornerAnimator = CornerRadiusAnimator(hostView: self) { [weak self] output in
            self?.applyCornerOutput(output)
        }
        self.dragMotionController = SelectionDragMotionController(hostView: self) { [weak self] frame in
            self?.applyDragMotionFrame(frame)
        }
        self.snapPreviewAnimator = SnapPreviewAnimator(hostView: self) { [weak self] frame in
            self?.applySnapPreviewFrame(frame)
        }
        self.textScaleAnimator = AnnotationTextScaleAnimator(hostView: self) { [weak self] frame in
            self?.applyTextScaleFrame(frame)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var acceptsFirstResponder: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}

    public override func layout() {
        super.layout()
        guard lastLayerBounds != bounds else { return }
        syncLayerFrames()
        syncOverlayLayers(force: true)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            persistAnnotationSettingsIfChanged()
            elementProbe.cancel()
            snapPreviewAnimator?.stop()
            snapLevelBadgeHideTask?.cancel()
            snapLevelBadgeHideTask = nil
            zoomController?.stopAndCaptureCurrentRect()
            cornerAnimator?.stop()
            dragMotionController?.stopAndCaptureCurrentRect()
            hideBrushSizePreviewImmediately()
            clearCounterNumberHUD()
            clearOpacityHUD()
            clearMagnifierZoomHUD()
            clearMagnifierCornerHUD()
            stopLiveTextScaleAnimation(finalize: false)
            clearWheelRotateLatch(emitUpdate: false)
            dismissActiveTextEditor(commit: false)
            annotationLayerController.releaseTransientResources()
            if window != nil {
                snapshotLayer.contents = nil
            }
            lastCursorKind = nil
            lastAppliedCursor = nil
        } else if snapshotLayer.contents == nil {
            snapshotLayer.contents = snapshot.image
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        refreshInitialAutoSnap()
    }

    public func refreshInitialAutoSnap() {
        guard !engine.hasSelection, !engine.isInteracting, pendingSnapRect == nil else { return }
        let globalMouse = NSEvent.mouseLocation
        let point = CGPoint(
            x: globalMouse.x - snapshot.frame.origin.x,
            y: globalMouse.y - snapshot.frame.origin.y
        )
        if bounds.contains(point) {
            updateAutoSnapHover(at: point)
        }
    }

    public func triggerAction(_ action: CaptureAction) {
        finish(with: action)
    }

    public func cancelCapture() {
        persistAnnotationSettingsIfChanged()
        clearAutoSnapPreview()
        clearCounterNumberHUD()
        clearOpacityHUD()
        clearMagnifierZoomHUD()
        clearMagnifierCornerHUD()
        stopLiveTextScaleAnimation(finalize: false)
        clearWheelRotateLatch(emitUpdate: false)
        dismissActiveTextEditor(commit: false)
        annotationSession.cancelDraft()
        zoomController?.stopAndCaptureCurrentRect()
        cornerAnimator?.stop()
        dragMotionController?.stopAndCaptureCurrentRect()
        onComplete(.cancelled)
    }

    public func toggleAnnotationMode() {
        guard engine.hasSelection else { return }
        stopLiveTextScaleAnimation(finalize: true)
        clearWheelRotateLatch(emitUpdate: false)
        dismissActiveTextEditor(commit: true)
        annotationSession.toggleEnabled()
        annotationLayerController.updateDraft(nil)
        refreshAnnotationSelectionOverlay()
        emitChromeUpdate()
        refreshCursorAtCurrentMouse()
    }

    public func toggleOrSelectAnnotationTool(_ tool: AnnotationTool) {
        guard engine.hasSelection else { return }
        if annotationSession.isEnabled && annotationSession.activeTool == tool {
            toggleAnnotationMode()
        } else {
            selectAnnotationTool(tool)
        }
    }

    public func selectAnnotationTool(_ tool: AnnotationTool) {
        guard engine.hasSelection else { return }
        stopLiveTextScaleAnimation(finalize: true)
        clearWheelRotateLatch(emitUpdate: false)
        dismissActiveTextEditor(commit: true)
        annotationSession.selectTool(tool)
        annotationLayerController.updateDraft(nil)
        refreshAnnotationSelectionOverlay()
        emitChromeUpdate()
        refreshCursorAtCurrentMouse()
    }

    public func selectAnnotationColor(
        _ color: AnnotationColor,
        closePicker: Bool = true,
        coalesceUndo: Bool? = nil
    ) {
        let shouldCoalesce = coalesceUndo ?? !closePicker
        let updatedItems = annotationSession.applyColor(color, coalesceUndo: shouldCoalesce)
        if closePicker {
            annotationSession.isColorPickerOpen = false
        }
        annotationSession.isOutlinePopoverOpen = false
        annotationSession.isOpacityPopoverOpen = false
        if updatedItems {
            syncAnnotationLayers()
        }
        activeTextEditor?.updateStyle(
            color: color,
            strokeWidth: activeTextEditor?.currentStrokeWidth ?? annotationSession.toolbarState.strokeWidth
        )
        emitChromeUpdate()
    }

    public func toggleAnnotationColorPicker() {
        guard annotationSession.isEnabled, annotationSession.toolbarState.colorControlsEnabled else { return }
        annotationSession.isOutlinePopoverOpen = false
        annotationSession.isOpacityPopoverOpen = false
        annotationSession.isColorPickerOpen.toggle()
        emitChromeUpdate()
    }

    public func selectAnnotationOutlineColor(
        _ outlineColor: AnnotationColor?,
        closePopover: Bool = false,
        coalesceUndo: Bool = false
    ) {
        let updatedItems = annotationSession.applyOutlineColor(outlineColor, coalesceUndo: coalesceUndo)
        if closePopover {
            annotationSession.isOutlinePopoverOpen = false
        }
        annotationSession.isColorPickerOpen = false
        if updatedItems {
            syncAnnotationLayers()
        }
        if let editor = activeTextEditor {
            editor.updateStyle(
                color: editor.currentAnnotationColor,
                strokeWidth: editor.currentStrokeWidth,
                outlineColor: .some(outlineColor)
            )
        }
        emitChromeUpdate()
    }

    public func toggleAnnotationOutlinePopover() {
        guard annotationSession.isEnabled, annotationSession.toolbarState.outlineControlsEnabled else { return }
        annotationSession.isColorPickerOpen = false
        annotationSession.isOpacityPopoverOpen = false
        annotationSession.isOutlinePopoverOpen.toggle()
        emitChromeUpdate()
    }

    public func toggleMagnifierRoundness() {
        guard annotationSession.isEnabled else { return }
        let updatedItems = annotationSession.toggleMagnifierRoundness()
        if updatedItems {
            syncAnnotationLayers()
        }
        if let selected = annotationSession.selectedItem,
           case .magnifier(let src, let lensCenter, let zoom, let ratio, _, _, _, _) = selected.kind {
            let layout = AnnotationPathBuilder.magnifierLayout(
                sourceRect: src,
                lensCenter: lensCenter,
                zoom: zoom,
                cornerRatio: ratio
            )
            showTransientMagnifierCornerHUD(ratio: ratio, radiusPoints: layout.lensCornerRadius)
        } else {
            emitChromeUpdate()
        }
    }

    public func toggleAnnotationOpacityPopover() {
        guard annotationSession.isEnabled, annotationSession.toolbarState.opacityControlsEnabled else { return }
        annotationSession.isColorPickerOpen = false
        annotationSession.isOutlinePopoverOpen = false
        annotationSession.isOpacityPopoverOpen.toggle()
        emitChromeUpdate()
    }

    public func selectAnnotationHighlighterOpacity(
        _ opacity: AnnotationHighlighterOpacity,
        coalesceUndo: Bool = true
    ) {
        let updatedItems = annotationSession.applyHighlighterOpacity(opacity, coalesceUndo: coalesceUndo)
        if updatedItems {
            syncAnnotationLayers()
        }
        showTransientOpacityHUD(percent: opacity.displayPercent)
    }

    public func adjustAnnotationHighlighterOpacity(delta: CGFloat, isPrecise: Bool) {
        guard annotationSession.isEnabled, annotationSession.toolbarState.opacityControlsEnabled else { return }
        let changed = annotationSession.adjustHighlighterOpacity(delta: delta, isPrecise: isPrecise)
        if changed, annotationSession.hasSelection {
            syncAnnotationLayers()
        }
        showTransientOpacityHUD(percent: annotationSession.toolbarState.highlighterOpacity.displayPercent)
    }

    public func selectAnnotationOutlineWidth(
        _ outlineWidth: AnnotationOutlineWidth,
        coalesceUndo: Bool = true
    ) {
        let updatedItems = annotationSession.applyOutlineWidth(outlineWidth, coalesceUndo: coalesceUndo)
        if updatedItems {
            syncAnnotationLayers()
        }
        if let editor = activeTextEditor {
            editor.updateStyle(
                color: editor.currentAnnotationColor,
                strokeWidth: editor.currentStrokeWidth,
                outlineWidth: outlineWidth
            )
        }
        emitChromeUpdate()
    }

    public func adjustAnnotationStrokeWidth(
        delta: CGFloat,
        isPrecise: Bool,
        previewPoint: CGPoint?,
        fine: Bool = false
    ) {
        guard annotationSession.isEnabled else { return }
        let selectedBefore = annotationSession.selectedItem
        let oldFontSize = selectedBefore?.isText == true ? selectedBefore?.strokeWidth.fontSizePoints : nil
        let changed = annotationSession.adjustStrokeWidth(delta: delta, isPrecise: isPrecise, fine: fine)
        if changed {
            if let selectedAfter = annotationSession.selectedItem,
               selectedAfter.isText,
               let startFS = oldFontSize {
                let targetFS = selectedAfter.strokeWidth.fontSizePoints
                annotationLayerController.syncCommitted(
                    items: annotationSession.items,
                    deferTextRasterizeID: selectedAfter.id
                )
                textScaleAnimator?.animate(itemID: selectedAfter.id, from: startFS, to: targetFS)
            } else if annotationSession.hasSelection {
                stopLiveTextScaleAnimation(finalize: true)
                syncAnnotationLayers()
            }
            activeTextEditor?.updateStyle(
                color: activeTextEditor?.currentAnnotationColor ?? annotationSession.toolbarState.color,
                strokeWidth: annotationSession.toolbarState.strokeWidth,
                outlineWidth: annotationSession.toolbarState.outlineWidth
            )
        }
        showTransientBrushFeedback(at: previewPoint)
    }

    public func cycleAnnotationStrokeWidthPreset() {
        guard annotationSession.isEnabled else { return }
        let selectedBefore = annotationSession.selectedItem
        let oldFontSize = selectedBefore?.isText == true ? selectedBefore?.strokeWidth.fontSizePoints : nil
        annotationSession.cycleStrokeWidthPreset()
        if let selectedAfter = annotationSession.selectedItem,
           selectedAfter.isText,
           let startFS = oldFontSize {
            let targetFS = selectedAfter.strokeWidth.fontSizePoints
            annotationLayerController.syncCommitted(
                items: annotationSession.items,
                deferTextRasterizeID: selectedAfter.id
            )
            textScaleAnimator?.animate(itemID: selectedAfter.id, from: startFS, to: targetFS)
        } else if annotationSession.hasSelection {
            stopLiveTextScaleAnimation(finalize: true)
            syncAnnotationLayers()
        }
        activeTextEditor?.updateStyle(
            color: activeTextEditor?.currentAnnotationColor ?? annotationSession.toolbarState.color,
            strokeWidth: annotationSession.toolbarState.strokeWidth,
            outlineWidth: annotationSession.toolbarState.outlineWidth
        )
        showTransientBrushFeedback(at: nil)
    }

    public func undoAnnotation() {
        stopLiveTextScaleAnimation(finalize: false)
        clearWheelRotateLatch(emitUpdate: false)
        dismissActiveTextEditor(commit: true)
        if annotationSession.undo() {
            syncAnnotationLayers()
            emitChromeUpdate()
            refreshCursorAtCurrentMouse()
        }
    }

    public func redoAnnotation() {
        stopLiveTextScaleAnimation(finalize: false)
        clearWheelRotateLatch(emitUpdate: false)
        dismissActiveTextEditor(commit: true)
        if annotationSession.redo() {
            syncAnnotationLayers()
            emitChromeUpdate()
            refreshCursorAtCurrentMouse()
        }
    }

    public func deleteSelectedAnnotation() {
        guard annotationSession.isEnabled, activeTextEditor == nil else { return }
        stopLiveTextScaleAnimation(finalize: false)
        clearWheelRotateLatch(emitUpdate: false)
        if annotationSession.deleteSelected() {
            syncAnnotationLayers()
            emitChromeUpdate()
            refreshCursorAtCurrentMouse()
        }
    }

    public func adjustCornerRadius(delta: CGFloat, isPrecise: Bool) {
        guard engine.hasSelection, !engine.isInteracting else { return }
        let current = currentVisualRect
        cornerAnimator?.adjust(delta: delta, isPrecise: isPrecise, currentRect: current, bounds: bounds)
    }

    public func cycleCornerPreset() {
        guard engine.hasSelection, !engine.isInteracting else { return }
        let current = currentVisualRect
        cornerAnimator?.cyclePreset(currentRect: current, bounds: bounds)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !engine.hasSelection && !engine.isInteracting && pendingSnapRect == nil {
            updateAutoSnapHover(at: point)
        }
        updateRotateHandleHoverState(at: point)
        updateCursor(for: point)
    }

    public override func mouseDown(with event: NSEvent) {
        commitActiveMotionIfNeeded()
        stopLiveTextScaleAnimation(finalize: true)
        let point = convert(event.locationInWindow, from: nil)

        // 滚轮锁轴态原地点击/双击蓝色锁点环：单击保持选中不断开、双击直接一键 0° 归正，无需追着转走的小天线跑
        if annotationSession.isEnabled, let selected = annotationSession.selectedItem {
            if event.clickCount >= 2 {
                let nearLiveLatch = wheelRotateLatch.map {
                    $0.itemID == selected.id && hypot(point.x - $0.anchorPoint.x, point.y - $0.anchorPoint.y) <= 20.0
                } ?? false
                let nearRecentClick = lastRotateAnchorClick.map {
                    $0.itemID == selected.id
                        && (event.timestamp - $0.timestamp) <= 0.5
                        && hypot(point.x - $0.anchorPoint.x, point.y - $0.anchorPoint.y) <= 20.0
                } ?? false
                if nearLiveLatch || nearRecentClick {
                    lastRotateAnchorClick = nil
                    clearWheelRotateLatch(emitUpdate: false)
                    if annotationSession.resetRotationSelected() {
                        syncAnnotationLayers()
                        emitChromeUpdate()
                    }
                    updateCursor(for: point)
                    return
                }
            } else if let latch = wheelRotateLatch,
                      latch.itemID == selected.id,
                      hypot(point.x - latch.anchorPoint.x, point.y - latch.anchorPoint.y) <= 14.0,
                      AnnotationHitTester.hitTestHandle(for: selected, at: point) != .rotate {
                lastRotateAnchorClick = (selected.id, latch.anchorPoint, event.timestamp)
                clearWheelRotateLatch(emitUpdate: true)
                updateCursor(for: point)
                return
            }
        }

        lastRotateAnchorClick = nil
        clearWheelRotateLatch(emitUpdate: false)

        if annotationSession.isEnabled {
            handleAnnotationMouseDown(
                at: point,
                clickCount: event.clickCount,
                modifiers: event.modifierFlags,
                timestamp: event.timestamp
            )
            updateCursor(for: point)
            return
        }

        // 未锁定选区且当前有自动吸附预览时：先挂起待决，单击即秒锁窗口/元素，拖拽 ≥4pt 自动无缝切换手动拉框
        if !engine.hasSelection, let snapped = activeHoveredSnapRegion {
            elementProbe.cancel()
            snapPreviewAnimator?.stop()
            pendingSnapRect = snapped.rectInView
            pendingMouseDownPoint = point
            renderedRect = snapped.rectInView
            snapGlow = 0
            updateCursor(for: point)
            return
        }

        clearAutoSnapPreview()
        let radius = currentCornerRadius

        if event.clickCount == 2, engine.hitTest(point: point, cornerRadius: radius) == .inside {
            finish(with: .copyImage)
            return
        }

        if engine.hitTest(point: point, cornerRadius: radius) != .inside {
            cornerAnimator?.invalidateSavedPreCircleSize()
        }
        engine.beginDrag(at: point, in: bounds, cornerRadius: radius)
        lastDragPoint = point

        if case .creating = engine.dragMode, !annotationSession.items.isEmpty {
            annotationSession.clearAll()
            syncAnnotationLayers()
        }

        if case .moving = engine.dragMode {
            dragMotionController?.beginMove(from: engine.selectionRect)
        } else {
            notifyStateChanged()
        }
        updateCursor(for: point)
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let constrain = event.modifierFlags.contains(.shift)

        if !engine.isInteracting && annotationSession.isEnabled {
            if annotationSession.isMarqueeSelecting {
                let clamped = clampPointToCanvas(point)
                lastAnnotationPoint = clamped
                annotationSession.updateMarqueeSelection(to: clamped)
                refreshAnnotationSelectionOverlay()
            } else if annotationSession.isTransformingSelection {
                lastAnnotationPoint = point
                let updated: Bool
                if annotationSession.isMovingSelection {
                    updated = annotationSession.updateMoveSelected(
                        to: point,
                        within: bounds,
                        moveWholeMagnifier: event.modifierFlags.contains(.option)
                    )
                } else if annotationSession.isRotatingSelection {
                    updated = annotationSession.updateRotateSelected(to: point, constrain: constrain)
                } else {
                    updated = annotationSession.updateResizeSelected(
                        to: point,
                        constrain: constrain,
                        within: bounds
                    )
                }
                if updated {
                    syncAnnotationLayers()
                    if annotationSession.isRotatingSelection || annotationSession.activeMagnifierZoom != nil {
                        emitChromeUpdate()
                    }
                }
            } else if annotationSession.isDrawing {
                let clamped = clampPointToCanvas(point)
                lastAnnotationPoint = clamped
                annotationSession.updateStroke(
                    to: clamped,
                    constrain: constrain,
                    within: bounds,
                    preferredBounds: currentVisualRect,
                    timestamp: event.timestamp
                )
                annotationLayerController.updateDraft(annotationSession.draftItem)
            }
            updateCursor(for: point)
            return
        }

        // 从自动吸附单击挂起态拖拽超过 4pt：无缝转入手动拉框（从最初按下点起画）
        if let downPoint = pendingMouseDownPoint {
            guard hypot(point.x - downPoint.x, point.y - downPoint.y) >= 4.0 else {
                return
            }
            clearAutoSnapPreview()
            engine.beginDrag(at: downPoint, in: bounds, cornerRadius: 0)
            lastDragPoint = point
            engine.updateDrag(to: point, in: bounds, constrainSquare: constrain)
            notifyStateChanged()
            updateCursor(for: point)
            return
        }

        lastDragPoint = point
        engine.updateDrag(to: point, in: bounds, constrainSquare: constrain)

        if case .moving = engine.dragMode {
            let rawRect = engine.rawMovingRect(for: point) ?? engine.selectionRect
            dragMotionController?.updateMoveTarget(
                rawRect: rawRect,
                clampedRect: engine.selectionRect
            )
        } else {
            notifyStateChanged()
        }
        updateCursor(for: point)
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        if !engine.isInteracting && annotationSession.isEnabled {
            if annotationSession.isMarqueeSelecting {
                lastAnnotationPoint = nil
                annotationSession.endMarqueeSelection()
                refreshAnnotationSelectionOverlay()
                emitChromeUpdate()
            } else if annotationSession.isTransformingSelection {
                lastAnnotationPoint = nil
                _ = annotationSession.endTransformSelected()
                syncAnnotationLayers()
                emitChromeUpdate()
            } else if annotationSession.isDrawing {
                lastAnnotationPoint = nil
                if annotationSession.endStroke(
                    at: clampPointToCanvas(point),
                    within: bounds,
                    preferredBounds: currentVisualRect,
                    timestamp: event.timestamp
                ) {
                    syncAnnotationLayers()
                } else {
                    annotationLayerController.updateDraft(nil)
                }
                emitChromeUpdate()
            }
            updateCursor(for: point)
            return
        }

        // 单击自动吸附预览：直接锁定该窗口/元素为正式选区并弹出操作栏
        if let snappedRect = pendingSnapRect {
            clearAutoSnapPreview()
            engine.syncSelectionRect(snappedRect)
            notifyStateChanged()
            updateCursor(for: point)
            return
        }

        lastDragPoint = nil
        let wasMoving: Bool
        if case .moving = engine.dragMode {
            wasMoving = true
        } else {
            wasMoving = false
        }
        engine.endDrag()

        if wasMoving {
            dragMotionController?.endMove(finalClampedRect: engine.selectionRect)
        } else {
            notifyStateChanged()
        }
        updateCursor(for: point)
    }

    public override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        let constrain = event.modifierFlags.contains(.shift)

        if annotationSession.isRotatingSelection, let lastAnnotationPoint {
            if annotationSession.updateRotateSelected(to: lastAnnotationPoint, constrain: constrain) {
                syncAnnotationLayers()
                emitChromeUpdate()
            }
            return
        }

        if annotationSession.activeResizeHandle != nil, let lastAnnotationPoint {
            if annotationSession.updateResizeSelected(
                to: lastAnnotationPoint,
                constrain: constrain,
                within: bounds
            ) {
                syncAnnotationLayers()
            }
            return
        }

        if annotationSession.isDrawing, let lastAnnotationPoint {
            annotationSession.updateStroke(
                to: lastAnnotationPoint,
                constrain: constrain,
                within: bounds,
                preferredBounds: currentVisualRect
            )
            annotationLayerController.updateDraft(annotationSession.draftItem)
            return
        }

        if !engine.hasSelection && !engine.isInteracting && pendingSnapRect == nil {
            if let lastHoverPoint {
                userSteppedSnapLevel = false
                rebuildSnapCandidates(at: lastHoverPoint, resetIndex: true)
            }
            return
        }

        if annotationSession.isEnabled && !annotationSession.isTransformingSelection && !engine.isInteracting {
            refreshCursorAtCurrentMouse()
        }

        guard engine.isInteracting, let lastDragPoint else { return }
        if case .moving = engine.dragMode { return }

        engine.updateDrag(to: lastDragPoint, in: bounds, constrainSquare: constrain)
        notifyStateChanged()
    }

    public override func rightMouseDown(with event: NSEvent) {
        if activeTextEditor != nil {
            dismissActiveTextEditor(commit: false)
            return
        }
        if annotationSession.isMarqueeSelecting {
            lastAnnotationPoint = nil
            annotationSession.cancelMarqueeSelection()
            refreshAnnotationSelectionOverlay()
            emitChromeUpdate()
            refreshCursorAtCurrentMouse()
            return
        }
        if annotationSession.isTransformingSelection {
            lastAnnotationPoint = nil
            annotationSession.cancelTransformSelected()
            syncAnnotationLayers()
            emitChromeUpdate()
            refreshCursorAtCurrentMouse()
            return
        }
        cancelCapture()
    }

    public override func scrollWheel(with event: NSEvent) {
        // 未锁定选区且有吸附候选时：滚轮逐级切换「子元素 → 父容器 → 顶层窗口 → 下层窗口」
        if !engine.hasSelection, !engine.isInteracting, pendingSnapRect == nil, !hoveredSnapCandidates.isEmpty {
            let step = snapWheelStepper.consume(
                deltaX: event.scrollingDeltaX,
                deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas,
                isMomentum: !event.momentumPhase.isEmpty,
                shouldResetPhase: event.phase == .began || event.phase == .ended || event.phase == .cancelled
            )
            if step != 0 {
                stepHoveredSnapCandidate(by: step)
            }
            return
        }

        guard engine.hasSelection,
              !engine.isInteracting,
              !annotationSession.isDrawing,
              !annotationSession.isMarqueeSelecting,
              !annotationSession.isTransformingSelection,
              activeTextEditor == nil else {
            return
        }

        // 批注模式下：
        // 1) 若悬停在选中图元的顶部旋转锚点（小天线）上或处于滚轮锁轴态，用滚轮 360° 丝滑旋转；
        // 2) 若当前选中序号标号且按住 Shift 滚轮，逐格修改该标号数字（1–99）；
        // 3) 否则调节画笔/荧光笔/马赛克/文字/标号尺寸，并在指针处浮现实时大小预览环。
        if annotationSession.isEnabled {
            let point = convert(event.locationInWindow, from: nil)
            if handleAnnotationWheelRotationIfTargeted(event: event, at: point) {
                return
            }
            if !event.modifierFlags.contains(.shift),
               handleAnnotationMagnifierWheelIfTargeted(event: event, at: point) {
                return
            }
            if event.modifierFlags.contains(.shift),
               let selected = annotationSession.selectedItem,
               selected.isCounter {
                let step = counterNumberStepper.consume(
                    deltaX: event.scrollingDeltaX,
                    deltaY: event.scrollingDeltaY,
                    isPrecise: event.hasPreciseScrollingDeltas,
                    isMomentum: !event.momentumPhase.isEmpty,
                    shouldResetPhase: event.phase == .began || event.phase == .ended || event.phase == .cancelled
                )
                if step != 0 {
                    // 向上滚（step < 0 或 deltaY > 0）递增数字；ScrollWheelStepper 下滑为 +1，故取反令向上滚 +1
                    adjustSelectedCounterNumber(by: -step)
                }
                return
            }
            if event.modifierFlags.contains(.shift), annotationSession.toolbarState.opacityControlsEnabled {
                let delta = event.scrollingDeltaY
                guard delta != 0 else { return }
                adjustAnnotationHighlighterOpacity(delta: delta, isPrecise: event.hasPreciseScrollingDeltas)
                return
            }
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return }
            let previewPt = bounds.contains(point) ? point : nil
            adjustAnnotationStrokeWidth(
                delta: delta,
                isPrecise: event.hasPreciseScrollingDeltas,
                previewPoint: previewPt,
                fine: event.modifierFlags.contains(.option)
            )
            return
        }

        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }

        let factor: CGFloat
        if event.hasPreciseScrollingDeltas {
            factor = 1.0 + min(max(delta * 0.0045, -0.09), 0.09)
        } else {
            factor = delta > 0 ? 1.06 : (1.0 / 1.06)
        }

        let currentVisual = currentVisualRect
        engine.scale(by: factor, in: bounds)
        zoomController?.animate(from: currentVisual, to: engine.selectionRect)
    }

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let char = event.charactersIgnoringModifiers?.lowercased()

        // ⌘Z 撤销 / ⇧⌘Z 重做批注
        if mods.contains(.command), char == "z" {
            if mods.contains(.shift) {
                redoAnnotation()
            } else {
                undoAnnotation()
            }
            return
        }

        // ⌘A 在批注模式下全选当前画布上的全部批注图元
        if mods.contains(.command), !mods.contains(.shift), char == "a",
           annotationSession.isEnabled, activeTextEditor == nil {
            stopLiveTextScaleAnimation(finalize: true)
            clearWheelRotateLatch(emitUpdate: false)
            if annotationSession.selectAll() {
                refreshAnnotationSelectionOverlay()
                emitChromeUpdate()
                refreshCursorAtCurrentMouse()
            }
            return
        }

        let step: CGFloat = mods.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 48: // Tab / Shift+Tab：未拉框时切换吸附层级；放大镜工具/选中态静音切换「圆角卡片 ↔ 满圆」
            if !engine.hasSelection, !engine.isInteracting, !hoveredSnapCandidates.isEmpty {
                stepHoveredSnapCandidate(by: mods.contains(.shift) ? -1 : 1)
            } else if annotationSession.isEnabled,
                      annotationSession.selectedItem?.isMagnifier == true || annotationSession.activeTool == .magnifier {
                toggleMagnifierRoundness()
            }
        case 49: // Space 切换「子元素优先 / 整窗优先」吸附模式
            if !engine.hasSelection, !engine.isInteracting, let lastHoverPoint {
                preferWindowOnlySnap.toggle()
                userSteppedSnapLevel = false
                rebuildSnapCandidates(at: lastHoverPoint, resetIndex: true)
                showTransientSnapLevelBadge()
            }
        case 51, 117: // Delete / Forward Delete
            if annotationSession.isEnabled, activeTextEditor == nil, annotationSession.hasSelection {
                deleteSelectedAnnotation()
            }
        case 53: // Esc
            if activeTextEditor != nil {
                dismissActiveTextEditor(commit: false)
            } else if annotationSession.isMarqueeSelecting {
                lastAnnotationPoint = nil
                annotationSession.cancelMarqueeSelection()
                refreshAnnotationSelectionOverlay()
                emitChromeUpdate()
                refreshCursorAtCurrentMouse()
            } else if annotationSession.isTransformingSelection {
                lastAnnotationPoint = nil
                annotationSession.cancelTransformSelected()
                syncAnnotationLayers()
                emitChromeUpdate()
                refreshCursorAtCurrentMouse()
            } else if annotationSession.isEnabled, annotationSession.hasSelection {
                annotationSession.selectItem(id: nil)
                refreshAnnotationSelectionOverlay()
                emitChromeUpdate()
                refreshCursorAtCurrentMouse()
            } else {
                cancelCapture()
            }
        case 36, 76: // Return / Enter
            if onTriggerWheelToolbarAction() {
                return
            }
            commitHoveredSnapIfNeeded()
            finish(with: .copyImage)
        case 123: // Left
            if annotationSession.isEnabled {
                nudgeSelectedAnnotation(dx: -step, dy: 0)
            } else {
                nudgeSelection(dx: -step, dy: 0)
            }
        case 124: // Right
            if annotationSession.isEnabled {
                nudgeSelectedAnnotation(dx: step, dy: 0)
            } else {
                nudgeSelection(dx: step, dy: 0)
            }
        case 125: // Down
            if annotationSession.isEnabled {
                nudgeSelectedAnnotation(dx: 0, dy: -step)
            } else {
                nudgeSelection(dx: 0, dy: -step)
            }
        case 126: // Up
            if annotationSession.isEnabled {
                nudgeSelectedAnnotation(dx: 0, dy: step)
            } else {
                nudgeSelection(dx: 0, dy: step)
            }
        default:
            if mods.intersection([.command, .control, .option]).isEmpty {
                handleCharacterShortcut(char)
            }
        }
    }

    private var currentVisualRect: CGRect {
        renderedRect.isEmpty ? engine.selectionRect : renderedRect
    }

    private func setupLayerPipeline() {
        let scale = max(1.0, snapshot.scaleFactor)
        rootLayer.contentsScale = scale
        rootLayer.isOpaque = true

        snapshotLayer.contents = snapshot.image
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.contentsScale = scale
        snapshotLayer.isOpaque = true

        maskLayer.fillColor = NSColor.black.withAlphaComponent(0.42).cgColor
        maskLayer.fillRule = .evenOdd
        maskLayer.strokeColor = nil
        maskLayer.contentsScale = scale

        for shapeLayer in [
            outerGlowLayer,
            innerGlowLayer,
            borderContrastLayer,
            borderLayer,
            bracketsContrastLayer,
            bracketsLayer,
            brushPreviewContrastLayer,
            brushPreviewLayer,
        ] {
            shapeLayer.fillColor = nil
            shapeLayer.contentsScale = scale
            shapeLayer.isHidden = true
        }

        brushPreviewContrastLayer.strokeColor = NSColor.black.withAlphaComponent(0.50).cgColor
        brushPreviewContrastLayer.lineWidth = 3.0
        brushPreviewLayer.lineWidth = 1.5

        outerGlowLayer.lineJoin = .round
        innerGlowLayer.lineJoin = .round

        borderContrastLayer.strokeColor = NSColor.black.withAlphaComponent(0.32).cgColor
        borderContrastLayer.lineWidth = 2.4
        borderLayer.lineWidth = 1.0

        bracketsContrastLayer.lineCap = .round
        bracketsContrastLayer.lineJoin = .round
        bracketsLayer.strokeColor = NSColor.white.withAlphaComponent(0.98).cgColor
        bracketsLayer.lineCap = .round
        bracketsLayer.lineJoin = .round

        rootLayer.addSublayer(snapshotLayer)
        rootLayer.addSublayer(annotationLayerController.containerLayer)
        rootLayer.addSublayer(maskLayer)
        rootLayer.addSublayer(outerGlowLayer)
        rootLayer.addSublayer(innerGlowLayer)
        rootLayer.addSublayer(borderContrastLayer)
        rootLayer.addSublayer(borderLayer)
        rootLayer.addSublayer(bracketsContrastLayer)
        rootLayer.addSublayer(bracketsLayer)
        rootLayer.addSublayer(annotationLayerController.selectionOverlayLayer)
        rootLayer.addSublayer(brushPreviewContrastLayer)
        rootLayer.addSublayer(brushPreviewLayer)

        self.layer = rootLayer
        self.wantsLayer = true
        self.layerContentsRedrawPolicy = .never

        syncLayerFrames()
        syncOverlayLayers(force: true)
    }

    private func syncLayerFrames() {
        let rect = bounds
        lastLayerBounds = rect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        snapshotLayer.frame = rect
        annotationLayerController.updateBounds(rect)
        maskLayer.frame = rect
        outerGlowLayer.frame = rect
        innerGlowLayer.frame = rect
        borderContrastLayer.frame = rect
        borderLayer.frame = rect
        bracketsContrastLayer.frame = rect
        bracketsLayer.frame = rect
        brushPreviewContrastLayer.frame = rect
        brushPreviewLayer.frame = rect
        CATransaction.commit()
    }

    private func syncOverlayLayers(force: Bool = false) {
        let displayRect = currentVisualRect
        let aligned = SelectionRenderer.pixelAlignedRect(for: displayRect)
        let radius = aligned.map {
            SelectionRenderer.clampedCornerRadius(
                CornerRadiusMath.resolvedRadius(ratio: cornerRatio, in: displayRect),
                in: $0
            )
        } ?? 0
        let showHandles = engine.hasSelection && !engine.isInteracting && aligned != nil
        let glow = min(max(max(zoomGlow, max(cornerGlow, max(dragLiftGlow, snapGlow))), 0), 1)

        let nextState = OverlayRenderState(
            bounds: bounds,
            alignedRect: aligned,
            radius: radius,
            showHandles: showHandles,
            glow: glow
        )
        if !force, let lastRenderState, lastRenderState.isVisuallyEquivalent(to: nextState) {
            return
        }
        lastRenderState = nextState

        let geometry = SelectionRenderer.buildGeometry(
            bounds: bounds,
            selectionRect: displayRect,
            showHandles: showHandles,
            zoomGlow: glow,
            cornerRadius: radius
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        maskLayer.path = geometry.maskPath

        if let borderPath = geometry.borderPath {
            borderContrastLayer.isHidden = false
            borderContrastLayer.path = borderPath

            borderLayer.isHidden = false
            borderLayer.path = borderPath
            borderLayer.strokeColor = NSColor.white.withAlphaComponent(0.86 + 0.12 * glow).cgColor

            if glow > 0.01 {
                outerGlowLayer.isHidden = false
                outerGlowLayer.path = borderPath
                outerGlowLayer.lineWidth = 2.5 + 5.5 * glow
                outerGlowLayer.strokeColor = NSColor.white.withAlphaComponent(0.16 * glow).cgColor

                innerGlowLayer.isHidden = false
                innerGlowLayer.path = borderPath
                innerGlowLayer.lineWidth = 1.6 + 2.0 * glow
                innerGlowLayer.strokeColor = NSColor.white.withAlphaComponent(0.32 * glow).cgColor
            } else {
                outerGlowLayer.isHidden = true
                innerGlowLayer.isHidden = true
            }

            if let bracketsPath = geometry.bracketsPath {
                let lineWidth = 2.2 + 0.35 * glow
                bracketsLayer.isHidden = false
                bracketsLayer.path = bracketsPath
                bracketsLayer.lineWidth = lineWidth

                bracketsContrastLayer.isHidden = false
                bracketsContrastLayer.path = bracketsPath
                if glow > 0.2 {
                    bracketsContrastLayer.lineWidth = lineWidth + 3.0 * glow
                    bracketsContrastLayer.strokeColor = NSColor.white.withAlphaComponent(0.28 * glow).cgColor
                } else {
                    bracketsContrastLayer.lineWidth = 3.8
                    bracketsContrastLayer.strokeColor = NSColor.black.withAlphaComponent(0.36).cgColor
                }
            } else {
                bracketsLayer.isHidden = true
                bracketsContrastLayer.isHidden = true
            }
        } else {
            outerGlowLayer.isHidden = true
            innerGlowLayer.isHidden = true
            borderContrastLayer.isHidden = true
            borderLayer.isHidden = true
            bracketsContrastLayer.isHidden = true
            bracketsLayer.isHidden = true
        }

        CATransaction.commit()
    }

    private func handleCharacterShortcut(_ char: String?) {
        switch char {
        case "a":
            commitHoveredSnapIfNeeded()
            toggleAnnotationMode()
        case "v": selectAnnotationTool(.select)
        case "1": selectAnnotationTool(.brush)
        case "2": selectAnnotationTool(.highlighter)
        case "3": selectAnnotationTool(.arrow)
        case "4": selectAnnotationTool(.rectangle)
        case "5": selectAnnotationTool(.ellipse)
        case "6": selectAnnotationTool(.mosaic)
        case "7": selectAnnotationTool(.text)
        case "8": selectAnnotationTool(.counter)
        case "9": selectAnnotationTool(.magnifier)
        case "]", "+", "=":
            if annotationSession.isEnabled, annotationSession.selectedItem?.isCounter == true {
                adjustSelectedCounterNumber(by: 1)
            } else if annotationSession.isEnabled, annotationSession.selectedItem?.isMagnifier == true {
                if annotationSession.adjustSelectedMagnifierZoom(delta: 1, isPrecise: false) {
                    syncAnnotationLayers()
                }
                if let zoom = annotationSession.selectedItem?.magnifierZoom {
                    showTransientMagnifierZoomHUD(zoom: zoom)
                }
            }
        case "[", "-":
            if annotationSession.isEnabled, annotationSession.selectedItem?.isCounter == true {
                adjustSelectedCounterNumber(by: -1)
            } else if annotationSession.isEnabled, annotationSession.selectedItem?.isMagnifier == true {
                if annotationSession.adjustSelectedMagnifierZoom(delta: -1, isPrecise: false) {
                    syncAnnotationLayers()
                }
                if let zoom = annotationSession.selectedItem?.magnifierZoom {
                    showTransientMagnifierZoomHUD(zoom: zoom)
                }
            }
        case "s":
            commitHoveredSnapIfNeeded()
            finish(with: .scrollCapture)
        case "r":
            commitHoveredSnapIfNeeded()
            finish(with: .recordScreen)
        case "o":
            commitHoveredSnapIfNeeded()
            finish(with: .recognizeText)
        case "p":
            commitHoveredSnapIfNeeded()
            finish(with: .pinToScreen)
        case "c":
            commitHoveredSnapIfNeeded()
            finish(with: .copyImage)
        default: break
        }
    }

    private func commitHoveredSnapIfNeeded() {
        guard !engine.hasSelection, let snapped = activeHoveredSnapRegion else { return }
        clearAutoSnapPreview()
        engine.syncSelectionRect(snapped.rectInView)
        notifyStateChanged()
    }

    private func handleAnnotationMouseDown(
        at point: CGPoint,
        clickCount: Int,
        modifiers: NSEvent.ModifierFlags,
        timestamp: TimeInterval
    ) {
        hideBrushSizePreviewImmediately()
        if annotationSession.isColorPickerOpen || annotationSession.isOutlinePopoverOpen || annotationSession.isOpacityPopoverOpen {
            annotationSession.isColorPickerOpen = false
            annotationSession.isOutlinePopoverOpen = false
            annotationSession.isOpacityPopoverOpen = false
            emitChromeUpdate()
        }

        if activeTextEditor != nil {
            dismissActiveTextEditor(commit: true)
            return
        }

        // 1. 优先命中当前选中图元的端点/四角/顶部旋转手柄（略微探出选区边界也可流畅拖拽）
        if let selected = annotationSession.selectedItem,
           let handle = AnnotationHitTester.hitTestHandle(for: selected, at: point) {
            if handle == .rotate, clickCount >= 2 {
                if annotationSession.resetRotationSelected() {
                    syncAnnotationLayers()
                    emitChromeUpdate()
                }
                return
            }
            annotationSession.beginResizeSelected(handle: handle, at: point)
            lastAnnotationPoint = point
            emitChromeUpdate()
            return
        }

        // 1.5 允许在批注模式中随时拖拽选区四角/四边实时裁剪或扩大截屏范围，已有批注严丝合缝原地保留
        let frameHandle = engine.hitTest(point: point, cornerRadius: currentCornerRadius)
        if frameHandle != .none && frameHandle != .inside {
            cornerAnimator?.invalidateSavedPreCircleSize()
            engine.beginDrag(at: point, in: bounds, cornerRadius: currentCornerRadius)
            lastDragPoint = point
            notifyStateChanged()
            return
        }

        guard bounds.contains(point) else { return }

        // 2. 全屏幕任意位置均可智能命中已有批注（突破白色裁剪框限制，白框仅作为最终导出的所见即所得取景窗口）
        let forceSelect = (annotationSession.activeTool == .select) || modifiers.contains(.command)
        let isShift = modifiers.contains(.shift)
        if let hitID = hitTestMovableAnnotation(at: point, modifiers: modifiers),
           let hitItem = annotationSession.items.first(where: { $0.id == hitID }) {
            // 选中模式下按住 Shift 单击图元：加选或移出当前多选集合
            if forceSelect && isShift {
                annotationSession.toggleSelectItem(id: hitID)
                refreshAnnotationSelectionOverlay()
                emitChromeUpdate()
                return
            }

            // 已处于多选编组时，点中组内任意图元直接整体拖动整组（不拆散多选）
            if annotationSession.isMultiSelected && annotationSession.selectedIDs.contains(hitID) {
                annotationSession.beginMoveSelected(at: point)
                lastAnnotationPoint = point
                refreshAnnotationSelectionOverlay()
                emitChromeUpdate()
                return
            }

            if clickCount >= 2,
               case .text(let origin, let content, let itemColor, let itemWidth, let itemOutline, let itemOutlineWidth) = hitItem.kind {
                annotationSession.selectItem(id: hitID)
                beginInlineTextEditor(
                    at: origin,
                    editingID: hitID,
                    initialText: content,
                    color: itemColor,
                    strokeWidth: itemWidth,
                    outlineColor: itemOutline,
                    outlineWidth: itemOutlineWidth
                )
                return
            }

            if clickCount >= 2, hitItem.isMagnifier {
                annotationSession.selectItem(id: hitID)
                toggleMagnifierRoundness()
                return
            }

            if clickCount >= 2, hitItem.supportsFillToggle {
                annotationSession.selectItem(id: hitID)
                if annotationSession.toggleFillSelected() {
                    syncAnnotationLayers()
                    emitChromeUpdate()
                }
                return
            }

            annotationSession.selectItem(id: hitID)
            annotationSession.beginMoveSelected(at: point)
            lastAnnotationPoint = point
            refreshAnnotationSelectionOverlay()
            emitChromeUpdate()
            return
        }

        // 2.5 双击未选中的空心矩形/椭圆内部：一键切换同色实心填充 / 取消填充（不干扰单击在空心框内落笔绘制其它批注）
        if clickCount >= 2,
           annotationSession.activeTool != .text,
           annotationSession.activeTool != .brush,
           annotationSession.activeTool != .highlighter,
           annotationSession.activeTool != .mosaic,
           let interiorHitID = AnnotationHitTester.hitTestFillableShapeInterior(
               items: annotationSession.items,
               at: point
           ) {
            annotationSession.selectItem(id: interiorHitID)
            if annotationSession.toggleFillSelected() {
                syncAnnotationLayers()
                emitChromeUpdate()
            }
            return
        }

        // 3. 点击空白处：选中模式（或按住 ⌘）直接拉蓝透选框实时框选多个批注（按住 Shift 追加框选）；文字工具新建文本框；其它工具落笔绘制
        if forceSelect {
            let clamped = clampPointToCanvas(point)
            lastAnnotationPoint = clamped
            annotationSession.beginMarqueeSelection(at: clamped, additive: isShift)
            refreshAnnotationSelectionOverlay()
            emitChromeUpdate()
            return
        }

        if annotationSession.activeTool == .text {
            if annotationSession.hasSelection {
                annotationSession.selectItem(id: nil)
                refreshAnnotationSelectionOverlay()
                emitChromeUpdate()
            }
            beginInlineTextEditor(at: point)
            return
        }

        let clamped = clampPointToCanvas(point)
        lastAnnotationPoint = clamped
        annotationSession.beginStroke(
            at: clamped,
            within: bounds,
            preferredBounds: currentVisualRect,
            timestamp: timestamp
        )
        refreshAnnotationSelectionOverlay()
        annotationLayerController.updateDraft(annotationSession.draftItem)
        emitChromeUpdate()
    }

    private func hitTestMovableAnnotation(at point: CGPoint, modifiers: NSEvent.ModifierFlags) -> UUID? {
        guard !annotationSession.items.isEmpty else { return nil }
        if annotationSession.isMultiSelected {
            for item in annotationSession.items.reversed() where annotationSession.selectedIDs.contains(item.id) {
                if AnnotationHitTester.containsPoint(in: item, point: point, preferBoundingBox: true) {
                    return item.id
                }
            }
        }
        let forceSelect = (annotationSession.activeTool == .select) || modifiers.contains(.command)
        if forceSelect {
            return AnnotationHitTester.hitTest(
                items: annotationSession.items,
                at: point,
                includeBrushAndMosaic: true,
                selectedID: annotationSession.selectedID
            )
        }

        switch annotationSession.activeTool {
        case .select:
            return AnnotationHitTester.hitTest(
                items: annotationSession.items,
                at: point,
                includeBrushAndMosaic: true,
                selectedID: annotationSession.selectedID
            )
        case .text:
            if let selected = annotationSession.selectedItem,
               AnnotationHitTester.containsPoint(in: selected, point: point, preferBoundingBox: true) {
                return selected.id
            }
            return annotationSession.items.reversed().first(where: {
                $0.isText && AnnotationHitTester.containsPoint(in: $0, point: point, preferBoundingBox: false)
            })?.id
        case .arrow, .rectangle, .ellipse, .counter, .magnifier:
            return AnnotationHitTester.hitTest(
                items: annotationSession.items,
                at: point,
                includeBrushAndMosaic: false,
                selectedID: annotationSession.selectedID
            )
        case .brush, .highlighter, .mosaic:
            // 画笔/荧光笔/马赛克默认优先流畅叠加落笔，仅当用户显式点在当前已选中图元内部时允许拖动
            if let selected = annotationSession.selectedItem,
               AnnotationHitTester.containsPoint(in: selected, point: point, preferBoundingBox: true) {
                return selected.id
            }
            return nil
        }
    }

    private func beginInlineTextEditor(
        at point: CGPoint,
        editingID: UUID? = nil,
        initialText: String = "",
        color: AnnotationColor? = nil,
        strokeWidth: AnnotationStrokeWidth? = nil,
        outlineColor: AnnotationColor?? = nil,
        outlineWidth: AnnotationOutlineWidth? = nil
    ) {
        dismissActiveTextEditor(commit: true)
        let resolvedColor = color ?? annotationSession.color
        let resolvedWidth = strokeWidth ?? annotationSession.strokeWidth
        let resolvedOutline: AnnotationColor? = outlineColor ?? annotationSession.outlineColor
        let resolvedOutlineWidth = outlineWidth ?? annotationSession.outlineWidth

        editingTextItemID = editingID
        annotationLayerController.hiddenEditingID = editingID
        refreshAnnotationSelectionOverlay()

        let editor = AnnotationTextEditor(
            anchorTopLeft: point,
            within: bounds,
            color: resolvedColor,
            strokeWidth: resolvedWidth,
            outlineColor: resolvedOutline,
            outlineWidth: resolvedOutlineWidth,
            initialText: initialText,
            onCommit: { [weak self] text, origin in
                guard let self else { return }
                let targetID = self.editingTextItemID
                let finalColor = self.activeTextEditor?.currentAnnotationColor ?? resolvedColor
                let finalWidth = self.activeTextEditor?.currentStrokeWidth ?? resolvedWidth
                let finalOutline = self.activeTextEditor?.currentAnnotationOutlineColor ?? resolvedOutline
                let finalOutlineWidth = self.activeTextEditor?.currentAnnotationOutlineWidth ?? resolvedOutlineWidth
                self.editingTextItemID = nil
                self.annotationLayerController.hiddenEditingID = nil
                self.removeActiveTextEditorView()
                if let targetID {
                    _ = self.annotationSession.commitEditedText(
                        id: targetID,
                        rawText: text,
                        origin: origin,
                        color: finalColor,
                        strokeWidth: finalWidth,
                        outlineColor: .some(finalOutline),
                        outlineWidth: finalOutlineWidth
                    )
                } else {
                    _ = self.annotationSession.commitText(text, at: origin)
                }
                self.syncAnnotationLayers()
                self.window?.makeFirstResponder(self)
                self.emitChromeUpdate()
            },
            onCancel: { [weak self] in
                guard let self else { return }
                self.editingTextItemID = nil
                self.annotationLayerController.hiddenEditingID = nil
                self.removeActiveTextEditorView()
                self.refreshAnnotationSelectionOverlay()
                self.window?.makeFirstResponder(self)
                self.emitChromeUpdate()
            }
        )
        activeTextEditor = editor
        addSubview(editor)
        editor.focus()
        emitChromeUpdate()
    }

    private func syncAnnotationLayers() {
        annotationLayerController.syncCommitted(items: annotationSession.items)
        refreshAnnotationSelectionOverlay()
    }

    private func refreshAnnotationSelectionOverlay() {
        let rotateActive = isHoveringRotateHandle || wheelRotateLatch != nil || annotationSession.isRotatingSelection
        let selected = annotationSession.selectedItem
        let anchorPoint: CGPoint?
        if let latch = wheelRotateLatch, latch.itemID == selected?.id {
            anchorPoint = latch.anchorPoint
        } else {
            anchorPoint = nil
        }
        let visualScale: CGFloat
        if let selected,
           selected.isText,
           liveTextScaleItemID == selected.id,
           let visualFS = liveTextVisualFontSize {
            visualScale = visualFS / max(1.0, selected.strokeWidth.fontSizePoints)
        } else {
            visualScale = 1.0
        }
        annotationLayerController.updateSelectionOverlay(
            selectedItems: annotationSession.selectedItems,
            marqueeRect: annotationSession.marqueeRect,
            isRotateHandleActive: rotateActive,
            wheelRotateAnchor: anchorPoint,
            visualScale: visualScale
        )
    }

    private func applyTextScaleFrame(_ frame: AnnotationTextScaleAnimator.RenderFrame) {
        if frame.isSettled {
            liveTextScaleItemID = nil
            liveTextVisualFontSize = nil
            annotationLayerController.finalizeLiveTextScale(id: frame.itemID, items: annotationSession.items)
            refreshAnnotationSelectionOverlay()
            return
        }
        guard let item = annotationSession.items.first(where: { $0.id == frame.itemID }), item.isText else {
            stopLiveTextScaleAnimation(finalize: false)
            return
        }
        liveTextScaleItemID = frame.itemID
        liveTextVisualFontSize = frame.visualFontSize
        annotationLayerController.applyLiveTextVisualScale(
            id: frame.itemID,
            visualFontSize: frame.visualFontSize,
            item: item
        )
        refreshAnnotationSelectionOverlay()
    }

    private func stopLiveTextScaleAnimation(finalize: Bool) {
        let pendingID = liveTextScaleItemID ?? textScaleAnimator?.currentItemID
        textScaleAnimator?.stop()
        liveTextScaleItemID = nil
        liveTextVisualFontSize = nil
        if finalize, let pendingID {
            annotationLayerController.finalizeLiveTextScale(id: pendingID, items: annotationSession.items)
        }
    }

    private func handleAnnotationWheelRotationIfTargeted(event: NSEvent, at point: CGPoint) -> Bool {
        guard let selected = annotationSession.selectedItem,
              AnnotationHitTester.rotateStemEndpoints(for: selected) != nil else {
            clearWheelRotateLatch(emitUpdate: false)
            return false
        }

        let hitRotate = AnnotationHitTester.hitTestHandle(for: selected, at: point) == .rotate
        let latchedToSameItem: Bool
        if let latch = wheelRotateLatch,
           latch.itemID == selected.id,
           hypot(point.x - latch.anchorPoint.x, point.y - latch.anchorPoint.y) <= 24.0 {
            latchedToSameItem = true
        } else {
            latchedToSameItem = false
        }

        guard hitRotate || latchedToSameItem else {
            if wheelRotateLatch != nil {
                clearWheelRotateLatch(emitUpdate: true)
            }
            return false
        }

        let dy = event.scrollingDeltaY
        let dx = event.scrollingDeltaX
        let effectiveDelta = abs(dy) >= abs(dx) ? dy : -dx
        guard effectiveDelta != 0 else { return true }

        hideBrushSizePreviewImmediately()
        if !latchedToSameItem {
            wheelRotateLatch = WheelRotateLatch(itemID: selected.id, anchorPoint: point)
        }

        let rotated = annotationSession.rotateSelectedByWheel(
            delta: effectiveDelta,
            isPrecise: event.hasPreciseScrollingDeltas,
            constrain: event.modifierFlags.contains(.shift),
            fine: event.modifierFlags.contains(.option)
        )
        scheduleWheelRotateLatchTimeout()
        if rotated {
            syncAnnotationLayers()
        } else {
            refreshAnnotationSelectionOverlay()
        }
        emitChromeUpdate()
        return true
    }

    private func scheduleWheelRotateLatchTimeout() {
        wheelRotateHideTask?.cancel()
        wheelRotateHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled, let self else { return }
            self.clearWheelRotateLatch(emitUpdate: true)
        }
    }

    private func clearWheelRotateLatch(emitUpdate: Bool) {
        wheelRotateHideTask?.cancel()
        wheelRotateHideTask = nil
        let hadLatch = wheelRotateLatch != nil
        wheelRotateLatch = nil
        if hadLatch {
            refreshAnnotationSelectionOverlay()
            if emitUpdate {
                emitChromeUpdate()
            }
        }
    }

    private func updateRotateHandleHoverState(at point: CGPoint) {
        if let latch = wheelRotateLatch,
           hypot(point.x - latch.anchorPoint.x, point.y - latch.anchorPoint.y) > 24.0 {
            clearWheelRotateLatch(emitUpdate: true)
        }

        let hovering: Bool
        if annotationSession.isEnabled,
           activeTextEditor == nil,
           !annotationSession.isDrawing,
           !annotationSession.isTransformingSelection,
           let selected = annotationSession.selectedItem,
           AnnotationHitTester.hitTestHandle(for: selected, at: point) == .rotate {
            hovering = true
        } else {
            hovering = false
        }

        if hovering != isHoveringRotateHandle {
            isHoveringRotateHandle = hovering
            refreshAnnotationSelectionOverlay()
        }
    }

    private enum MagnifierWheelZone {
        case source
        case lens
    }

    private func magnifierWheelZone(for item: AnnotationItem, at point: CGPoint) -> MagnifierWheelZone? {
        guard case .magnifier(let src, let lensCenter, let zoom, let ratio, _, _, _, _) = item.kind else {
            return nil
        }
        let layout = AnnotationPathBuilder.magnifierLayout(
            sourceRect: src,
            lensCenter: lensCenter,
            zoom: zoom,
            cornerRatio: ratio
        )
        let lensPath = AnnotationPathBuilder.magnifierPath(
            in: layout.lensRect.insetBy(dx: -6, dy: -6),
            cornerRadius: layout.lensCornerRadius + 6,
            cornerRatio: ratio
        )
        if lensPath.contains(point) {
            return .lens
        }
        let sourcePath = AnnotationPathBuilder.magnifierPath(
            in: layout.sourceRect.insetBy(dx: -8, dy: -8),
            cornerRadius: layout.sourceCornerRadius + 8,
            cornerRatio: ratio
        )
        if sourcePath.contains(point) {
            return .source
        }
        return nil
    }

    /// 放大镜双区滚轮交互（零多余按钮）：
    /// - 悬停在「取景框 (`sourceRect`)」上滚轮 → 无级调节圆角率（直角 → 圆角卡片 → 满圆）；
    /// - 悬停在「放大窗 (`lensRect`)」上（或已选中放大镜时在画布其它处）滚轮 → 丝滑调节放大倍率（1.2× – 6.0×）。
    private func handleAnnotationMagnifierWheelIfTargeted(event: NSEvent, at point: CGPoint) -> Bool {
        var resolvedTarget: (id: UUID, zone: MagnifierWheelZone)?

        if let selected = annotationSession.selectedItem,
           let zone = magnifierWheelZone(for: selected, at: point) {
            resolvedTarget = (selected.id, zone)
        } else if annotationSession.selectedItem?.isMagnifier == true
                    || annotationSession.activeTool == .magnifier
                    || annotationSession.activeTool == .select {
            for item in annotationSession.items.reversed() where item.isMagnifier {
                if let zone = magnifierWheelZone(for: item, at: point) {
                    resolvedTarget = (item.id, zone)
                    break
                }
            }
        }

        if resolvedTarget == nil, let selected = annotationSession.selectedItem, selected.isMagnifier {
            resolvedTarget = (selected.id, .lens)
        }

        guard let target = resolvedTarget else { return false }

        let delta = event.scrollingDeltaY
        guard delta != 0 else { return true }

        hideBrushSizePreviewImmediately()
        if annotationSession.selectedID != target.id {
            annotationSession.selectItem(id: target.id)
            refreshAnnotationSelectionOverlay()
        }

        switch target.zone {
        case .source:
            clearMagnifierZoomHUD()
            if annotationSession.adjustSelectedMagnifierCornerRatio(
                delta: delta,
                isPrecise: event.hasPreciseScrollingDeltas
            ) {
                syncAnnotationLayers()
            }
            if let selected = annotationSession.selectedItem,
               case .magnifier(let src, let lensCenter, let zoom, let ratio, _, _, _, _) = selected.kind {
                let layout = AnnotationPathBuilder.magnifierLayout(
                    sourceRect: src,
                    lensCenter: lensCenter,
                    zoom: zoom,
                    cornerRatio: ratio
                )
                showTransientMagnifierCornerHUD(ratio: ratio, radiusPoints: layout.lensCornerRadius)
            }
        case .lens:
            clearMagnifierCornerHUD()
            if annotationSession.adjustSelectedMagnifierZoom(
                delta: delta,
                isPrecise: event.hasPreciseScrollingDeltas
            ) {
                syncAnnotationLayers()
            }
            if let zoom = annotationSession.selectedItem?.magnifierZoom {
                showTransientMagnifierZoomHUD(zoom: zoom)
            }
        }
        return true
    }

    private func nudgeSelectedAnnotation(dx: CGFloat, dy: CGFloat) {
        guard annotationSession.nudgeSelected(dx: dx, dy: dy, within: bounds) else { return }
        syncAnnotationLayers()
        emitChromeUpdate()
    }

    private func dismissActiveTextEditor(commit: Bool) {
        guard let editor = activeTextEditor else { return }
        if commit {
            editor.commitNow()
        } else {
            editor.cancelNow()
        }
    }

    private func removeActiveTextEditorView() {
        activeTextEditor?.removeFromSuperview()
        activeTextEditor = nil
    }

    private func clampPointToCanvas(_ point: CGPoint) -> CGPoint {
        guard !bounds.isEmpty else { return point }
        return CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    private func refreshCursorAtCurrentMouse() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        updateCursor(for: point)
    }

    private func showTransientBrushFeedback(at point: CGPoint?) {
        brushPreviewHideTask?.cancel()
        showStrokeWidthHUD = true

        let state = annotationSession.toolbarState
        if let point, !annotationSession.hasSelection, annotationSession.activeTool != .select {
            let diameter: CGFloat
            switch annotationSession.activeTool {
            case .mosaic:
                diameter = state.strokeWidth.mosaicBrushPoints
            case .highlighter:
                diameter = state.strokeWidth.highlighterPoints
            case .counter:
                diameter = state.strokeWidth.counterDiameterPoints
            case .magnifier:
                diameter = max(4.0, state.strokeWidth.magnifierBorderPoints * 4.0)
            case .text:
                diameter = state.strokeWidth.fontSizePoints
            default:
                diameter = max(4.0, state.strokeWidth.strokePoints)
            }
            let ringRect = CGRect(
                x: point.x - diameter / 2.0,
                y: point.y - diameter / 2.0,
                width: diameter,
                height: diameter
            )
            let ringPath = CGPath(ellipseIn: ringRect, transform: nil)
            let accentColor = state.colorControlsEnabled
                ? state.color.cgColor
                : NSColor.white.withAlphaComponent(0.95).cgColor

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            brushPreviewContrastLayer.isHidden = false
            brushPreviewContrastLayer.path = ringPath
            brushPreviewLayer.isHidden = false
            brushPreviewLayer.path = ringPath
            brushPreviewLayer.strokeColor = accentColor
            switch annotationSession.activeTool {
            case .brush, .counter:
                brushPreviewLayer.fillColor = state.color.nsColor.withAlphaComponent(0.28).cgColor
            case .highlighter:
                brushPreviewLayer.fillColor = state.color.nsColor.withAlphaComponent(state.highlighterOpacity.alpha).cgColor
            default:
                brushPreviewLayer.fillColor = NSColor.white.withAlphaComponent(0.10).cgColor
            }
            CATransaction.commit()
        }

        emitChromeUpdate()

        brushPreviewHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(620))
            guard !Task.isCancelled else { return }
            self?.hideBrushSizePreviewImmediately()
            self?.emitChromeUpdate()
        }
    }

    private func hideBrushSizePreviewImmediately() {
        brushPreviewHideTask?.cancel()
        brushPreviewHideTask = nil
        showStrokeWidthHUD = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        brushPreviewContrastLayer.isHidden = true
        brushPreviewLayer.isHidden = true
        CATransaction.commit()
    }

    private func adjustSelectedCounterNumber(by delta: Int) {
        guard annotationSession.adjustSelectedCounterNumber(delta: delta) else { return }
        syncAnnotationLayers()
        if let num = annotationSession.selectedItem?.counterNumber {
            counterBadgeHUDHideTask?.cancel()
            counterBadgeHUDText = "#\(num)"
            emitChromeUpdate()
            counterBadgeHUDHideTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(720))
                guard !Task.isCancelled, let self else { return }
                self.counterBadgeHUDText = nil
                self.emitChromeUpdate()
            }
        } else {
            emitChromeUpdate()
        }
    }

    private func clearCounterNumberHUD() {
        counterBadgeHUDHideTask?.cancel()
        counterBadgeHUDHideTask = nil
        counterBadgeHUDText = nil
        counterNumberStepper.reset()
    }

    private func showTransientOpacityHUD(percent: Int) {
        opacityHUDHideTask?.cancel()
        opacityHUDText = "\(percent)%"
        emitChromeUpdate()
        opacityHUDHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(720))
            guard !Task.isCancelled, let self else { return }
            self.opacityHUDText = nil
            self.emitChromeUpdate()
        }
    }

    private func clearOpacityHUD() {
        opacityHUDHideTask?.cancel()
        opacityHUDHideTask = nil
        opacityHUDText = nil
    }

    private func showTransientMagnifierZoomHUD(zoom: CGFloat) {
        magnifierZoomHUDHideTask?.cancel()
        magnifierZoomHUDText = String(format: "%.1f×", Double(zoom))
        emitChromeUpdate()
        magnifierZoomHUDHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(720))
            guard !Task.isCancelled, let self else { return }
            self.magnifierZoomHUDText = nil
            self.emitChromeUpdate()
        }
    }

    private func clearMagnifierZoomHUD() {
        magnifierZoomHUDHideTask?.cancel()
        magnifierZoomHUDHideTask = nil
        magnifierZoomHUDText = nil
    }

    private func showTransientMagnifierCornerHUD(ratio: CGFloat, radiusPoints: CGFloat) {
        magnifierCornerHUDHideTask?.cancel()
        magnifierCornerHUDText = ratio >= 0.995
            ? L10n.string(.cornerCircleLabel)
            : L10n.format(.hudCornerRadiusPx, Int(radiusPoints.rounded()))
        emitChromeUpdate()
        magnifierCornerHUDHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(720))
            guard !Task.isCancelled, let self else { return }
            self.magnifierCornerHUDText = nil
            self.emitChromeUpdate()
        }
    }

    private func clearMagnifierCornerHUD() {
        magnifierCornerHUDHideTask?.cancel()
        magnifierCornerHUDHideTask = nil
        magnifierCornerHUDText = nil
    }

    private func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        commitActiveMotionIfNeeded()
        engine.nudge(dx: dx, dy: dy, in: bounds)
        notifyStateChanged()
    }

    private var activeHoveredSnapRegion: DetectedSnapRegion? {
        guard !hoveredSnapCandidates.isEmpty else { return nil }
        let idx = min(max(hoveredSnapIndex, 0), hoveredSnapCandidates.count - 1)
        return hoveredSnapCandidates[idx]
    }

    private var isAutoSnappingPreview: Bool {
        !engine.hasSelection && !engine.isInteracting && activeHoveredSnapRegion != nil
    }

    private func updateAutoSnapHover(at point: CGPoint) {
        guard bounds.contains(point) else { return }
        // 过滤 < 3.5pt 的手部微抖，防止用户用滚轮/Tab 切好父容器层级后点击瞬间又被重置回最小按钮
        if let prev = lastHoverPoint,
           !hoveredSnapCandidates.isEmpty,
           hypot(point.x - prev.x, point.y - prev.y) < 3.5 {
            return
        }
        lastHoverPoint = point
        userSteppedSnapLevel = false

        let topWindow = detectedWindows.first(where: { $0.rectInView.contains(point) })
        if topWindow?.windowNumber != latestAXWindowNumber {
            latestAXElements.removeAll()
            latestAXWindowNumber = topWindow?.windowNumber
        }

        // 第 1 层：微秒级内存命中窗口立即响应（120Hz 零延迟）
        rebuildSnapCandidates(at: point, resetIndex: true)

        // 第 2 层：后台串行队列按 40ms 硬超时探测深层 UI 子元素，结果到达后平滑形变细化
        let expectedWindowNum = topWindow?.windowNumber
        elementProbe.probe(at: point, topWindow: topWindow) { [weak self] elements in
            guard let self,
                  !self.engine.hasSelection,
                  !self.engine.isInteracting,
                  self.pendingSnapRect == nil,
                  self.latestAXWindowNumber == expectedWindowNum,
                  let currentHover = self.lastHoverPoint else {
                return
            }
            let preservedRect = self.userSteppedSnapLevel ? self.activeHoveredSnapRegion?.rectInView : nil
            self.latestAXElements = elements
            self.rebuildSnapCandidates(at: currentHover, resetIndex: !self.userSteppedSnapLevel, preservingRect: preservedRect)
        }
    }

    private func rebuildSnapCandidates(at point: CGPoint, resetIndex: Bool, preservingRect: CGRect? = nil) {
        let nextCandidates = SnapCandidateResolver.resolveCandidates(
            at: point,
            elements: latestAXElements,
            windows: detectedWindows,
            displayBounds: bounds
        )
        hoveredSnapCandidates = nextCandidates
        guard !nextCandidates.isEmpty else {
            snapPreviewAnimator?.stop()
            renderedRect = .zero
            snapGlow = 0
            emitChromeUpdate()
            return
        }

        let preferWindow = preferWindowOnlySnap || NSEvent.modifierFlags.contains(.option)
        if let preservingRect,
           let matchedIdx = nextCandidates.firstIndex(where: {
               abs($0.rectInView.minX - preservingRect.minX) <= 2
                   && abs($0.rectInView.minY - preservingRect.minY) <= 2
                   && abs($0.rectInView.width - preservingRect.width) <= 2
                   && abs($0.rectInView.height - preservingRect.height) <= 2
           }) {
            hoveredSnapIndex = matchedIdx
        } else if resetIndex {
            hoveredSnapIndex = SnapCandidateResolver.defaultIndex(in: nextCandidates, preferWindowOnly: preferWindow)
        } else {
            hoveredSnapIndex = min(max(hoveredSnapIndex, 0), nextCandidates.count - 1)
        }
        if let target = activeHoveredSnapRegion {
            snapPreviewAnimator?.transition(to: target.rectInView)
        }
    }

    private func stepHoveredSnapCandidate(by step: Int) {
        guard hoveredSnapCandidates.count > 1 else { return }
        userSteppedSnapLevel = true
        hoveredSnapIndex = ScrollWheelStepper.steppedIndex(
            current: hoveredSnapIndex,
            delta: step,
            count: hoveredSnapCandidates.count
        )
        if let target = activeHoveredSnapRegion {
            snapPreviewAnimator?.transition(to: target.rectInView)
            showTransientSnapLevelBadge()
        }
    }

    private func showTransientSnapLevelBadge() {
        snapLevelBadgeHideTask?.cancel()
        guard hoveredSnapCandidates.count > 1 else {
            snapLevelBadgeText = nil
            return
        }
        snapLevelBadgeText = "\(hoveredSnapIndex + 1)/\(hoveredSnapCandidates.count)"
        emitChromeUpdate()
        snapLevelBadgeHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self else { return }
            self.snapLevelBadgeText = nil
            self.emitChromeUpdate()
        }
    }

    private func clearAutoSnapPreview() {
        elementProbe.cancel()
        snapPreviewAnimator?.stop()
        snapLevelBadgeHideTask?.cancel()
        snapLevelBadgeHideTask = nil
        snapLevelBadgeText = nil
        hoveredSnapCandidates.removeAll()
        hoveredSnapIndex = 0
        latestAXElements.removeAll()
        latestAXWindowNumber = nil
        userSteppedSnapLevel = false
        pendingSnapRect = nil
        pendingMouseDownPoint = nil
        snapGlow = 0
        snapWheelStepper.reset()
    }

    private func applySnapPreviewFrame(_ frame: SnapPreviewAnimator.RenderFrame) {
        guard !engine.hasSelection, !engine.isInteracting else { return }
        renderedRect = frame.rect
        snapGlow = frame.glowIntensity
        emitChromeUpdate()
    }

    private func notifyStateChanged() {
        renderedRect = engine.selectionRect
        zoomGlow = 0
        dragLiftGlow = 0
        snapGlow = 0
        activeScalePercent = nil
        emitChromeUpdate()
    }

    private func applyDragMotionFrame(_ frame: SelectionDragMotionController.RenderFrame) {
        renderedRect = frame.rect
        dragLiftGlow = frame.liftGlow
        emitChromeUpdate()
        if frame.isSettled {
            let point = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            updateCursor(for: point)
        }
    }

    private func applyZoomFrame(_ frame: SelectionZoomController.RenderFrame) {
        renderedRect = frame.rect
        zoomGlow = frame.glowIntensity
        activeScalePercent = frame.scalePercent
        emitChromeUpdate()
        let point = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        updateCursor(for: point)
    }

    private func applyCornerOutput(_ output: CornerRadiusAnimator.Output) {
        cornerRatio = output.ratio
        isCircleMode = output.isCircle
        cornerGlow = output.glowIntensity
        showCornerHUD = output.showHUDBadge

        if let morphRect = output.morphTargetRect {
            let startVisual = currentVisualRect
            engine.syncSelectionRect(morphRect)
            zoomController?.animate(from: startVisual, to: morphRect)
        }
        emitChromeUpdate()
    }

    private func emitChromeUpdate() {
        syncOverlayLayers()
        let rect = currentVisualRect
        let radiusPoints = CornerRadiusMath.resolvedRadius(ratio: cornerRatio, in: rect)

        let hudSuffix: String?
        if let deg = annotationSession.activeRotationDegrees {
            hudSuffix = "\(deg)°"
        } else if wheelRotateLatch != nil, let deg = annotationSession.selectedRotationDegrees {
            hudSuffix = "\(deg)°"
        } else if let activeZoom = annotationSession.activeMagnifierZoom {
            hudSuffix = String(format: "%.1f×", Double(activeZoom))
        } else if let counterBadgeHUDText {
            hudSuffix = counterBadgeHUDText
        } else if let magnifierCornerHUDText {
            hudSuffix = magnifierCornerHUDText
        } else if let magnifierZoomHUDText {
            hudSuffix = magnifierZoomHUDText
        } else if let opacityHUDText {
            hudSuffix = opacityHUDText
        } else if let snapLevelBadgeText, isAutoSnappingPreview {
            hudSuffix = snapLevelBadgeText
        } else if showStrokeWidthHUD {
            hudSuffix = "\(annotationSession.toolbarState.strokeWidth.displayPixels)px"
        } else if showCornerHUD {
            hudSuffix = (isCircleMode || cornerRatio >= 0.995)
                ? L10n.string(.cornerCircleLabel)
                : L10n.format(.hudCornerRadiusPx, Int(radiusPoints.rounded()))
        } else if let activeScalePercent {
            hudSuffix = "\(activeScalePercent)%"
        } else {
            hudSuffix = nil
        }

        onChromeUpdate(
            SelectionChromeState(
                rectInView: rect,
                isInteracting: engine.isInteracting || isAutoSnappingPreview,
                isValid: engine.hasSelection && makeSelection(for: rect).isValid(),
                hudSuffix: hudSuffix,
                cornerRatio: cornerRatio,
                cornerRadiusPoints: radiusPoints,
                isCircle: isCircleMode,
                annotationState: annotationSession.toolbarState
            )
        )
    }

    private func commitActiveMotionIfNeeded() {
        if let visual = zoomController?.stopAndCaptureCurrentRect(), !visual.isEmpty {
            engine.syncSelectionRect(visual)
            renderedRect = visual
        }
        if dragMotionController?.stopAndCaptureCurrentRect() != nil {
            renderedRect = engine.selectionRect
        }
        zoomGlow = 0
        dragLiftGlow = 0
        activeScalePercent = nil
    }

    private var currentCornerRadius: CGFloat {
        CornerRadiusMath.resolvedRadius(ratio: cornerRatio, in: currentVisualRect)
    }

    private func updateCursor(for point: CGPoint) {
        let nextKind: CursorKind
        if !engine.isInteracting, isOverToolbar(point) {
            nextKind = .arrow
        } else if engine.isInteracting {
            switch engine.dragMode {
            case .moving:
                nextKind = .closedHand
            case .creating:
                nextKind = .crosshair
            case .resizing(let handle, _, _):
                nextKind = .handle(handle)
            case .idle:
                nextKind = .arrow
            }
        } else if annotationSession.isEnabled {
            if let editor = activeTextEditor {
                nextKind = editor.frame.contains(point) ? .iBeam : .arrow
            } else if annotationSession.isMovingSelection || annotationSession.isRotatingSelection {
                nextKind = .closedHand
            } else if let handle = annotationSession.activeResizeHandle {
                nextKind = cursorKind(forAnnotationHandle: handle)
            } else if annotationSession.isDrawing || annotationSession.isMarqueeSelecting {
                nextKind = .crosshair
            } else if let selected = annotationSession.selectedItem,
                      let handle = AnnotationHitTester.hitTestHandle(for: selected, at: point) {
                nextKind = cursorKind(forAnnotationHandle: handle)
            } else if case let frameHandle = engine.hitTest(point: point, cornerRadius: currentCornerRadius),
                      frameHandle != .none && frameHandle != .inside {
                nextKind = .handle(frameHandle)
            } else if bounds.contains(point) {
                if hitTestMovableAnnotation(at: point, modifiers: NSEvent.modifierFlags) != nil {
                    nextKind = .openHand
                } else {
                    switch annotationSession.activeTool {
                    case .select: nextKind = .arrow
                    case .text:   nextKind = .iBeam
                    default:      nextKind = .crosshair
                    }
                }
            } else {
                nextKind = .arrow
            }
        } else {
            switch engine.dragMode {
            case .moving:
                nextKind = .closedHand
            case .creating:
                nextKind = .crosshair
            case .resizing(let handle, _, _):
                nextKind = .handle(handle)
            case .idle:
                nextKind = .handle(engine.hitTest(point: point, cornerRadius: currentCornerRadius))
            }
        }

        if lastCursorKind == nextKind,
           let lastAppliedCursor,
           NSCursor.current === lastAppliedCursor || NSCursor.current == lastAppliedCursor {
            return
        }

        let resolved: NSCursor
        switch nextKind {
        case .arrow:
            resolved = .arrow
        case .openHand:
            resolved = .openHand
        case .closedHand:
            resolved = .closedHand
        case .crosshair:
            resolved = .crosshair
        case .iBeam:
            resolved = .iBeam
        case .handle(let handle):
            resolved = cursor(for: handle)
        }

        lastCursorKind = nextKind
        lastAppliedCursor = resolved
        if NSCursor.current !== resolved && NSCursor.current != resolved {
            resolved.set()
        }
    }

    private func cursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch handle {
            case .none:        return .crosshair
            case .inside:      return .openHand
            case .topLeft:     return .frameResize(position: .topLeft, directions: .all)
            case .top:         return .frameResize(position: .top, directions: .all)
            case .topRight:    return .frameResize(position: .topRight, directions: .all)
            case .right:       return .frameResize(position: .right, directions: .all)
            case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
            case .bottom:      return .frameResize(position: .bottom, directions: .all)
            case .bottomLeft:  return .frameResize(position: .bottomLeft, directions: .all)
            case .left:        return .frameResize(position: .left, directions: .all)
            }
        }

        switch handle {
        case .none:        return .crosshair
        case .inside:      return .openHand
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return .crosshair
        }
    }

    private func cursorKind(forAnnotationHandle handle: AnnotationControlHandle) -> CursorKind {
        switch handle {
        case .arrowStart, .arrowEnd, .counterTail:
            return .crosshair
        case .rotate:
            return .openHand
        case .topLeft, .magnifierSourceTopLeft:
            return .handle(.topLeft)
        case .topRight, .magnifierSourceTopRight:
            return .handle(.topRight)
        case .bottomRight, .magnifierSourceBottomRight:
            return .handle(.bottomRight)
        case .bottomLeft, .magnifierSourceBottomLeft:
            return .handle(.bottomLeft)
        }
    }

    private func finish(with action: CaptureAction) {
        stopLiveTextScaleAnimation(finalize: true)
        clearWheelRotateLatch(emitUpdate: false)
        dismissActiveTextEditor(commit: true)
        if annotationSession.isMarqueeSelecting {
            annotationSession.cancelMarqueeSelection()
        }
        if annotationSession.isTransformingSelection {
            _ = annotationSession.endTransformSelected()
        }
        if annotationSession.isDrawing {
            _ = annotationSession.endStroke()
        }
        persistAnnotationSettingsIfChanged()
        annotationSession.selectItem(id: nil)
        syncAnnotationLayers()
        commitActiveMotionIfNeeded()
        cornerAnimator?.stop()
        let selection = makeSelection(for: engine.selectionRect)
        guard selection.isValid() else {
            onComplete(.cancelled)
            return
        }
        onComplete(.completed(selection, action))
    }

    private func persistAnnotationSettingsIfChanged() {
        let current = annotationSession.persistedSettings
        guard current != lastPersistedAnnotationSettings else { return }
        lastPersistedAnnotationSettings = current
        onAnnotationSettingsChanged(current)
    }

    private func makeSelection(for rect: CGRect) -> CaptureSelection {
        let screenRect = CGRect(
            x: snapshot.frame.origin.x + rect.origin.x,
            y: snapshot.frame.origin.y + rect.origin.y,
            width: rect.width,
            height: rect.height
        )
        let radius = CornerRadiusMath.resolvedRadius(ratio: cornerRatio, in: rect)
        return CaptureSelection(
            rectInView: rect,
            rectInScreen: screenRect,
            viewSize: bounds.size,
            cornerRadiusInView: radius,
            annotations: annotationSession.items
        )
    }
}
