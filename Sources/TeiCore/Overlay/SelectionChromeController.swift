import AppKit

public struct SelectionChromeState: Sendable, Equatable {
    public let rectInView: CGRect
    public let isInteracting: Bool
    public let isValid: Bool
    public let hudSuffix: String?
    public let cornerRatio: CGFloat
    public let cornerRadiusPoints: CGFloat
    public let isCircle: Bool
    public let annotationState: AnnotationToolbarState

    public init(
        rectInView: CGRect,
        isInteracting: Bool,
        isValid: Bool,
        hudSuffix: String? = nil,
        cornerRatio: CGFloat = 0,
        cornerRadiusPoints: CGFloat = 0,
        isCircle: Bool = false,
        annotationState: AnnotationToolbarState = AnnotationToolbarState()
    ) {
        self.rectInView = rectInView
        self.isInteracting = isInteracting
        self.isValid = isValid
        self.hudSuffix = hudSuffix
        self.cornerRatio = cornerRatio
        self.cornerRadiusPoints = cornerRadiusPoints
        self.isCircle = isCircle
        self.annotationState = annotationState
    }
}

/// 在活跃 OverlayPanel 的顶层坐标内管理尺寸胶囊与分组液态玻璃操作栏的位置与状态；
/// 尺寸胶囊在后缀（百分比 / 圆角）出现与淡出时通过 120Hz 弹簧丝滑伸缩宽度。
@MainActor
public final class SelectionChromeController {
    private struct HUDContentKey: Equatable {
        let width: Int
        let height: Int
        let suffix: String?
    }

    private let scaleFactor: CGFloat
    private weak var containerView: NSView?

    private let hudView: SelectionHUDView
    private let toolbarView: SelectionToolbarView
    private let annotationToolbarView: AnnotationToolbarView
    private let colorPickerView: AnnotationColorPickerView
    private let outlinePopoverView: AnnotationOutlinePopoverView
    private let opacityPopoverView: AnnotationOpacityPopoverView
    private let hudSpringDriver: SpringFrameDriver
    private var lastHUDHadSuffix = false
    private var lastHUDContentKey: HUDContentKey?
    private var cachedHUDSize: CGSize = .zero
    private var lastToolbarCornerRatio: CGFloat = -1
    private var lastToolbarCornerRadiusPoints: CGFloat = -1
    private var lastToolbarIsCircle: Bool?

    public init(
        containerView: NSView,
        scaleFactor: CGFloat,
        callbacks: SelectionToolbarView.Callbacks,
        annotationCallbacks: AnnotationToolbarView.Callbacks,
        onPickCustomColor: @escaping (AnnotationColor) -> Void,
        onPickOutlineColor: @escaping (_ color: AnnotationColor?, _ coalesceUndo: Bool) -> Void,
        onPickOutlineWidth: @escaping (_ width: AnnotationOutlineWidth, _ coalesceUndo: Bool) -> Void,
        onPickHighlighterOpacity: @escaping (_ opacity: AnnotationHighlighterOpacity, _ coalesceUndo: Bool) -> Void = { _, _ in }
    ) {
        self.containerView = containerView
        self.scaleFactor = scaleFactor

        self.hudView = SelectionHUDView(frame: .zero)
        self.toolbarView = SelectionToolbarView(callbacks: callbacks)
        self.annotationToolbarView = AnnotationToolbarView(callbacks: annotationCallbacks)
        self.colorPickerView = AnnotationColorPickerView()
        self.colorPickerView.onSelectColor = onPickCustomColor
        self.outlinePopoverView = AnnotationOutlinePopoverView()
        self.outlinePopoverView.onSelectOutline = onPickOutlineColor
        self.outlinePopoverView.onSelectOutlineWidth = onPickOutlineWidth
        self.opacityPopoverView = AnnotationOpacityPopoverView()
        self.opacityPopoverView.onSelectOpacity = onPickHighlighterOpacity
        self.hudSpringDriver = SpringFrameDriver(hostView: containerView)
        self.hudSpringDriver.stiffness = 340
        self.hudSpringDriver.damping = 28

        containerView.addSubview(hudView)
        containerView.addSubview(toolbarView)
        containerView.addSubview(annotationToolbarView)
        containerView.addSubview(colorPickerView)
        containerView.addSubview(outlinePopoverView)
        containerView.addSubview(opacityPopoverView)
    }

