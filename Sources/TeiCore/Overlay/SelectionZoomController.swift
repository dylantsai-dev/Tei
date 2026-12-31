import AppKit
import QuartzCore

/// 120Hz 选区滚轮缩放动画控制器：将离散滚轮输入平滑为阻尼弹簧过渡，
/// 同步输出液态光晕强度与相对缩放百分比，静止后自动停表零 CPU 消耗。
@MainActor
public final class SelectionZoomController: NSObject {
    public struct RenderFrame: Sendable, Equatable {
        public let rect: CGRect
        public let glowIntensity: CGFloat
        public let scalePercent: Int?
    }

    private weak var hostView: NSView?
    private let onFrame: (RenderFrame) -> Void

    private var spring: SpringRectState?
    private var baselineWidth: CGFloat?
    private var glowIntensity: CGFloat = 0
    private var showScaleBadge = false
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var hideBadgeTask: Task<Void, Never>?

    public var isAnimating: Bool {
        displayLink != nil
    }

    public var currentDisplayRect: CGRect? {
        spring?.current
    }

    public init(hostView: NSView, onFrame: @escaping (RenderFrame) -> Void) {
        self.hostView = hostView
        self.onFrame = onFrame
        super.init()
    }

    /// 收到滚轮新目标框后，从当前视觉框平滑弹簧过渡到目标框，并点亮液态边缘微光
    public func animate(from currentVisualRect: CGRect, to targetRect: CGRect) {
        if baselineWidth == nil {
            baselineWidth = max(1, currentVisualRect.width)
        }

        if var existing = spring {
            existing.target = targetRect
            spring = existing
        } else {
            spring = SpringRectState(initial: currentVisualRect, target: targetRect)
        }

        glowIntensity = 1.0
        showScaleBadge = true
        scheduleBadgeHide()
        startLinkIfNeeded()
        emitCurrentFrame()
    }

    /// 拖动、微调或确认截图时立即停止动画，返回当前所见即所得的视觉矩形
    @discardableResult
    public func stopAndCaptureCurrentRect() -> CGRect? {
        let captured = spring?.current
        hideBadgeTask?.cancel()
        hideBadgeTask = nil
        stopLink()
        spring = nil
        baselineWidth = nil
        glowIntensity = 0
        showScaleBadge = false
        return captured
    }

    private func scheduleBadgeHide() {
        hideBadgeTask?.cancel()
        hideBadgeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self else { return }
            self.showScaleBadge = false
            self.baselineWidth = nil
            self.emitCurrentFrame()
        }
    }

    private func startLinkIfNeeded() {
        guard displayLink == nil, let hostView else { return }
        let link = hostView.displayLink(target: self, selector: #selector(handleTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = nil
    }

    private func stopLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = min(max(lastTimestamp.map { CGFloat(now - $0) } ?? (1.0 / 120.0), 1.0 / 240.0), 1.0 / 30.0)
        lastTimestamp = now

        guard var currentSpring = spring else {
            stopLink()
            return
        }

        // 略偏敏捷的液态阻尼（顺滑跟手、无多余回弹晃动）
        let settled = currentSpring.step(dt: dt, stiffness: 390, damping: 32)
        spring = currentSpring

        // 液态边缘微光随停稳柔和消散
        if settled {
            glowIntensity = max(0, glowIntensity - dt * 3.8)
        } else {
            glowIntensity = min(1.0, max(0.35, glowIntensity - dt * 1.2))
        }

        if settled && glowIntensity <= 0.005 {
            glowIntensity = 0
            emitCurrentFrame()
            stopLink()
        } else {
            emitCurrentFrame()
        }
    }

    private func emitCurrentFrame() {
        guard let currentRect = spring?.current else { return }
        let percent: Int?
        if showScaleBadge, let base = baselineWidth, base > 0 {
            percent = max(1, Int((currentRect.width / base * 100.0).rounded()))
        } else {
            percent = nil
        }
        onFrame(RenderFrame(rect: currentRect, glowIntensity: glowIntensity, scalePercent: percent))
    }
}
