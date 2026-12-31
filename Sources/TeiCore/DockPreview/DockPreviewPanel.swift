import AppKit
import CoreGraphics
import QuartzCore

/// Dock 悬停原生液态玻璃窗口预览浮窗：
/// - 严格遵循 `hasShadow = false` + `GlassPanelContainerView(shadowPadding: 14)` + `LiquidGlassSurfaceView` 无黑边规范；
/// - 非激活悬浮面板（`.nonactivatingPanel`、`canBecomeKey = false`），层级高于系统 Dock，悬停绝不抢占当前应用焦点；
/// - 支持两阶段极速出图（先用 LRU 缓存 `<5ms` 秒显，后台并发 `SCScreenshotManager` 刷新到位零闪烁）与单击直达切窗。
@MainActor
public final class DockPreviewPanel: NSPanel {
    /// 充足的透明留白（20pt），让每张独立液态玻璃卡片自带的原生投影平滑衰减至 alpha = 0，零黑边零裁切。
    public static let shadowPadding: CGFloat = 20

    public var onSelectWindow: ((DockWindowItem) -> Void)?
    public var onCloseWindow: ((DockWindowItem) -> Void)?

    private let contentRootView: DockPreviewContentView
    private var currentVisibleFrame: CGRect = .zero
    private var currentHoverBridgeRect: CGRect = .zero
    private var isShowing = false

    public var visiblePanelFrameInScreen: CGRect { currentVisibleFrame }
    public var activeHoverBridgeRectInScreen: CGRect { currentHoverBridgeRect }
    public var isCurrentlyShown: Bool { isShowing }

    public init() {
        self.contentRootView = DockPreviewContentView()

        let initialVisible = CGRect(x: 0, y: 0, width: 224, height: DockPreviewLayoutCalculator.popoverHeight)
        let initialPanelFrame = GlassPanelContainerView.expandedFrame(
            for: initialVisible,
            shadowPadding: Self.shadowPadding
        )
        super.init(
            contentRect: initialPanelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        alphaValue = 0

        contentRootView.onSelectWindow = { [weak self] item in
            self?.onSelectWindow?(item)
        }
        contentRootView.onCloseWindow = { [weak self] item in
            self?.onCloseWindow?(item)
        }

        let container = GlassPanelContainerView(
            surfaceView: contentRootView,
            shadowPadding: Self.shadowPadding
        )
        container.frame = CGRect(origin: .zero, size: initialPanelFrame.size)
        container.autoresizingMask = [.width, .height]
        contentView = container
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    /// 禁止 AppKit 对透明阴影留白区进行屏幕边缘纠偏，保证浮窗与计算坐标严丝合缝。
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    public func present(
        app: DockHoveredApp,
        appIcon: NSImage?,
        windows: [DockWindowItem],
        layout: DockPreviewLayout
    ) {
        currentVisibleFrame = layout.visibleFrame
        currentHoverBridgeRect = layout.hoverBridgeRect

        contentRootView.configure(
            appIcon: appIcon,
            windows: windows,
            contentTrackWidth: layout.contentTrackWidth,
            requiresHorizontalScroll: layout.requiresHorizontalScroll
        )

        let panelFrame = GlassPanelContainerView.expandedFrame(
            for: layout.visibleFrame,
            shadowPadding: Self.shadowPadding
        )
        let wasShowing = isShowing
        isShowing = true

        if !wasShowing {
            setFrame(panelFrame, display: true, animate: false)
            alphaValue = 0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.08
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 1.0
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.08
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().setFrame(panelFrame, display: true)
                self.animator().alphaValue = 1.0
            }
            orderFrontRegardless()
        }
    }

    /// 后台实时截图就绪后，原位刷新对应卡片缩略图，零重排零闪烁。
    public func updateThumbnail(_ image: CGImage, for windowID: CGWindowID) {
        guard isShowing else { return }
        contentRootView.updateThumbnail(image, for: windowID)
    }

    public func dismiss(animated: Bool = true) {
        guard isShowing || isVisible else { return }
        isShowing = false
        currentVisibleFrame = .zero
        currentHoverBridgeRect = .zero

        if !animated {
            alphaValue = 0
            orderOut(nil)
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShowing else { return }
                self.orderOut(nil)
            }
        })
    }
}

// MARK: - 无大底框透明编排容器（零外围底托，承载多张独立悬浮的原生液态玻璃卡片）