    public func update(_ state: SelectionChromeState) {
        guard let bounds = containerView?.bounds, !state.rectInView.isEmpty else {
            hideAll()
            return
        }

        positionHUD(
            for: state.rectInView,
            in: bounds,
            suffix: state.hudSuffix,
            isDragging: state.isInteracting
        )

        if !state.isInteracting && state.isValid {
            let cornerChanged = abs(state.cornerRatio - lastToolbarCornerRatio) > 0.001
                || abs(state.cornerRadiusPoints - lastToolbarCornerRadiusPoints) > 0.25
                || state.isCircle != lastToolbarIsCircle
            if cornerChanged {
                lastToolbarCornerRatio = state.cornerRatio
                lastToolbarCornerRadiusPoints = state.cornerRadiusPoints
                lastToolbarIsCircle = state.isCircle
                toolbarView.updateCornerDisplay(
                    ratio: state.cornerRatio,
                    radiusPoints: state.cornerRadiusPoints,
                    isCircle: state.isCircle
                )
            }
            toolbarView.updateAnnotationState(
                isEnabled: state.annotationState.isEnabled,
                activeTool: state.annotationState.activeTool
            )
            positionToolbar(for: state.rectInView, in: bounds)
            if state.annotationState.isEnabled {
                annotationToolbarView.apply(state: state.annotationState)
                positionAnnotationToolbar(relativeTo: toolbarView.frame, selection: state.rectInView, in: bounds)
                if state.annotationState.isColorPickerOpen {
                    colorPickerView.applyColor(state.annotationState.color)
                    positionSubPopover(
                        colorPickerView,
                        size: AnnotationColorPickerView.preferredPanelSize,
                        anchorOffsetX: annotationToolbarView.customColorAnchorX,
                        relativeTo: annotationToolbarView.frame,
                        avoiding: toolbarView.isHidden ? nil : toolbarView.frame,
                        in: bounds
                    )
                } else {
                    colorPickerView.isHidden = true
                }
                if state.annotationState.isOutlinePopoverOpen {
                    outlinePopoverView.apply(
                        outlineColor: state.annotationState.outlineColor,
                        outlineWidth: state.annotationState.outlineWidth
                    )
                    positionSubPopover(
                        outlinePopoverView,
                        size: AnnotationOutlinePopoverView.preferredPanelSize,
                        anchorOffsetX: annotationToolbarView.outlineColorAnchorX,
                        relativeTo: annotationToolbarView.frame,
                        avoiding: toolbarView.isHidden ? nil : toolbarView.frame,
                        in: bounds
                    )
                } else {
                    outlinePopoverView.isHidden = true
                }
                if state.annotationState.isOpacityPopoverOpen {
                    opacityPopoverView.apply(
                        opacity: state.annotationState.highlighterOpacity,
                        tintColor: state.annotationState.color
                    )
                    positionSubPopover(
                        opacityPopoverView,
                        size: AnnotationOpacityPopoverView.preferredPanelSize,
                        anchorOffsetX: annotationToolbarView.outlineColorAnchorX,
                        relativeTo: annotationToolbarView.frame,
                        avoiding: toolbarView.isHidden ? nil : toolbarView.frame,
                        in: bounds
                    )
                } else {
                    opacityPopoverView.isHidden = true
                }
            } else {
                hideAnnotationToolbar()
            }
        } else {
            hideToolbar()
        }
    }

    public func isPointOverToolbar(_ pointInContainer: CGPoint) -> Bool {
        let overMain = !toolbarView.isHidden && toolbarView.frame.contains(pointInContainer)
        let overAnnotation = !annotationToolbarView.isHidden && annotationToolbarView.frame.contains(pointInContainer)
        let overPicker = !colorPickerView.isHidden && colorPickerView.frame.contains(pointInContainer)
        let overOutline = !outlinePopoverView.isHidden && outlinePopoverView.frame.contains(pointInContainer)
        let overOpacity = !opacityPopoverView.isHidden && opacityPopoverView.frame.contains(pointInContainer)
        return overMain || overAnnotation || overPicker || overOutline || overOpacity
    }

    @discardableResult
    public func triggerWheelHighlightedToolbarAction() -> Bool {
        guard !toolbarView.isHidden else { return false }
        return toolbarView.triggerWheelHighlightedAction()
    }

