import AppKit
import QuartzCore

/// 120Hz 窗口/元素自动吸附预览的阻尼弹簧动画器：
/// - 首次悬停直接就位（不从屏幕原点飞入），后续在按钮/面板/窗口之间切换时以轻快阻尼丝滑变形过渡；
/// - 停稳后自动停止 `CADisplayLink`，零常驻 CPU 消耗。
@MainActor
public final class SnapPreviewAnimator: NSObject {
    public struct RenderFrame: Sendable, Equatable {
        public let rect: CGRect
        public let glowIntensity: CGFloat
    }

    private weak var hostView: NSView?
    private let onFrame: (RenderFrame) -> Void

    private var spring: SpringRectState?
    private var glowIntensity: CGFloat = 0
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    public var currentRect: CGRect? {
        spring?.current
    }

    public init(hostView: NSView, onFrame: @escaping (RenderFrame) -> Void) {
        self.hostView = hostView
        self.onFrame = onFrame
        super.init()
    }

    /// 过渡至新的吸附目标框；若此前无预览框则直接贴合就位，已有预览框则 120Hz 弹簧形变。
    public func transition(to targetRect: CGRect) {
        guard !targetRect.isEmpty else {
            stop()
            return
        }

        if var existing = spring {
            if SnapCandidateResolver.isApproximatelySameRect(existing.target, targetRect) {
                return
            }
            existing.target = targetRect
            spring = existing
            glowIntensity = 0.65
            startLinkIfNeeded()
        } else {
            spring = SpringRectState(initial: targetRect, target: targetRect)
            glowIntensity = 0.25
            emitFrame()
            startLinkIfNeeded()
        }
    }

    public func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
        spring = nil
        glowIntensity = 0
    }

    private func startLinkIfNeeded() {
        guard displayLink == nil, let hostView else { return }
        let link = hostView.displayLink(target: self, selector: #selector(handleTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = nil
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = min(max(lastTimestamp.map { CGFloat(now - $0) } ?? (1.0 / 120.0), 1.0 / 240.0), 1.0 / 30.0)
        lastTimestamp = now

        guard var currentSpring = spring else {
            stop()
            return
        }

        let settled = currentSpring.step(dt: dt, stiffness: 460, damping: 34)
        spring = currentSpring

        if settled {
            glowIntensity = max(0, glowIntensity - dt * 4.5)
        } else {
            glowIntensity = min(0.75, max(0.28, glowIntensity - dt * 1.4))
        }

        emitFrame()
        if settled && glowIntensity <= 0.005 {
            glowIntensity = 0
            emitFrame()
            displayLink?.invalidate()
            displayLink = nil
            lastTimestamp = nil
        }
    }

    private func emitFrame() {
        guard let rect = spring?.current else { return }
        onFrame(RenderFrame(rect: rect, glowIntensity: glowIntensity))
    }
}
