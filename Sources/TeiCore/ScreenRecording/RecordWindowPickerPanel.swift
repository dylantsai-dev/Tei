import AppKit
import CoreGraphics
import QuartzCore

/// Cap 风格单窗口悬停高亮选窗面板：
/// - **选窗态（`.picking`）**：实时复用 `WindowListProvider` 按 Z 序枚举当前屏可见窗口，鼠标悬停瞬间弹簧吸附高亮边框 + 窗口标题与尺寸胶囊，单击锁定该窗口；
/// - **锁定态（`.locked`）**：自动切为完全点击穿透（`ignoresMouseEvents = true`），仅保留清爽的窗口高亮外框与名称标签，随时点击控制条「窗口」可重新选窗；
/// - 严格位于 `RecordControlBarPanel`（`.statusBar + 1`）下方，绝不遮挡控制条交互，且因 Tei PID 过滤绝不入镜。
@MainActor
public final class RecordWindowPickerPanel: NSPanel {
    public enum InteractionMode: Equatable {
        case picking
        case locked(RecordingWindowTarget)
    }

    private let displayTarget: DisplayTarget
    private let pickerView: RecordWindowPickerView
    private var interactionMode: InteractionMode = .picking

    public var onSelectWindow: ((RecordingWindowTarget) -> Void)?
    public var onCancel: (() -> Void)?