    public func dismiss() {
        hideAll()
        hudView.removeFromSuperview()
        toolbarView.removeFromSuperview()
        annotationToolbarView.removeFromSuperview()
        colorPickerView.removeFromSuperview()
        outlinePopoverView.removeFromSuperview()
        opacityPopoverView.removeFromSuperview()
    }

    private func hideAll() {
        hudSpringDriver.stop()
        lastHUDHadSuffix = false
        lastHUDContentKey = nil
        cachedHUDSize = .zero
        hudView.resetSuffixImmediately()
        hudView.isHidden = true
        hideToolbar()
    }

    private func hideToolbar() {
        toolbarView.stopAnimations()
        toolbarView.isHidden = true
        hideAnnotationToolbar()
    }

    private func hideAnnotationToolbar() {
        annotationToolbarView.stopAnimations()
        annotationToolbarView.isHidden = true
        colorPickerView.isHidden = true
        outlinePopoverView.isHidden = true
        opacityPopoverView.isHidden = true
    }

    private func positionHUD(
        for selection: CGRect,
        in bounds: CGRect,
        suffix: String?,
        isDragging: Bool
    ) {
        let pixelW = Int((selection.width * scaleFactor).rounded())
        let pixelH = Int((selection.height * scaleFactor).rounded())
        let normalizedSuffix = (suffix?.isEmpty == false) ? suffix : nil
        let contentKey = HUDContentKey(width: pixelW, height: pixelH, suffix: normalizedSuffix)

        let targetSize: CGSize
        if contentKey == lastHUDContentKey, cachedHUDSize.width > 0 {
            targetSize = cachedHUDSize
        } else {
            targetSize = hudView.updateContent(width: pixelW, height: pixelH, suffix: normalizedSuffix)
            lastHUDContentKey = contentKey
            cachedHUDSize = targetSize
        }

        let gap: CGFloat = 10
        let margin: CGFloat = 10

        let y: CGFloat
        let x: CGFloat
        if selection.maxY + gap + targetSize.height <= bounds.maxY - margin {
            y = selection.maxY + gap
            x = clamp(selection.minX, min: margin, max: bounds.maxX - targetSize.width - margin)
        } else {
            y = max(margin, selection.maxY - targetSize.height - gap)
            x = clamp(selection.minX + gap, min: margin, max: bounds.maxX - targetSize.width - margin)
        }

        let targetFrame = CGRect(x: round(x), y: round(y), width: targetSize.width, height: targetSize.height)
        let hasSuffix = (normalizedSuffix != nil)
        let suffixToggled = (hasSuffix != lastHUDHadSuffix)
        lastHUDHadSuffix = hasSuffix

        let wasHidden = hudView.isHidden
        if wasHidden {
            hudView.isHidden = false
        }

        if wasHidden || isDragging {
            if wasHidden || hudSpringDriver.isAnimating || hudView.frame != targetFrame {
                hudSpringDriver.snap(hudView, to: targetFrame)
            }
        } else if suffixToggled || hudView.frame.width != targetFrame.width {
            // 后缀淡入/淡出或胶囊宽度变化时，用 120Hz 阻尼弹簧平滑伸缩宽度
            hudSpringDriver.animate(hudView, to: targetFrame)
        } else if hudSpringDriver.isAnimating || hudView.frame != targetFrame {
            hudSpringDriver.snap(hudView, to: targetFrame)
        }
    }

    private func positionToolbar(for selection: CGRect, in bounds: CGRect) {
        let size = toolbarView.preferredSize
        let gap: CGFloat = 10
        let margin: CGFloat = 10

        let y: CGFloat
        if selection.minY - gap - size.height >= bounds.minY + margin {
            y = selection.minY - gap - size.height
        } else if selection.maxY + gap + size.height <= bounds.maxY - margin {
            y = selection.maxY + gap
        } else {
            y = max(margin, selection.minY + gap)
        }

        let idealX = selection.maxX - size.width
        let x = clamp(idealX, min: margin, max: bounds.maxX - size.width - margin)
        let targetFrame = CGRect(x: round(x), y: round(y), width: size.width, height: size.height)

        let wasHidden = toolbarView.isHidden
        let sizeChanged = toolbarView.frame.size != targetFrame.size
        if toolbarView.frame != targetFrame {
            toolbarView.frame = targetFrame
        }
        if wasHidden {
            toolbarView.isHidden = false
        }
        if wasHidden || sizeChanged {
            toolbarView.layoutSubtreeIfNeeded()
        }

        if wasHidden {
            animateToolbarReveal(toolbarView)
        }
    }

