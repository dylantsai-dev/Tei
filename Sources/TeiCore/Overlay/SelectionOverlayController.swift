import AppKit

@MainActor
public final class SelectionOverlayController {
    private var panel: OverlayPanel?
    private var chromeController: SelectionChromeController?

    public init() {}

    public func present(
        snapshot: CapturedDisplay,
        detectedWindows: [DetectedSnapRegion] = [],
        initialAnnotationSettings: AnnotationSettings = .default,
        onAnnotationSettingsChanged: @escaping (AnnotationSettings) -> Void = { _ in },
        completion: @escaping (SelectionOutcome) -> Void
    ) {
        dismiss()

        let panel = OverlayPanel(contentRect: snapshot.frame)
        panel.appearance = NSAppearance(named: .darkAqua)

        let rootView = NSView(frame: CGRect(origin: .zero, size: snapshot.frame.size))
        rootView.wantsLayer = true
        rootView.appearance = NSAppearance(named: .darkAqua)

        weak var weakCanvas: SelectionCanvasView?
        weak var weakChrome: SelectionChromeController?

        let canvas = SelectionCanvasView(
            snapshot: snapshot,
            detectedWindows: detectedWindows,
            initialAnnotationSettings: initialAnnotationSettings,
            isOverToolbar: { localPoint in
                weakChrome?.isPointOverToolbar(localPoint) ?? false
            },
            onTriggerWheelToolbarAction: {
                weakChrome?.triggerWheelHighlightedToolbarAction() ?? false
            },
            onAnnotationSettingsChanged: onAnnotationSettingsChanged,
            onChromeUpdate: { state in
                weakChrome?.update(state)
            },
            onComplete: { [weak self] outcome in
                self?.dismiss()
                completion(outcome)
            }
        )
        canvas.autoresizingMask = [.width, .height]
        weakCanvas = canvas
        rootView.addSubview(canvas)

        let chrome = SelectionChromeController(
            containerView: rootView,
            scaleFactor: snapshot.scaleFactor,
            callbacks: SelectionToolbarView.Callbacks(
                onToggleAnnotation: { weakCanvas?.toggleAnnotationMode() },
                onSelectAnnotationTool: { weakCanvas?.toggleOrSelectAnnotationTool($0) },
                onScrollCapture: { weakCanvas?.triggerAction(.scrollCapture) },
                onRecordScreen: { weakCanvas?.triggerAction(.recordScreen) },
                onRecognizeText: { weakCanvas?.triggerAction(.recognizeText) },
                onCopy: { weakCanvas?.triggerAction(.copyImage) },
                onPin: { weakCanvas?.triggerAction(.pinToScreen) },
                onCancel: { weakCanvas?.cancelCapture() },
                onCornerScroll: { delta, isPrecise in
                    weakCanvas?.adjustCornerRadius(delta: delta, isPrecise: isPrecise)
                },
                onCornerCycle: {
                    weakCanvas?.cycleCornerPreset()
                }
            ),
            annotationCallbacks: AnnotationToolbarView.Callbacks(
                onSelectTool: { weakCanvas?.selectAnnotationTool($0) },
                onSelectColor: { weakCanvas?.selectAnnotationColor($0, closePicker: true, coalesceUndo: false) },
                onScrollSelectColor: { weakCanvas?.selectAnnotationColor($0, closePicker: true, coalesceUndo: true) },
                onToggleColorPicker: { weakCanvas?.toggleAnnotationColorPicker() },
                onToggleOutlinePopover: { weakCanvas?.toggleAnnotationOutlinePopover() },
                onScrollSelectOutline: { weakCanvas?.selectAnnotationOutlineColor($0, closePopover: false, coalesceUndo: true) },
                onToggleOpacityPopover: { weakCanvas?.toggleAnnotationOpacityPopover() },
                onScrollOpacity: { delta, isPrecise in
                    weakCanvas?.adjustAnnotationHighlighterOpacity(delta: delta, isPrecise: isPrecise)
                },
                onScrollStrokeWidth: { delta, isPrecise in
                    weakCanvas?.adjustAnnotationStrokeWidth(delta: delta, isPrecise: isPrecise, previewPoint: nil)
                },
                onCycleStrokeWidth: { weakCanvas?.cycleAnnotationStrokeWidthPreset() },
                onUndo: { weakCanvas?.undoAnnotation() },
                onRedo: { weakCanvas?.redoAnnotation() }
            ),
            onPickCustomColor: { weakCanvas?.selectAnnotationColor($0, closePicker: false) },
            onPickOutlineColor: { color, coalesce in
                weakCanvas?.selectAnnotationOutlineColor(color, closePopover: false, coalesceUndo: coalesce)
            },
            onPickOutlineWidth: { width, coalesce in
                weakCanvas?.selectAnnotationOutlineWidth(width, coalesceUndo: coalesce)
            },
            onPickHighlighterOpacity: { opacity, coalesce in
                weakCanvas?.selectAnnotationHighlighterOpacity(opacity, coalesceUndo: coalesce)
            }
        )
        weakChrome = chrome

        panel.contentView = rootView
        self.panel = panel
        self.chromeController = chrome

        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(canvas)
        canvas.refreshInitialAutoSnap()
        NSCursor.crosshair.set()
    }

    public func dismiss() {
        chromeController?.dismiss()
        chromeController = nil

        guard let panel else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        self.panel = nil
        NSCursor.arrow.set()
    }
}