    public init(
        displayTarget: DisplayTarget,
        initialMode: InteractionMode = .picking
    ) {
        self.displayTarget = displayTarget
        self.interactionMode = initialMode
        self.pickerView = RecordWindowPickerView(
            displayFrame: displayTarget.frame,
            scaleFactor: displayTarget.scaleFactor
        )

        super.init(
            contentRect: displayTarget.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true

        pickerView.frame = CGRect(origin: .zero, size: displayTarget.frame.size)
        pickerView.autoresizingMask = [.width, .height]
        pickerView.onSelectWindow = { [weak self] target in
            self?.onSelectWindow?(target)
        }
        pickerView.onCancel = { [weak self] in
            self?.onCancel?()
        }
        contentView = pickerView

        apply(mode: initialMode)
    }

    public override var canBecomeKey: Bool { interactionMode == .picking }
    public override var canBecomeMain: Bool { false }

    /// 避免系统把无边框全屏遮罩向下推离菜单栏，确保窗口坐标 1:1 严丝合缝。
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    public func apply(mode: InteractionMode) {
        interactionMode = mode
        switch mode {
        case .picking:
            ignoresMouseEvents = false
            pickerView.enterPickingMode()
        case .locked(let target):
            ignoresMouseEvents = true
            pickerView.enterLockedMode(target: target)
        }
    }

    public func stopAnimations() {
        pickerView.stopAnimations()
    }

    /// 纯逻辑窗口枚举与命中解析器（供实时悬停与单元测试直接验证，零辅助功能权限）。
    public static func windowTargets(
        from infoList: [[String: Any]],
        excludingPID: pid_t,
        displayFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> [RecordingWindowTarget] {
        let detected = WindowListProvider.parseWindowInfoList(
            infoList,
            excludingPID: excludingPID,
            displayFrame: displayFrame,
            primaryDisplayHeight: primaryDisplayHeight
        )

        var appNameByWindowID: [Int: String] = [:]
        var titleByWindowID: [Int: String] = [:]
        for dict in infoList {
            let num = (dict[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
            guard num > 0 else { continue }
            if let owner = dict[kCGWindowOwnerName as String] as? String {
                appNameByWindowID[num] = owner
            }
            if let name = dict[kCGWindowName as String] as? String {
                titleByWindowID[num] = name
            }
        }

        return detected.compactMap { region -> RecordingWindowTarget? in
            guard region.windowNumber > 0 else { return nil }
            let screenRect = CGRect(
                x: displayFrame.origin.x + region.rectInView.origin.x,
                y: displayFrame.origin.y + region.rectInView.origin.y,
                width: region.rectInView.width,
                height: region.rectInView.height
            )
            let appName = appNameByWindowID[region.windowNumber] ?? region.title ?? ""
            let rawTitle = titleByWindowID[region.windowNumber] ?? ""
            return RecordingWindowTarget(
                windowID: CGWindowID(region.windowNumber),
                ownerPID: region.ownerPID,
                appName: appName,
                title: rawTitle,
                frameInScreen: screenRect
            )
        }
    }

    /// 命中屏幕全局坐标下 Z 序最靠前的可见应用窗口。
    public static func hitWindow(
        atScreenPoint screenPoint: CGPoint,
        in targets: [RecordingWindowTarget]
    ) -> RecordingWindowTarget? {
        targets.first { $0.frameInScreen.contains(screenPoint) }
    }
}

@MainActor
private final class RecordWindowPickerView: NSView {
    private let displayFrame: CGRect
    private let scaleFactor: CGFloat

    var onSelectWindow: ((RecordingWindowTarget) -> Void)?
    var onCancel: (() -> Void)?

    private let dimMaskLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let innerGlowLayer = CAShapeLayer()

    private let badgeContainer = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: false)
    private let badgeLabel = NSTextField(labelWithString: "")
    private let hintContainer = LiquidGlassSurfaceView(isCapsule: true, style: .regular, isInteractive: false)
    private let hintLabel = NSTextField(labelWithString: "")

    private var springAnimator: SnapPreviewAnimator?
    private var cachedWindows: [RecordingWindowTarget] = []
    private var hoveredWindow: RecordingWindowTarget?
    private var isPicking = true
    private var trackingAreaRef: NSTrackingArea?

    init(displayFrame: CGRect, scaleFactor: CGFloat) {
        self.displayFrame = displayFrame
        self.scaleFactor = max(1.0, scaleFactor)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        appearance = NSAppearance(named: .darkAqua)

        dimMaskLayer.fillRule = .evenOdd
        dimMaskLayer.fillColor = NSColor.black.withAlphaComponent(0.28).cgColor
        layer?.addSublayer(dimMaskLayer)

        innerGlowLayer.fillColor = NSColor(srgbRed: 0.14, green: 0.64, blue: 1.0, alpha: 0.08).cgColor
        innerGlowLayer.strokeColor = nil
        layer?.addSublayer(innerGlowLayer)

        borderLayer.fillColor = nil
        borderLayer.strokeColor = NSColor(srgbRed: 0.20, green: 0.72, blue: 1.0, alpha: 0.96).cgColor
        borderLayer.lineWidth = 2.6
        borderLayer.lineJoin = .round
        layer?.addSublayer(borderLayer)

        badgeLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        badgeLabel.textColor = NSColor.white.withAlphaComponent(0.96)
        badgeLabel.lineBreakMode = .byTruncatingMiddle
        badgeLabel.maximumNumberOfLines = 1
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        let badgeHost = NSView()
        badgeHost.addSubview(badgeLabel)
        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: badgeHost.leadingAnchor, constant: 12),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeHost.trailingAnchor, constant: -12),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeHost.centerYAnchor),
        ])
        badgeContainer.contentView = badgeHost
        badgeContainer.isHidden = true
        addSubview(badgeContainer)

        hintLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        hintLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        hintLabel.stringValue = L10n.string(.recordPickWindowHint)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        let hintHost = NSView()
        hintHost.addSubview(hintLabel)
        NSLayoutConstraint.activate([
            hintLabel.leadingAnchor.constraint(equalTo: hintHost.leadingAnchor, constant: 14),
            hintLabel.trailingAnchor.constraint(equalTo: hintHost.trailingAnchor, constant: -14),
            hintLabel.centerYAnchor.constraint(equalTo: hintHost.centerYAnchor),
        ])
        hintContainer.contentView = hintHost
        addSubview(hintContainer)

        self.springAnimator = SnapPreviewAnimator(hostView: self) { [weak self] frame in
            self?.renderHighlight(viewRect: frame.rect)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isPicking }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        guard isPicking else {
            trackingAreaRef = nil
            return
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func layout() {
        super.layout()
        dimMaskLayer.frame = bounds
        innerGlowLayer.frame = bounds
        borderLayer.frame = bounds
        layoutTopHint()
    }

    func enterPickingMode() {
        isPicking = true
        hintContainer.isHidden = false
        dimMaskLayer.isHidden = false
        innerGlowLayer.isHidden = false
        refreshWindowSnapshot()
        updateTrackingAreas()
        updateHover(atScreenPoint: NSEvent.mouseLocation)
        NSCursor.pointingHand.set()
    }

    func enterLockedMode(target: RecordingWindowTarget) {
        isPicking = false
        hoveredWindow = target
        hintContainer.isHidden = true
        dimMaskLayer.isHidden = true
        innerGlowLayer.isHidden = true
        updateTrackingAreas()
        let local = localRect(fromScreenRect: target.frameInScreen)
        springAnimator?.stop()
        renderHighlight(viewRect: local)
        updateBadge(for: target, viewRect: local)
        NSCursor.arrow.set()
    }

    func stopAnimations() {
        springAnimator?.stop()
    }

    override func mouseMoved(with event: NSEvent) {
        guard isPicking else { return }
        updateHover(atScreenPoint: NSEvent.mouseLocation)
    }

    override func mouseDown(with event: NSEvent) {
        guard isPicking else { return }
        refreshWindowSnapshot()
        let point = NSEvent.mouseLocation
        if let target = RecordWindowPickerPanel.hitWindow(atScreenPoint: point, in: cachedWindows) ?? hoveredWindow {
            onSelectWindow?(target)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49),
           isPicking,
           let target = hoveredWindow {
            onSelectWindow?(target)
            return
        }
        super.keyDown(with: event)
    }

    private func refreshWindowSnapshot() {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? displayFrame.height
        let rawList = (CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]]) ?? []
        cachedWindows = RecordWindowPickerPanel.windowTargets(
            from: rawList,
            excludingPID: ProcessInfo.processInfo.processIdentifier,
            displayFrame: displayFrame,
            primaryDisplayHeight: primaryHeight
        )
    }

    private func updateHover(atScreenPoint screenPoint: CGPoint) {
        let hit = RecordWindowPickerPanel.hitWindow(atScreenPoint: screenPoint, in: cachedWindows)
            ?? cachedWindows.first
        hoveredWindow = hit
        guard let hit else {
            springAnimator?.stop()
            renderHighlight(viewRect: nil)
            badgeContainer.isHidden = true
            return
        }
        let local = localRect(fromScreenRect: hit.frameInScreen)
        springAnimator?.transition(to: local)
        updateBadge(for: hit, viewRect: local)
    }

    private func localRect(fromScreenRect screenRect: CGRect) -> CGRect {
        CGRect(
            x: screenRect.minX - displayFrame.minX,
            y: screenRect.minY - displayFrame.minY,
            width: screenRect.width,
            height: screenRect.height
        )
    }

    private func renderHighlight(viewRect: CGRect?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if let rect = viewRect, rect.width >= 2, rect.height >= 2 {
            let cornerR: CGFloat = 11.0
            let rounded = CGPath(roundedRect: rect, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)
            borderLayer.path = rounded
            innerGlowLayer.path = rounded

            if isPicking {
                let mask = CGMutablePath()
                mask.addRect(bounds)
                mask.addPath(rounded)
                dimMaskLayer.path = mask
            }
        } else {
            borderLayer.path = nil
            innerGlowLayer.path = nil
            if isPicking {
                dimMaskLayer.path = CGPath(rect: bounds, transform: nil)
            }
        }

        CATransaction.commit()
    }

    private func updateBadge(for target: RecordingWindowTarget, viewRect: CGRect) {
        let pxW = Int((target.frameInScreen.width * scaleFactor).rounded())
        let pxH = Int((target.frameInScreen.height * scaleFactor).rounded())
        let title = target.displayTitle.isEmpty ? "\(pxW) × \(pxH)" : "\(target.displayTitle)  ·  \(pxW) × \(pxH)"
        badgeLabel.stringValue = title
        let textW = min(440, ceil(badgeLabel.intrinsicContentSize.width))
        let pillW = textW + 24
        let pillH: CGFloat = 30

        let x: CGFloat
        let y: CGFloat
        if isPicking {
            x = min(max(viewRect.midX - pillW / 2, 16), max(16, bounds.width - pillW - 16))
            y = min(max(viewRect.midY - pillH / 2, 86), max(86, bounds.height - pillH - 64))
        } else {
            x = min(max(viewRect.minX + 12, 12), max(12, bounds.width - pillW - 12))
            y = min(max(viewRect.maxY - pillH - 12, 12), max(12, bounds.height - pillH - 12))
        }
        badgeContainer.frame = CGRect(x: round(x), y: round(y), width: ceil(pillW), height: pillH)
        badgeContainer.isHidden = false
    }

    private func layoutTopHint() {
        let textW = ceil(hintLabel.intrinsicContentSize.width)
        let w = textW + 28
        let h: CGFloat = 32
        let x = round((bounds.width - w) / 2)
        let y = round(bounds.height - h - 44)
        hintContainer.frame = CGRect(x: x, y: y, width: w, height: h)
    }
}
