import AppKit
import QuartzCore

/// 区域录屏高亮外框悬浮窗：
/// - **准备态（开录前）**：支持直接按住拖动平移、拖动四角/四边缩放及方向键微调，实时显示像素尺寸，底部控制条同步跟随；
/// - **录制态（开录后）**：自动切为完全点击穿透（`ignoresMouseEvents = true`），暂停态切换暖琥珀虚线提示；
/// - 严格遵循 `hasShadow = false` + 空心描边 `shadowPath`，零 160Hz 离屏阴影开销，且因 Tei PID 被 `SCContentFilter` 排除而绝不入镜。
@MainActor
public final class RecordRegionFramePanel: NSPanel {
    public static let outerPadding: CGFloat = 10
    private static let minimumRegionDimension: CGFloat = 64

    private let screenFrame: CGRect
    private let scaleFactor: CGFloat
    private let onRegionChanged: ((CGRect) -> Void)?
    private let frameView: RecordRegionInteractiveView

    public private(set) var currentRegionInScreen: CGRect
    private var isRecordingActive = false

    public init(
        captureRectInScreen: CGRect,
        screenFrame: CGRect = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900),
        scaleFactor: CGFloat = NSScreen.main?.backingScaleFactor ?? 2.0,
        onRegionChanged: ((CGRect) -> Void)? = nil
    ) {
        self.currentRegionInScreen = captureRectInScreen.standardized
        self.screenFrame = screenFrame
        self.scaleFactor = max(1.0, scaleFactor)
        self.onRegionChanged = onRegionChanged
        self.frameView = RecordRegionInteractiveView(
            outerPadding: Self.outerPadding,
            scaleFactor: self.scaleFactor
        )

        let expanded = self.currentRegionInScreen.insetBy(dx: -Self.outerPadding, dy: -Self.outerPadding)
        super.init(
            contentRect: expanded,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        frameView.frame = CGRect(origin: .zero, size: expanded.size)
        frameView.autoresizingMask = [.width, .height]
        frameView.regionInScreenProvider = { [weak self] in
            self?.currentRegionInScreen ?? .zero
        }
        frameView.screenBoundsProvider = { [weak self] in
            self?.screenFrame ?? .zero
        }
        frameView.onApplyRegion = { [weak self] nextRect in
            self?.applyUpdatedRegion(nextRect)
        }
        contentView = frameView
        frameView.updateSizeBadge(for: currentRegionInScreen)
    }

    public override var canBecomeKey: Bool { !isRecordingActive }
    public override var canBecomeMain: Bool { false }

    /// 禁止 AppKit 默认将窗口强制压到菜单栏下方，确保录屏框可以严丝合缝贴齐屏幕最顶端（且逻辑坐标与实际窗口坐标 100% 同步）。
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    public func setRecording(_ recording: Bool) {
        isRecordingActive = recording
        ignoresMouseEvents = recording
        frameView.setRecording(recording)
        if recording {
            NSCursor.arrow.set()
        }
    }

    public func setPaused(_ paused: Bool) {
        frameView.setPaused(paused)
    }

    public override func keyDown(with event: NSEvent) {
        guard !isRecordingActive else {
            super.keyDown(with: event)
            return
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: nudgeRegion(dx: -step, dy: 0)
        case 124: nudgeRegion(dx: step, dy: 0)
        case 125: nudgeRegion(dx: 0, dy: -step)
        case 126: nudgeRegion(dx: 0, dy: step)
        default: super.keyDown(with: event)
        }
    }

    /// 供键盘微调与单元测试使用的纯坐标约束更新入口。
    public func applyUpdatedRegion(_ candidate: CGRect) {
        let clamped = Self.clampRegion(
            candidate,
            within: screenFrame,
            minimumDimension: Self.minimumRegionDimension
        )
        guard clamped != currentRegionInScreen else { return }
        currentRegionInScreen = clamped
        let expanded = clamped.insetBy(dx: -Self.outerPadding, dy: -Self.outerPadding)
        setFrame(expanded, display: false, animate: false)
        frameView.updateSizeBadge(for: clamped)
        onRegionChanged?(clamped)
    }

    private func nudgeRegion(dx: CGFloat, dy: CGFloat) {
        var engine = SelectionInteractionEngine(initialRect: currentRegionInScreen)
        engine.nudge(dx: dx, dy: dy, in: screenFrame)
        applyUpdatedRegion(engine.selectionRect)
    }

    public static func clampRegion(
        _ rect: CGRect,
        within bounds: CGRect,
        minimumDimension: CGFloat = 64
    ) -> CGRect {
        let std = rect.standardized
        guard bounds.width >= minimumDimension, bounds.height >= minimumDimension else {
            return std
        }
        let w = min(max(round(std.width), minimumDimension), bounds.width)
        let h = min(max(round(std.height), minimumDimension), bounds.height)
        let x = min(max(round(std.minX), bounds.minX), bounds.maxX - w)
        let y = min(max(round(std.minY), bounds.minY), bounds.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

@MainActor
private final class RecordRegionInteractiveView: NSView {
    private let outerPadding: CGFloat
    private let scaleFactor: CGFloat

    var regionInScreenProvider: (() -> CGRect)?
    var screenBoundsProvider: (() -> CGRect)?
    var onApplyRegion: ((CGRect) -> Void)?

    private let interiorTintLayer = CALayer()
    private let borderLayer = CAShapeLayer()
    private let bracketsLayer = CAShapeLayer()
    private let sizeBadge = NSTextField(labelWithString: "")

    private var engine = SelectionInteractionEngine()
    private var isRecording = false
    private var isPaused = false
    private var trackingAreaRef: NSTrackingArea?
    private var lastLaidOutBounds: CGRect = .zero

    init(outerPadding: CGFloat, scaleFactor: CGFloat) {
        self.outerPadding = outerPadding
        self.scaleFactor = scaleFactor
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // 准备态极淡底色（3% 透明度），确保窗口内部可顺滑命中拖拽移动
        interiorTintLayer.backgroundColor = NSColor.white.withAlphaComponent(0.03).cgColor
        interiorTintLayer.cornerRadius = 3
        layer?.addSublayer(interiorTintLayer)

        borderLayer.fillColor = nil
        borderLayer.lineWidth = 2.0
        borderLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        borderLayer.lineDashPattern = [6, 4]
        borderLayer.shadowColor = NSColor(srgbRed: 1.0, green: 0.28, blue: 0.24, alpha: 0.85).cgColor
        borderLayer.shadowRadius = 4.0
        borderLayer.shadowOffset = .zero
        borderLayer.shadowOpacity = 0.55
        layer?.addSublayer(borderLayer)

        bracketsLayer.fillColor = nil
        bracketsLayer.strokeColor = NSColor.white.withAlphaComponent(0.98).cgColor
        bracketsLayer.lineWidth = 2.6
        bracketsLayer.lineCap = .round
        bracketsLayer.lineJoin = .round
        layer?.addSublayer(bracketsLayer)

        sizeBadge.wantsLayer = true
        sizeBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        sizeBadge.textColor = NSColor.white.withAlphaComponent(0.96)
        sizeBadge.drawsBackground = false
        sizeBadge.alignment = .center
        sizeBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        sizeBadge.layer?.cornerRadius = 6
        sizeBadge.layer?.masksToBounds = true
        addSubview(sizeBadge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { !isRecording }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        guard !isRecording else {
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
        guard bounds != lastLaidOutBounds else { return }
        lastLaidOutBounds = bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let innerRect = bounds.insetBy(dx: outerPadding, dy: outerPadding)
        interiorTintLayer.frame = innerRect

        borderLayer.frame = bounds
        let inset = max(1.0, outerPadding - 1.5)
        let strokeRect = bounds.insetBy(dx: inset, dy: inset)
        let path = CGPath(roundedRect: strokeRect, cornerWidth: 3.0, cornerHeight: 3.0, transform: nil)
        borderLayer.path = path
        borderLayer.shadowPath = path.copy(
            strokingWithWidth: borderLayer.lineWidth,
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 10
        )

        bracketsLayer.frame = bounds
        bracketsLayer.path = makeCornerBracketsPath(in: strokeRect)

        CATransaction.commit()
        layoutSizeBadge(inside: innerRect)
    }

    func updateSizeBadge(for regionInScreen: CGRect) {
        let pxW = Int((regionInScreen.width * scaleFactor).rounded())
        let pxH = Int((regionInScreen.height * scaleFactor).rounded())
        sizeBadge.stringValue = " \(pxW) × \(pxH) "
        layoutSizeBadge(inside: bounds.insetBy(dx: outerPadding, dy: outerPadding))
    }

    func setRecording(_ recording: Bool) {
        guard isRecording != recording else { return }
        isRecording = recording
        isPaused = false
        interiorTintLayer.isHidden = recording
        bracketsLayer.isHidden = recording
        sizeBadge.isHidden = recording
        updateTrackingAreas()
        applyBorderAppearance()
    }

    func setPaused(_ paused: Bool) {
        guard isRecording, isPaused != paused else { return }
        isPaused = paused
        applyBorderAppearance()
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isRecording else { return }
        updateCursor(atScreenPoint: NSEvent.mouseLocation)
    }

    override func mouseExited(with event: NSEvent) {
        guard !isRecording, !engine.isInteracting else { return }
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        guard !isRecording,
              let region = regionInScreenProvider?(),
              let screenBounds = screenBoundsProvider?()
        else { return }

        let screenPt = NSEvent.mouseLocation
        engine = SelectionInteractionEngine(initialRect: region)
        let handle = engine.hitTest(point: screenPt)
        guard handle != .none else { return }

        engine.beginDrag(at: screenPt, in: screenBounds)
        updateCursor(atScreenPoint: screenPt)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isRecording,
              engine.isInteracting,
              let screenBounds = screenBoundsProvider?()
        else { return }

        let screenPt = NSEvent.mouseLocation
        let constrainSquare = event.modifierFlags.contains(.shift)
        engine.updateDrag(to: screenPt, in: screenBounds, constrainSquare: constrainSquare)
        onApplyRegion?(engine.selectionRect)
        updateCursor(atScreenPoint: screenPt)
    }

    override func mouseUp(with event: NSEvent) {
        guard !isRecording else { return }
        engine.endDrag()
        updateCursor(atScreenPoint: NSEvent.mouseLocation)
    }

    private func applyBorderAppearance() {
        if !isRecording {
            borderLayer.lineDashPattern = [6, 4]
            borderLayer.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
            borderLayer.shadowColor = NSColor(srgbRed: 1.0, green: 0.28, blue: 0.24, alpha: 0.85).cgColor
            borderLayer.shadowOpacity = 0.55
        } else if isPaused {
            let amber = NSColor(srgbRed: 1.0, green: 0.65, blue: 0.12, alpha: 0.96).cgColor
            borderLayer.lineDashPattern = [8, 5]
            borderLayer.strokeColor = amber
            borderLayer.shadowColor = amber
            borderLayer.shadowOpacity = 0.65
        } else {
            let coral = NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 0.96).cgColor
            borderLayer.lineDashPattern = nil
            borderLayer.strokeColor = coral
            borderLayer.shadowColor = coral
            borderLayer.shadowOpacity = 0.72
        }
    }

    private func layoutSizeBadge(inside innerRect: CGRect) {
        guard !sizeBadge.isHidden, innerRect.width >= 96, innerRect.height >= 40 else {
            sizeBadge.isHidden = isRecording || innerRect.width < 96 || innerRect.height < 40
            return
        }
        sizeBadge.sizeToFit()
        let w = ceil(sizeBadge.frame.width) + 8
        let h: CGFloat = 20
        sizeBadge.frame = CGRect(
            x: round(innerRect.minX + 8),
            y: round(innerRect.maxY - h - 8),
            width: w,
            height: h
        )
    }

    private func makeCornerBracketsPath(in rect: CGRect) -> CGPath {
        let arm = min(13.0, min(rect.width, rect.height) * 0.22)
        let path = CGMutablePath()
        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        // Top-right
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        // Bottom-left
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        return path
    }

    private func updateCursor(atScreenPoint screenPt: CGPoint) {
        let resolved: NSCursor
        switch engine.dragMode {
        case .moving:
            resolved = .closedHand
        case .resizing(let handle, _, _):
            resolved = cursor(for: handle)
        case .creating:
            resolved = .crosshair
        case .idle:
            guard let region = regionInScreenProvider?() else {
                NSCursor.arrow.set()
                return
            }
            let probe = SelectionInteractionEngine(initialRect: region)
            resolved = cursor(for: probe.hitTest(point: screenPt))
        }
        if NSCursor.current != resolved {
            resolved.set()
        }
    }

    private func cursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch handle {
            case .none:        return .arrow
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
        case .none: return .arrow
        case .inside: return .openHand
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default: return .crosshair
        }
    }
}
