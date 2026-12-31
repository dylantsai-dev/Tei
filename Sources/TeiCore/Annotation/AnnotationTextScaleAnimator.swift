import AppKit
import QuartzCore

/// 选中文字缩放时的 120Hz 阻尼弹簧视觉字号驱动器：
/// - 在滚轮/触控板调字号期间以 120Hz 丝滑插值字号，直接驱动纯 GPU `CATransform3DScale`，消除逐格跳变与主线程位图重建卡顿；
/// - 弹簧收敛后自动停表（零常驻 CPU）并回调一次高分 Retina 清晰重绘。
@MainActor
public final class AnnotationTextScaleAnimator: NSObject {
    public struct RenderFrame {
        public let itemID: UUID
        public let visualFontSize: CGFloat
        public let isSettled: Bool
    }

    private weak var hostView: NSView?
    private let onFrame: (RenderFrame) -> Void

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    private var activeItemID: UUID?
    private var currentFontSize: CGFloat = 0
    private var targetFontSize: CGFloat = 0
    private var velocity: CGFloat = 0

    private let stiffness: CGFloat = 420
    private let damping: CGFloat = 31

    public var isAnimating: Bool { displayLink != nil }
    public var currentItemID: UUID? { activeItemID }
    public var currentVisualFontSize: CGFloat { currentFontSize }

    public init(hostView: NSView, onFrame: @escaping (RenderFrame) -> Void) {
        self.hostView = hostView
        self.onFrame = onFrame
        super.init()
    }

    public func animate(itemID: UUID, from startFontSize: CGFloat, to target: CGFloat) {
        if activeItemID != itemID {
            activeItemID = itemID
            currentFontSize = startFontSize
            velocity = 0
        }
        targetFontSize = target

        if abs(targetFontSize - currentFontSize) < 0.05 && abs(velocity) < 0.2 {
            currentFontSize = targetFontSize
            velocity = 0
            stopDisplayLink()
            let finishedID = itemID
            activeItemID = nil
            onFrame(RenderFrame(itemID: finishedID, visualFontSize: target, isSettled: true))
            return
        }

        startLinkIfNeeded()
        onFrame(RenderFrame(itemID: itemID, visualFontSize: currentFontSize, isSettled: false))
    }

    public func stop() {
        stopDisplayLink()
        activeItemID = nil
        velocity = 0
    }

    private func startLinkIfNeeded() {
        guard displayLink == nil, let hostView else { return }
        let link = hostView.displayLink(target: self, selector: #selector(handleTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = nil
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        guard let itemID = activeItemID else {
            stop()
            return
        }

        let now = link.timestamp
        let rawDt = lastTimestamp.map { CGFloat(now - $0) } ?? (1.0 / 120.0)
        lastTimestamp = now
        let dt = min(max(rawDt, 1.0 / 240.0), 1.0 / 30.0)

        let force = (targetFontSize - currentFontSize) * stiffness
        velocity = (velocity + force * dt) * max(0, 1.0 - damping * dt)
        currentFontSize = max(6.0, currentFontSize + velocity * dt)

        let error = abs(targetFontSize - currentFontSize)
        if error < 0.06 && abs(velocity) < 0.35 {
            currentFontSize = targetFontSize
            velocity = 0
            stopDisplayLink()
            activeItemID = nil
            onFrame(RenderFrame(itemID: itemID, visualFontSize: targetFontSize, isSettled: true))
            return
        }

        onFrame(RenderFrame(itemID: itemID, visualFontSize: currentFontSize, isSettled: false))
    }
}