@MainActor
private final class DockPreviewContentView: NSView {
    /// 上下透明溢出区，确保超过 4 窗开启横向滚动时，各液态玻璃卡片的上下原生投影仍不被裁剪。
    private static let verticalShadowOverflow: CGFloat = 18

    var onSelectWindow: ((DockWindowItem) -> Void)?
    var onCloseWindow: ((DockWindowItem) -> Void)?

    private let scrollView = HorizontalWheelScrollView()
    private let cardsContainer = NSView()
    private var cardViews: [DockPreviewCardView] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
        appearance = NSAppearance(named: .darkAqua)

        cardsContainer.wantsLayer = true
        cardsContainer.layer?.backgroundColor = NSColor.clear.cgColor
        cardsContainer.layer?.masksToBounds = false

        scrollView.wantsLayer = true
        scrollView.layer?.masksToBounds = false
        scrollView.clipsToBounds = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.wantsLayer = true
        scrollView.contentView.clipsToBounds = false
        scrollView.contentView.layer?.masksToBounds = false
        scrollView.documentView = cardsContainer

        addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: -Self.verticalShadowOverflow),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: Self.verticalShadowOverflow),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    func configure(
        appIcon: NSImage?,
        windows: [DockWindowItem],
        contentTrackWidth: CGFloat,
        requiresHorizontalScroll: Bool
    ) {
        // 常规 1–4 窗不裁剪，让所有独立液态玻璃卡片四边原生投影自由溢出至透明留白区；超过 4 窗仅左右裁剪滚动
        scrollView.clipsToBounds = requiresHorizontalScroll
        scrollView.contentView.clipsToBounds = requiresHorizontalScroll
        scrollView.contentView.layer?.masksToBounds = requiresHorizontalScroll

        for card in cardViews {
            card.removeFromSuperview()
        }
        cardViews.removeAll(keepingCapacity: true)

        let cardW = DockPreviewLayoutCalculator.cardWidth
        let cardH = DockPreviewLayoutCalculator.cardHeight
        let spacing = DockPreviewLayoutCalculator.cardSpacing
        let vPad = Self.verticalShadowOverflow

        cardsContainer.frame = CGRect(
            x: 0,
            y: 0,
            width: max(cardW, contentTrackWidth),
            height: cardH + vPad * 2
        )
        for (idx, item) in windows.enumerated() {
            let x = CGFloat(idx) * (cardW + spacing)
            let card = DockPreviewCardView(
                frame: CGRect(x: x, y: vPad, width: cardW, height: cardH),
                item: item,
                fallbackAppIcon: appIcon
            )
            card.onClicked = { [weak self] clickedItem in
                self?.onSelectWindow?(clickedItem)
            }
            card.onCloseClicked = { [weak self] closedItem in
                self?.onCloseWindow?(closedItem)
            }
            cardsContainer.addSubview(card)
            cardViews.append(card)
        }
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func updateThumbnail(_ image: CGImage, for windowID: CGWindowID) {
        for card in cardViews where card.item.windowID == windowID {
            card.applyThumbnail(image)
        }
    }
}

// MARK: - 独立原生液态玻璃窗口预览卡片（无大底框、单层通透交互玻璃 + 同心圆角截图 + 悬停亮框与 ✕ 关闭）

@MainActor
private final class DockPreviewCardView: NSView {
    private static let outerCornerRadius: CGFloat = 16
    private static let innerInset: CGFloat = 7
    private static let innerCornerRadius: CGFloat = 9
    private static let thumbSlotHeight: CGFloat = 122
    private static let titleBottomInset: CGFloat = 7
    private static let titleHeight: CGFloat = 18

    private(set) var item: DockWindowItem
    var onClicked: ((DockWindowItem) -> Void)?
    var onCloseClicked: ((DockWindowItem) -> Void)?

    private let glassSurface = LiquidGlassSurfaceView(
        cornerRadius: DockPreviewCardView.outerCornerRadius,
        isCapsule: false,
        style: .regular,
        isInteractive: true
    )
    private let cardContentHost = NSView()
    private let thumbnailFrameView = NSView()
    private let thumbnailImageView = NSImageView()
    private let fallbackIconView = NSImageView()
    private let minimizedBadge = NSTextField(labelWithString: "")
    private let closeButton = DockCardCloseButton()
    private let hoverRingLayer = CALayer()
    private let titleLabel = NSTextField(labelWithString: "")

    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var currentContentAspectSize: CGSize

