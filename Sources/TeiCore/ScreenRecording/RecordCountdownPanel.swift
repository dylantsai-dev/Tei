import AppKit
import QuartzCore

/// Cap 风格开录前 3-2-1 液态玻璃圆形倒计时悬浮窗：
/// - 居中浮在录制目标正中，清晰展示倒计时数字与环形进度衰减，随时按 `Esc` 秒取消；
/// - 严格遵循 `hasShadow = false` + `GlassPanelContainerView(shadowPadding: 14)` 防黑边规范；
/// - 倒计时归零瞬间立刻退场再启动 `SCStream`，且因 Tei PID 排除绝不入镜。
@MainActor
public final class RecordCountdownPanel: NSPanel {
    private static let badgeSize: CGFloat = 116
    private static let shadowPadding: CGFloat = 14

    private let countdownView: RecordCountdownView
    private var tickTimer: Timer?
    private var globalKeyMonitor: Any?
    private var remainingSeconds: Int = 3
    private var onCompleted: (() -> Void)?
    private var onCancelled: (() -> Void)?
    private var isFinished = false

    public init(centerInScreen: CGPoint) {
        self.countdownView = RecordCountdownView(diameter: Self.badgeSize)

        let visibleFrame = CGRect(
            x: round(centerInScreen.x - Self.badgeSize / 2),
            y: round(centerInScreen.y - Self.badgeSize / 2),
            width: Self.badgeSize,
            height: Self.badgeSize
        )
        let panelFrame = GlassPanelContainerView.expandedFrame(
            for: visibleFrame,
            shadowPadding: Self.shadowPadding
        )
        super.init(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)

        let container = GlassPanelContainerView(
            surfaceView: countdownView,
            shadowPadding: Self.shadowPadding
        )
        container.frame = CGRect(origin: .zero, size: panelFrame.size)
        container.autoresizingMask = [.width, .height]
        contentView = container
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    public func start(
        seconds: Int,
        onCompleted: @escaping () -> Void,
        onCancelled: @escaping () -> Void
    ) {
        let clamped = max(1, min(seconds, 10))
        self.remainingSeconds = clamped
        self.onCompleted = onCompleted
        self.onCancelled = onCancelled
        self.isFinished = false

        orderFrontRegardless()
        makeKey()
        countdownView.showDigit(clamped)
        installEscapeMonitor()

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    public func cancel() {
        guard !isFinished else { return }
        isFinished = true
        teardown()
        let cb = onCancelled
        onCompleted = nil
        onCancelled = nil
        cb?()
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancel()
            return
        }
        super.keyDown(with: event)
    }

    private func handleTick() {
        guard !isFinished else { return }
        remainingSeconds -= 1
        if remainingSeconds <= 0 {
            isFinished = true
            teardown()
            let cb = onCompleted
            onCompleted = nil
            onCancelled = nil
            cb?()
        } else {
            countdownView.showDigit(remainingSeconds)
        }
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        globalKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.cancel()
                return nil
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
    }

    private func teardown() {
        tickTimer?.invalidate()
        tickTimer = nil
        removeEscapeMonitor()
        orderOut(nil)
        close()
    }
}

@MainActor
private final class RecordCountdownView: NSView {
    private let glass = LiquidGlassSurfaceView(cornerRadius: 58, style: .regular, isInteractive: false)
    private let trackLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let digitLabel = NSTextField(labelWithString: "3")
    private let escHintLabel = NSTextField(labelWithString: "Esc")

    init(diameter: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)

        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        let host = NSView(frame: bounds)
        host.wantsLayer = true
        host.autoresizingMask = [.width, .height]
        glass.contentView = host

        let ringRect = bounds.insetBy(dx: 7, dy: 7)
        let center = CGPoint(x: ringRect.midX, y: ringRect.midY)
        let radius = ringRect.width / 2
        let path = CGMutablePath()
        // 从正上方 12 点顺时针绘制完整进度环
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - .pi * 2, clockwise: true)

        trackLayer.frame = bounds
        trackLayer.path = path
        trackLayer.fillColor = nil
        trackLayer.strokeColor = NSColor.white.withAlphaComponent(0.14).cgColor
        trackLayer.lineWidth = 3.5
        host.layer?.addSublayer(trackLayer)

        ringLayer.frame = bounds
        ringLayer.path = path
        ringLayer.fillColor = nil
        ringLayer.strokeColor = NSColor(srgbRed: 0.24, green: 0.74, blue: 1.0, alpha: 0.98).cgColor
        ringLayer.lineWidth = 3.5
        ringLayer.lineCap = .round
        ringLayer.strokeStart = 0
        ringLayer.strokeEnd = 1
        host.layer?.addSublayer(ringLayer)

        digitLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 46, weight: .bold)
        digitLabel.textColor = NSColor.white.withAlphaComponent(0.98)
        digitLabel.alignment = .center
        digitLabel.wantsLayer = true
        digitLabel.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(digitLabel)

        escHintLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        escHintLabel.textColor = NSColor.white.withAlphaComponent(0.55)
        escHintLabel.alignment = .center
        escHintLabel.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(escHintLabel)

        NSLayoutConstraint.activate([
            digitLabel.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            digitLabel.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -4),
            escHintLabel.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            escHintLabel.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showDigit(_ value: Int) {
        digitLabel.stringValue = "\(value)"

        // 环形 1 秒平滑递减动画
        ringLayer.removeAllAnimations()
        let ringAnim = CABasicAnimation(keyPath: "strokeEnd")
        ringAnim.fromValue = 1.0
        ringAnim.toValue = 0.0
        ringAnim.duration = 0.96
        ringAnim.timingFunction = CAMediaTimingFunction(name: .linear)
        ringAnim.fillMode = .forwards
        ringAnim.isRemovedOnCompletion = false
        ringLayer.add(ringAnim, forKey: "countdownRing")

        // 数字淡入 + 轻盈弹性上浮（避免 NSView 默认左下角 anchorPoint 导致缩放偏心）
        if let dLayer = digitLabel.layer {
            dLayer.removeAllAnimations()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.2
            fade.toValue = 1.0
            fade.duration = 0.22
            dLayer.add(fade, forKey: "digitFade")

            let lift = CASpringAnimation(keyPath: "transform.translation.y")
            lift.fromValue = -8.0
            lift.toValue = 0.0
            lift.stiffness = 340
            lift.damping = 22
            lift.duration = 0.36
            dLayer.add(lift, forKey: "digitLift")
        }
    }
}
