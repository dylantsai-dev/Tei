import AppKit
import QuartzCore

@MainActor
public final class PinPanel: NSPanel {
    /// 透明窗口四周给 `CALayer.shadowPath` 投影留出的安全外扩边距，确保阴影自然羽化绝不裁切，
    /// 同时彻底关闭 `NSWindow.hasShadow`（零 WindowServer 逐帧 alpha-mask 阴影重算）。
    private static let shadowInset: CGFloat = 28

    private let image: CGImage
    private let copiedText: String?
    private let onCopy: (CGImage) -> Void
    private let onCopyText: ((String) -> Void)?
    private let onOCR: ((CGImage, CGPoint) -> Void)?
    private let onCloseRequested: (PinPanel) -> Void

    private let baseSize: CGSize
    private let baseCornerRadius: CGFloat
    private let toolbarEdge: PinLayout.ToolbarEdge
    private var currentImageSize: CGSize
    private var currentScale: CGFloat = 1.0
    private var showsBorder = true
    private var isClickThrough = false

    private var isDraggingWindow = false
    private var dragStartMouse = CGPoint.zero
    private var dragStartOrigin = CGPoint.zero

    private var isToolbarShown = false
    private var hoverMonitorTask: Task<Void, Never>?

    private var lastSyncedImageRect: CGRect = .zero
    private var lastSyncedCornerRadius: CGFloat = -1

    private weak var rootView: PinRootView?
    private weak var hoverToolbar: PinHoverToolbarView?
    private weak var imageClipView: PinImageClipView?
    private var motionController: PinDragMotionController?

    public init(
        image: CGImage,
        frame imageScreenFrame: CGRect,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        copiedText: String? = nil,
        onCopy: @escaping (CGImage) -> Void,
        onCopyText: ((String) -> Void)? = nil,
        onOCR: ((CGImage, CGPoint) -> Void)? = nil,
        onCloseRequested: @escaping (PinPanel) -> Void
    ) {
        self.image = image
        self.copiedText = copiedText
        self.baseSize = imageScreenFrame.size
        self.currentImageSize = imageScreenFrame.size
        self.baseCornerRadius = max(0, cornerRadius)
        self.showsBorder = showsBorder
        self.onCopy = onCopy
        self.onCopyText = onCopyText
        self.onOCR = onOCR
        self.onCloseRequested = onCloseRequested

        let screenVisible = NSScreen.screens
            .first { $0.frame.intersects(imageScreenFrame) }?.visibleFrame
            ?? NSScreen.main?.visibleFrame
        let initialLayout = PinLayout.compute(
            imageScreenFrame: imageScreenFrame,
            minPanelWidth: PinHoverToolbarView.preferredWidth,
            screenVisibleFrame: screenVisible
        )
        self.toolbarEdge = initialLayout.toolbarEdge

        let initialWindowFrame = initialLayout.panelFrame.insetBy(
            dx: -Self.shadowInset,
            dy: -Self.shadowInset
        )

        super.init(
            contentRect: initialWindowFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        setupContent(initialLayout: initialLayout)
        self.motionController = PinDragMotionController(panel: self) { [weak self] appliedFrame in
            self?.syncVisualGeometry(for: appliedFrame)
        }
    }

    public override var canBecomeKey: Bool { true }

    public override func close() {
        pauseInteractiveActivity()
        super.close()
    }

    /// 隐藏或关闭贴图前暂停悬停巡检与弹性运动，确保不可见状态下零后台定时器与 DisplayLink 活动。
    public func pauseInteractiveActivity() {
        isDraggingWindow = false
        imageClipView?.setLifted(false)
        rootView?.updateShadow(
            rect: lastSyncedImageRect,
            cornerRadius: lastSyncedCornerRadius,
            showsBorder: showsBorder,
            isLifted: false
        )
        stopHoverMonitor()
        if isToolbarShown {
            isToolbarShown = false
            hoverToolbar?.setVisible(false, fromTopEdge: toolbarEdge == .top, animated: false)
        }
        motionController?.stop()
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onCloseRequested(self)
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            handleCopy()
            return
        }
        super.keyDown(with: event)
    }