    init(frame frameRect: NSRect, item: DockWindowItem, fallbackAppIcon: NSImage?) {
        self.item = item
        if let thumb = item.thumbnail, thumb.width > 0, thumb.height > 0 {
            self.currentContentAspectSize = CGSize(width: thumb.width, height: thumb.height)
        } else if item.frameInScreen.width >= 80, item.frameInScreen.height >= 60 {
            self.currentContentAspectSize = item.frameInScreen.size
        } else {
            self.currentContentAspectSize = CGSize(width: 16, height: 10)
        }

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
        toolTip = item.displayTitle

        glassSurface.frame = bounds
        glassSurface.autoresizingMask = [.width, .height]

        cardContentHost.wantsLayer = true
        cardContentHost.layer?.backgroundColor = NSColor.clear.cgColor
        cardContentHost.translatesAutoresizingMaskIntoConstraints = false
        glassSurface.contentView = cardContentHost
        addSubview(glassSurface)

        // 按窗口真实比例紧贴包裹的同心圆角截图容器（零多余黑边填充，直接透出底层液态玻璃）
        thumbnailFrameView.wantsLayer = true
        thumbnailFrameView.layer?.cornerRadius = Self.innerCornerRadius
        thumbnailFrameView.layer?.masksToBounds = true
        thumbnailFrameView.layer?.backgroundColor = NSColor.clear.cgColor
        thumbnailFrameView.layer?.borderWidth = 0.5
        thumbnailFrameView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        thumbnailImageView.imageScaling = .scaleAxesIndependently
        thumbnailImageView.autoresizingMask = [.width, .height]

        fallbackIconView.image = fallbackAppIcon
        fallbackIconView.imageScaling = .scaleProportionallyUpOrDown
        fallbackIconView.translatesAutoresizingMaskIntoConstraints = false

        minimizedBadge.font = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        minimizedBadge.textColor = NSColor.white.withAlphaComponent(0.94)
        minimizedBadge.stringValue = " \(L10n.string(.dockPreviewMinimized)) "
        minimizedBadge.wantsLayer = true
        minimizedBadge.drawsBackground = false
        minimizedBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.56).cgColor
        minimizedBadge.layer?.cornerRadius = 5
        minimizedBadge.layer?.masksToBounds = true
        minimizedBadge.isHidden = !item.isMinimized
        minimizedBadge.translatesAutoresizingMaskIntoConstraints = false

        closeButton.alphaValue = 0
        closeButton.toolTip = L10n.string(.dockPreviewCloseWindowTooltip)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.onClick = { [weak self] in
            guard let self else { return }
            self.onCloseClicked?(self.item)
        }

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = LiquidGlassPalette.primaryForeground
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.stringValue = item.displayTitle

        // 常态不干扰液态玻璃自带折射高光边，悬停时平滑点亮同心天蓝选框
        hoverRingLayer.cornerRadius = Self.outerCornerRadius
        hoverRingLayer.borderWidth = 0
        hoverRingLayer.borderColor = NSColor.clear.cgColor
        hoverRingLayer.backgroundColor = NSColor.clear.cgColor
        hoverRingLayer.zPosition = 20

        thumbnailFrameView.addSubview(thumbnailImageView)
        cardContentHost.addSubview(thumbnailFrameView)
        cardContentHost.addSubview(fallbackIconView)
        cardContentHost.addSubview(minimizedBadge)
        cardContentHost.addSubview(titleLabel)
        cardContentHost.addSubview(closeButton)
        layer?.addSublayer(hoverRingLayer)