    private func positionAnnotationToolbar(
        relativeTo mainFrame: CGRect,
        selection: CGRect,
        in bounds: CGRect
    ) {
        let size = annotationToolbarView.preferredSize
        let gap: CGFloat = 8
        let margin: CGFloat = 10

        let y: CGFloat
        let mainIsAboveSelection = mainFrame.minY >= selection.maxY - 1
        if mainIsAboveSelection {
            if mainFrame.maxY + gap + size.height <= bounds.maxY - margin {
                y = mainFrame.maxY + gap
            } else {
                y = max(margin, mainFrame.minY - gap - size.height)
            }
        } else {
            if mainFrame.minY - gap - size.height >= bounds.minY + margin {
                y = mainFrame.minY - gap - size.height
            } else if mainFrame.maxY + gap + size.height <= bounds.maxY - margin {
                y = mainFrame.maxY + gap
            } else {
                y = margin
            }
        }

        let idealX = mainFrame.maxX - size.width
        let x = clamp(idealX, min: margin, max: bounds.maxX - size.width - margin)
        let targetFrame = CGRect(x: round(x), y: round(y), width: size.width, height: size.height)

        let wasHidden = annotationToolbarView.isHidden
        let sizeChanged = annotationToolbarView.frame.size != targetFrame.size
        if annotationToolbarView.frame != targetFrame {
            annotationToolbarView.frame = targetFrame
        }
        if wasHidden {
            annotationToolbarView.isHidden = false
        }
        if wasHidden || sizeChanged {
            annotationToolbarView.layoutSubtreeIfNeeded()
        }

        if wasHidden {
            animateToolbarReveal(annotationToolbarView)
        }
    }

    private func positionSubPopover(
        _ popover: NSView,
        size: CGSize,
        anchorOffsetX: CGFloat,
        relativeTo annotationFrame: CGRect,
        avoiding mainToolbarFrame: CGRect?,
        in bounds: CGRect
    ) {
        let gap: CGFloat = 8
        let margin: CGFloat = 10

        let combinedTop = mainToolbarFrame.map { max(annotationFrame.maxY, $0.maxY) } ?? annotationFrame.maxY
        let combinedBottom = mainToolbarFrame.map { min(annotationFrame.minY, $0.minY) } ?? annotationFrame.minY

        let y: CGFloat
        if annotationFrame.minY - gap - size.height >= bounds.minY + margin {
            let candidate = annotationFrame.minY - gap - size.height
            if let mainToolbarFrame,
               CGRect(x: mainToolbarFrame.minX, y: candidate, width: mainToolbarFrame.width, height: size.height)
               .intersects(mainToolbarFrame) {
                y = combinedBottom - gap - size.height >= bounds.minY + margin
                    ? combinedBottom - gap - size.height
                    : min(bounds.maxY - margin - size.height, combinedTop + gap)
            } else {
                y = candidate
            }
        } else if combinedTop + gap + size.height <= bounds.maxY - margin {
            y = combinedTop + gap
        } else if annotationFrame.maxY + gap + size.height <= bounds.maxY - margin {
            y = annotationFrame.maxY + gap
        } else {
            y = margin
        }

        let anchorX = annotationFrame.minX + anchorOffsetX
        let idealX = anchorX - size.width / 2.0
        let x = clamp(idealX, min: margin, max: bounds.maxX - size.width - margin)
        let targetFrame = CGRect(x: round(x), y: round(y), width: size.width, height: size.height)

        let wasHidden = popover.isHidden
        if popover.frame != targetFrame {
            popover.frame = targetFrame
        }
        if wasHidden {
            popover.isHidden = false
            animateToolbarReveal(popover)
        }
    }

    private func animateToolbarReveal(_ view: NSView) {
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = 1
        }

        if let layer = view.layer {
            let anim = CASpringAnimation(keyPath: "transform.translation.y")
            anim.fromValue = -7.0
            anim.toValue = 0.0
            anim.mass = 0.7
            anim.stiffness = 380
            anim.damping = 24
            anim.duration = anim.settlingDuration
            layer.add(anim, forKey: "toolbar.reveal")
        }
    }

    private func clamp(_ value: CGFloat, min minVal: CGFloat, max maxVal: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, minVal), Swift.max(minVal, maxVal))
    }
}