    public override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }

        let factor: CGFloat
        if event.hasPreciseScrollingDeltas {
            factor = 1.0 + min(max(delta * 0.0045, -0.09), 0.09)
        } else {
            factor = delta > 0 ? 1.06 : (1.0 / 1.06)
        }
        let nextScale = min(max(currentScale * factor, 0.2), 5.0)
        applyScale(nextScale, animated: true)
    }

    private func setupContent(initialLayout: PinLayout) {
        let root = PinRootView(frame: CGRect(origin: .zero, size: frame.size))
        root.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.onCloseRequested(self)
        }
        root.onDragBegan = { [weak self] in self?.handleDragBegan() }
        root.onDragMoved = { [weak self] in self?.handleDragMoved() }
        root.onDragEnded = { [weak self] in self?.handleDragEnded() }
        root.onPointerEnteredImage = { [weak self] in
            self?.showToolbarAndWatchPointer()
        }
        root.menuProvider = { [weak self] in self?.buildContextMenu() }

        let initialImageRect = initialLayout.imageFrameInPanel.offsetBy(
            dx: Self.shadowInset,
            dy: Self.shadowInset
        )
        let initialCornerRadius = min(
            baseCornerRadius,
            min(initialImageRect.width, initialImageRect.height) / 2.0
        )

        let clipView = PinImageClipView(
            image: NSImage(cgImage: image, size: baseSize),
            cornerRadius: initialCornerRadius,
            showsBorder: showsBorder
        )
        clipView.frame = initialImageRect
        root.addSubview(clipView)
        root.imageViewRef = clipView

        lastSyncedImageRect = initialImageRect
        lastSyncedCornerRadius = initialCornerRadius
        root.updateShadow(
            rect: initialImageRect,
            cornerRadius: initialCornerRadius,
            showsBorder: showsBorder,
            isLifted: false
        )

        let toolbar = PinHoverToolbarView(
            callbacks: PinHoverToolbarView.Callbacks(
                onCopy: { [weak self] in self?.handleCopy() },
                onToggleBorder: { [weak self] in self?.handleToggleBorder() },
                onToggleOpacity: { [weak self] in self?.handleToggleOpacity() },
                onClose: { [weak self] in self?.closePinWindow() }
            )
        )
        toolbar.updateBorderState(showsBorder: showsBorder)
        root.addSubview(toolbar)
        root.toolbarViewRef = toolbar

        var constraints = [
            toolbar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
        ]
        if toolbarEdge == .bottom {
            constraints.append(
                toolbar.bottomAnchor.constraint(
                    equalTo: root.bottomAnchor,
                    constant: -(PinLayout.outerMargin + Self.shadowInset)
                )
            )
        } else {
            constraints.append(
                toolbar.topAnchor.constraint(
                    equalTo: root.topAnchor,
                    constant: PinLayout.outerMargin + Self.shadowInset
                )
            )
        }
        NSLayoutConstraint.activate(constraints)

        self.rootView = root
        self.imageClipView = clipView
        self.hoverToolbar = toolbar
        self.contentView = root
    }

    /// 显示外部工具栏并启动轻量指针位置巡检（仅在工具栏显示期间运行，收起后立即停止，零后台占用）。
    /// 直接读取 NSEvent.mouseLocation，彻底规避未激活 NSPanel 跨 10pt 空隙移入子视图时丢失 mouseEntered 的问题。
    private func showToolbarAndWatchPointer() {
        guard !isClickThrough, !isDraggingWindow else { return }

        if !isToolbarShown {
            isToolbarShown = true
            hoverToolbar?.setVisible(true, fromTopEdge: toolbarEdge == .top, animated: true)
        }

        guard hoverMonitorTask == nil else { return }
        hoverMonitorTask = Task { [weak self] in
            var outsideTicks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, let self else { return }

                if self.isClickThrough || self.isDraggingWindow {
                    self.hideToolbarNow()
                    return
                }

                if self.isPointerInsideInteractiveZone() {
                    outsideTicks = 0
                } else {
                    outsideTicks += 1
                    // 连续离开约 240ms（4 帧）再柔和收起，既容错跨空隙又干脆利落
                    if outsideTicks >= 4 {
                        self.hideToolbarNow()
                        return
                    }
                }
            }
        }
    }

    private func isPointerInsideInteractiveZone() -> Bool {
        guard let rootView, let imageFrame = imageClipView?.frame else { return false }
        let pointInWindow = convertPoint(fromScreen: NSEvent.mouseLocation)
        let local = rootView.convert(pointInWindow, from: nil)

        if imageFrame.contains(local) {
            return true
        }

        if let toolbar = hoverToolbar, !toolbar.isHidden {
            let toolbarZone = toolbar.frame.insetBy(dx: -8, dy: -6)
            if toolbarZone.contains(local) {
                return true
            }
            // 图片与外部控制条之间的桥接走廊，确保鼠标垂直移入工具栏途中绝不闪退
            let bridgeMinX = min(imageFrame.minX, toolbar.frame.minX)
            let bridgeMaxX = max(imageFrame.maxX, toolbar.frame.maxX)
            let bridgeRect: CGRect
            if toolbarEdge == .bottom {
                bridgeRect = CGRect(
                    x: bridgeMinX,
                    y: toolbar.frame.maxY,
                    width: bridgeMaxX - bridgeMinX,
                    height: max(0, imageFrame.minY - toolbar.frame.maxY)
                )
            } else {
                bridgeRect = CGRect(
                    x: bridgeMinX,
                    y: imageFrame.maxY,
                    width: bridgeMaxX - bridgeMinX,
                    height: max(0, toolbar.frame.minY - imageFrame.maxY)
                )
            }
            if bridgeRect.contains(local) {
                return true
            }
        }
        return false
    }

    private func hideToolbarNow() {
        stopHoverMonitor()
        guard isToolbarShown else { return }
        isToolbarShown = false
        hoverToolbar?.setVisible(false, fromTopEdge: toolbarEdge == .top, animated: true)
    }

    private func stopHoverMonitor() {
        hoverMonitorTask?.cancel()
        hoverMonitorTask = nil
    }

    private func handleDragBegan() {
        isDraggingWindow = true
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = frame.origin
        hideToolbarNow()
        imageClipView?.setLifted(true)
        rootView?.updateShadow(
            rect: lastSyncedImageRect,
            cornerRadius: lastSyncedCornerRadius,
            showsBorder: showsBorder,
            isLifted: true
        )
        motionController?.beginDrag()
        if NSCursor.current != .closedHand {
            NSCursor.closedHand.set()
        }
    }

    private func handleDragMoved() {
        guard isDraggingWindow else { return }
        let now = NSEvent.mouseLocation
        let targetOrigin = CGPoint(
            x: dragStartOrigin.x + (now.x - dragStartMouse.x),
            y: dragStartOrigin.y + (now.y - dragStartMouse.y)
        )
        motionController?.updateDragOrigin(targetOrigin)
    }

    private func handleDragEnded() {
        guard isDraggingWindow else { return }
        isDraggingWindow = false
        imageClipView?.setLifted(false)
        rootView?.updateShadow(
            rect: lastSyncedImageRect,
            cornerRadius: lastSyncedCornerRadius,
            showsBorder: showsBorder,
            isLifted: false
        )
        motionController?.endDrag()
        if NSCursor.current != .openHand {
            NSCursor.openHand.set()
        }

        if isPointerInsideInteractiveZone() {
            showToolbarAndWatchPointer()
        }
    }

    private func applyScale(_ scale: CGFloat, animated: Bool) {
        let currentLayoutFrame = frame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
        let currentImageScreen = PinLayout.imageScreenFrame(
            from: currentLayoutFrame,
            imageSize: currentImageSize,
            toolbarEdge: toolbarEdge
        )

        currentScale = scale
        let newImageSize = CGSize(
            width: max(32, (baseSize.width * scale).rounded()),
            height: max(32, (baseSize.height * scale).rounded())
        )
        currentImageSize = newImageSize

        let scaledImageScreen = PinLayout.scaledImageScreenFrame(
            currentImageScreenFrame: currentImageScreen,
            newImageSize: newImageSize
        )
        let nextLayout = PinLayout.compute(
            imageScreenFrame: scaledImageScreen,
            minPanelWidth: PinHoverToolbarView.preferredWidth,
            screenVisibleFrame: nil,
            preferredEdge: toolbarEdge
        )
        let nextWindowFrame = nextLayout.panelFrame.insetBy(
            dx: -Self.shadowInset,
            dy: -Self.shadowInset
        )

        if animated {
            motionController?.animateFrame(to: nextWindowFrame)
        } else {
            motionController?.stop()
            setFrame(nextWindowFrame, display: false)
            syncVisualGeometry(for: nextWindowFrame)
        }
    }

    private func syncVisualGeometry(for panelFrame: CGRect) {
        let layoutFrame = panelFrame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
        let animatedImageHeight = max(1, layoutFrame.height - PinLayout.dockThickness)
        let aspect = baseSize.height > 0 ? baseSize.width / baseSize.height : 1
        let animatedImageWidth = min(layoutFrame.width, animatedImageHeight * aspect)
        let horizontalPad = (layoutFrame.width - animatedImageWidth) / 2.0
        let imageY: CGFloat = (toolbarEdge == .bottom) ? PinLayout.dockThickness : 0

        let imageRect = CGRect(
            x: Self.shadowInset + horizontalPad,
            y: Self.shadowInset + imageY,
            width: animatedImageWidth,
            height: animatedImageHeight
        )
        let ratio = baseSize.width > 0 ? animatedImageWidth / baseSize.width : currentScale
        let resolvedCornerRadius = min(
            baseCornerRadius * ratio,
            min(animatedImageWidth, animatedImageHeight) / 2.0
        )

        let rectChanged = abs(imageRect.origin.x - lastSyncedImageRect.origin.x) > 0.01
            || abs(imageRect.origin.y - lastSyncedImageRect.origin.y) > 0.01
            || abs(imageRect.width - lastSyncedImageRect.width) > 0.01
            || abs(imageRect.height - lastSyncedImageRect.height) > 0.01
        let radiusChanged = abs(resolvedCornerRadius - lastSyncedCornerRadius) > 0.01

        guard rectChanged || radiusChanged else { return }

        if rectChanged {
            lastSyncedImageRect = imageRect
            imageClipView?.frame = imageRect
            rootView?.updateImageTrackingRect()
        }
        if radiusChanged {
            lastSyncedCornerRadius = resolvedCornerRadius
            imageClipView?.updateCornerRadius(resolvedCornerRadius)
        }
        rootView?.updateShadow(
            rect: imageRect,
            cornerRadius: resolvedCornerRadius,
            showsBorder: showsBorder,
            isLifted: isDraggingWindow
        )
    }

    public func refreshLocalizedStrings() {
        hoverToolbar?.refreshLocalizedStrings(showsBorder: showsBorder)
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        if copiedText != nil {
            menu.addItem(makeItem(title: L10n.string(.pinMenuCopyText), action: #selector(handleCopyText)))
            menu.addItem(makeItem(title: L10n.string(.pinMenuCopyAsImage), action: #selector(handleCopyImage)))
        } else {
            menu.addItem(makeItem(title: L10n.string(.pinMenuCopyImage), action: #selector(handleCopyImage)))
            if onOCR != nil {
                menu.addItem(makeItem(title: L10n.string(.pinMenuOCR), action: #selector(handleOCR)))
            }
        }
        menu.addItem(makeItem(title: L10n.string(.pinMenuResetZoom), action: #selector(handleResetZoom)))
        menu.addItem(.separator())

        menu.addItem(makeItem(
            title: L10n.string(showsBorder ? .pinMenuHideBorder : .pinMenuShowBorder),
            action: #selector(handleToggleBorder)
        ))
        menu.addItem(makeItem(
            title: L10n.string(alphaValue < 0.99 ? .pinMenuRestoreOpacity : .pinMenuTranslucent),
            action: #selector(handleToggleOpacity)
        ))
        menu.addItem(makeItem(
            title: L10n.string(isClickThrough ? .pinMenuDisableClickThrough : .pinMenuEnableClickThrough),
            action: #selector(handleToggleClickThrough)
        ))

        menu.addItem(.separator())
        menu.addItem(makeItem(title: L10n.string(.pinMenuClose), action: #selector(closePinWindow)))
        return menu
    }

    private func makeItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func handleCopy() {
        if let copiedText, let onCopyText {
            onCopyText(copiedText)
        } else {
            onCopy(image)
        }
    }
    @objc private func handleCopyText() {
        if let copiedText {
            onCopyText?(copiedText)
        }
    }
    @objc private func handleCopyImage() { onCopy(image) }
    @objc private func handleOCR() { onOCR?(image, CGPoint(x: frame.midX, y: frame.midY)) }
    @objc private func handleResetZoom() { applyScale(1.0, animated: true) }
    @objc private func handleToggleBorder() {
        showsBorder.toggle()
        imageClipView?.setShowsBorder(showsBorder)
        // 通过 CALayer.shadowPath 开关投影，无边框模式 shadowOpacity = 0 彻底无缝融合，不触发 WindowServer 阴影重算
        rootView?.updateShadow(
            rect: lastSyncedImageRect,
            cornerRadius: lastSyncedCornerRadius,
            showsBorder: showsBorder,
            isLifted: isDraggingWindow
        )
        hoverToolbar?.updateBorderState(showsBorder: showsBorder)
    }
    @objc private func handleToggleOpacity() { alphaValue = alphaValue < 0.99 ? 1.0 : 0.6 }
    @objc private func handleToggleClickThrough() {
        isClickThrough.toggle()
        ignoresMouseEvents = isClickThrough
        if isClickThrough {
            hideToolbarNow()
        }
    }
    @objc private func closePinWindow() { onCloseRequested(self) }
}

/// 顶层透明交互容器：响应图片本体悬停/拖拽/双击与可见外部工具栏点击，其余透明空白区（含阴影外扩区）自动穿透。
@MainActor
private final class PinRootView: NSView {
    var onDoubleClick: (() -> Void)?
    var onPointerEnteredImage: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    weak var imageViewRef: NSView?
    weak var toolbarViewRef: NSView?

    private let shadowView: PinShadowView
    private var imageTrackingArea: NSTrackingArea?
    private var lastTrackingRect: CGRect?

    override init(frame frameRect: NSRect) {
        self.shadowView = PinShadowView(frame: CGRect(origin: .zero, size: frameRect.size))
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        shadowView.autoresizingMask = [.width, .height]
        addSubview(shadowView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateShadow(rect: CGRect, cornerRadius: CGFloat, showsBorder: Bool, isLifted: Bool) {
        shadowView.update(
            rect: rect,
            cornerRadius: cornerRadius,
            showsBorder: showsBorder,
            isLifted: isLifted
        )
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let toolbar = toolbarViewRef, !toolbar.isHidden, toolbar.alphaValue > 0.05,
           toolbar.frame.contains(point) {
            return super.hitTest(point)
        }
        if let imageView = imageViewRef, imageView.frame.contains(point) {
            return self
        }
        return nil
    }

    override func resetCursorRects() {
        if let imageFrame = imageViewRef?.frame {
            addCursorRect(imageFrame, cursor: .openHand)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateImageTrackingRect()
    }

    func updateImageTrackingRect() {
        let rect = imageViewRef?.frame ?? bounds
        if let lastTrackingRect, lastTrackingRect == rect, imageTrackingArea != nil {
            return
        }
        lastTrackingRect = rect

        if let imageTrackingArea {
            removeTrackingArea(imageTrackingArea)
        }
        let area = NSTrackingArea(
            rect: rect,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        imageTrackingArea = area
        window?.invalidateCursorRects(for: self)
    }

    override func mouseEntered(with event: NSEvent) {
        if NSCursor.current != .openHand {
            NSCursor.openHand.set()
        }
        onPointerEnteredImage?()
    }

    override func mouseMoved(with event: NSEvent) {
        onPointerEnteredImage?()
    }

    override func mouseExited(with event: NSEvent) {
        if NSCursor.current != .arrow {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        onDragMoved?()
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnded?()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let local = convert(event.locationInWindow, from: nil)
        guard let imageFrame = imageViewRef?.frame, imageFrame.contains(local) else { return nil }
        return menuProvider?()
    }
}

/// 独立 GPU 投影层视图：通过显式 `CALayer.shadowPath` 渲染贴图柔和投影，零离屏 alpha-mask 计算。
@MainActor
private final class PinShadowView: NSView {
    private let shadowLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        shadowLayer.masksToBounds = false
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0
        self.layer = shadowLayer
        self.wantsLayer = true
        self.layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func update(rect: CGRect, cornerRadius: CGFloat, showsBorder: Bool, isLifted: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if showsBorder, rect.width >= 1, rect.height >= 1 {
            let clamped = min(max(0, cornerRadius), min(rect.width, rect.height) / 2.0)
            let path: CGPath = clamped > 0.5
                ? CGPath(roundedRect: rect, cornerWidth: clamped, cornerHeight: clamped, transform: nil)
                : CGPath(rect: rect, transform: nil)
            shadowLayer.shadowPath = path
            shadowLayer.shadowOpacity = isLifted ? 0.40 : 0.30
            shadowLayer.shadowRadius = isLifted ? 10.0 : 8.0
            shadowLayer.shadowOffset = CGSize(width: 0, height: isLifted ? -5.0 : -3.5)
        } else {
            shadowLayer.shadowOpacity = 0
            shadowLayer.shadowPath = nil
        }
        CATransaction.commit()
    }
}

/// 独立负责图片渲染、圆角/圆形裁切与可选外边框的视图。
@MainActor
private final class PinImageClipView: NSImageView {
    private var showsBorder: Bool
    private var isLifted = false

    init(image: NSImage, cornerRadius: CGFloat, showsBorder: Bool) {
        self.showsBorder = showsBorder
        super.init(frame: .zero)
        self.image = image
        self.imageScaling = .scaleAxesIndependently
        self.wantsLayer = true
        self.layer?.cornerRadius = cornerRadius
        self.layer?.masksToBounds = true
        applyBorderStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func updateCornerRadius(_ radius: CGFloat) {
        guard let layer, abs(layer.cornerRadius - radius) > 0.01 else { return }
        layer.cornerRadius = radius
    }

    func setShowsBorder(_ visible: Bool) {
        showsBorder = visible
        applyBorderStyle()
    }

    func setLifted(_ lifted: Bool) {
        isLifted = lifted
        applyBorderStyle()
    }

    private func applyBorderStyle() {
        if showsBorder {
            layer?.borderWidth = 1.0
            layer?.borderColor = NSColor.white.withAlphaComponent(isLifted ? 0.62 : 0.34).cgColor
        } else {
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }
    }
}