        NSLayoutConstraint.activate([
            fallbackIconView.centerXAnchor.constraint(equalTo: cardContentHost.centerXAnchor),
            fallbackIconView.topAnchor.constraint(
                equalTo: cardContentHost.topAnchor,
                constant: Self.innerInset + (Self.thumbSlotHeight - 46) / 2
            ),
            fallbackIconView.widthAnchor.constraint(equalToConstant: 46),
            fallbackIconView.heightAnchor.constraint(equalToConstant: 46),

            minimizedBadge.trailingAnchor.constraint(equalTo: cardContentHost.trailingAnchor, constant: -11),
            minimizedBadge.bottomAnchor.constraint(
                equalTo: cardContentHost.bottomAnchor,
                constant: -(Self.titleBottomInset + Self.titleHeight + 10)
            ),

            closeButton.topAnchor.constraint(equalTo: cardContentHost.topAnchor, constant: 10),
            closeButton.trailingAnchor.constraint(equalTo: cardContentHost.trailingAnchor, constant: -10),
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        if let thumb = item.thumbnail {
            applyThumbnail(thumb)
        } else {
            thumbnailFrameView.isHidden = true
            fallbackIconView.isHidden = false
            layoutCardElements()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        layoutCardElements()
    }

    func applyThumbnail(_ cgImage: CGImage) {
        item = item.withThumbnail(cgImage)
        if cgImage.width > 0, cgImage.height > 0 {
            currentContentAspectSize = CGSize(width: cgImage.width, height: cgImage.height)
        }
        let nsImg = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        thumbnailImageView.image = nsImg
        thumbnailFrameView.isHidden = false
        fallbackIconView.isHidden = true
        layoutCardElements()
    }

    private func layoutCardElements() {
        hoverRingLayer.frame = bounds

        let w = bounds.width
        let h = bounds.height
        let slotW = max(1, w - Self.innerInset * 2)
        let slotH = Self.thumbSlotHeight

        // AppKit 原点在左下：底部放置居中单行标题，上方居中排布按原窗比例贴合的圆角缩略图
        titleLabel.frame = CGRect(
            x: 10,
            y: Self.titleBottomInset,
            width: max(1, w - 20),
            height: Self.titleHeight
        )

        let aspectW = max(1, currentContentAspectSize.width)
        let aspectH = max(1, currentContentAspectSize.height)
        let scale = min(slotW / aspectW, slotH / aspectH)
        let fittedW = max(72, round(aspectW * scale))
        let fittedH = max(52, round(aspectH * scale))

        let slotTopY = h - Self.innerInset
        let slotBottomY = slotTopY - slotH
        let thumbX = round((w - fittedW) / 2)
        let thumbY = round(slotBottomY + (slotH - fittedH) / 2)

        thumbnailFrameView.frame = CGRect(x: thumbX, y: thumbY, width: fittedW, height: fittedH)
        thumbnailImageView.frame = thumbnailFrameView.bounds
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateHoverStyle()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateHoverStyle()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        let closeRect = convert(closeButton.bounds, from: closeButton)
        if closeButton.alphaValue > 0.05 && closeRect.contains(local) {
            return
        }
        onClicked?(item)
    }

    private func updateHoverStyle() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.10)
        if isHovered {
            hoverRingLayer.borderColor = NSColor(srgbRed: 0.30, green: 0.76, blue: 1.0, alpha: 0.94).cgColor
            hoverRingLayer.borderWidth = 1.75
        } else {
            hoverRingLayer.borderColor = NSColor.clear.cgColor
            hoverRingLayer.borderWidth = 0
        }
        CATransaction.commit()

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: isHovered ? .semibold : .medium)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            closeButton.animator().alphaValue = isHovered ? 1.0 : 0.0
        }
    }
}

// MARK: - 卡片右上角悬停关闭圆钮

@MainActor
private final class DockCardCloseButton: NSView {
    var onClick: (() -> Void)?

    private let symbolView = NSImageView()
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75

        let cfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
        symbolView.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        symbolView.contentTintColor = NSColor.white.withAlphaComponent(0.95)
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbolView)
        NSLayoutConstraint.activate([
            symbolView.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refreshAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        refreshAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        refreshAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        isPressed = false
        refreshAppearance()
        if inside {
            onClick?()
        }
    }

    private func refreshAppearance() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.08)
        if isPressed {
            layer?.backgroundColor = NSColor(srgbRed: 0.86, green: 0.20, blue: 0.16, alpha: 0.96).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.42).cgColor
        } else if isHovered {
            layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 0.94).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.36).cgColor
        } else {
            layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 0.78).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        }
        CATransaction.commit()
    }
}

// MARK: - 滚轮横向滚动容器

@MainActor
private final class HorizontalWheelScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard let docView = documentView else {
            super.scrollWheel(with: event)
            return
        }
        let maxOffsetX = max(0, docView.bounds.width - contentView.bounds.width)
        guard maxOffsetX > 0.5 else { return }

        // 同时支持触控板双指左右滑动与普通鼠标滚轮上下滚动驱动横向卡片条
        let rawDelta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ? -event.scrollingDeltaX
            : -event.scrollingDeltaY
        let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 18.0
        let nextX = min(max(contentView.bounds.origin.x + rawDelta * multiplier, 0), maxOffsetX)
        contentView.scroll(to: NSPoint(x: nextX, y: 0))
        reflectScrolledClipView(contentView)
    }
}
