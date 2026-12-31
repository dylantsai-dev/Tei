import AppKit
import QuartzCore

/// 120Hz 选区拖拽平移弹性运动控制器：
/// 拖拽时以轻欠阻尼物理弹簧跟手牵引（顺滑不拖泥带水，急停有细腻 Q 弹微回弹），
/// 撞屏幕边缘时提供轻柔橡皮筋缓冲并在松手时精准弹回边界，静止后自动停表零 CPU 占用。
@MainActor
public final class SelectionDragMotionController: NSObject {
    public struct RenderFrame: Sendable, Equatable {
        public let rect: CGRect
        public let liftGlow: CGFloat
        public let isSettled: Bool
    }

    private weak var hostView: NSView?
    private let onFrame: (RenderFrame) -> Void

    private var spring: SpringRectState?
    private var isDragging = false
    private var liftGlow: CGFloat = 0
    private var lastEmittedRect: CGRect?
    private var lastEmittedGlow: CGFloat?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    public var isActive: Bool {
        displayLink != nil
    }

    public init(hostView: NSView, onFrame: @escaping (RenderFrame) -> Void) {
        self.hostView = hostView
        self.onFrame = onFrame
        super.init()
    }

    public func beginMove(from rect: CGRect) {
        isDragging = true
        spring = SpringRectState(initial: rect, target: rect)
        liftGlow = 0.72
        lastEmittedRect = nil
        lastEmittedGlow = nil
        startLinkIfNeeded()
        emit(isSettled: false)
    }

    /// 拖动过程中持续更新目标框（支持越界时的柔和橡皮筋阻尼位移）
    public func updateMoveTarget(
        rawRect: CGRect,
        clampedRect: CGRect
    ) {
        let overshotX = rawRect.origin.x - clampedRect.origin.x
        let overshotY = rawRect.origin.y - clampedRect.origin.y
        let rubberX = rubberBand(overshotX, limit: 16)
        let rubberY = rubberBand(overshotY, limit: 16)

        let cushionedTarget = CGRect(
            x: clampedRect.origin.x + rubberX,
            y: clampedRect.origin.y + rubberY,
            width: clampedRect.width,
            height: clampedRect.height
        )

        if var existing = spring {
            let targetUnchanged = abs(existing.target.origin.x - cushionedTarget.origin.x) < 0.01
                && abs(existing.target.origin.y - cushionedTarget.origin.y) < 0.01
                && abs(existing.target.width - cushionedTarget.width) < 0.01
                && abs(existing.target.height - cushionedTarget.height) < 0.01
            let alreadySettled = targetUnchanged
                && existing.current == existing.target
                && existing.vx == 0 && existing.vy == 0
                && existing.vw == 0 && existing.vh == 0
                && abs(liftGlow - 0.75) < 0.001
            if alreadySettled {
                return
            }
            existing.target = cushionedTarget
            spring = existing
        } else {
            spring = SpringRectState(initial: clampedRect, target: cushionedTarget)
        }
        startLinkIfNeeded()
    }

    /// 松手后目标锁定回严格边界内的 clampedRect，完成 Q 弹微回弹并淡出抬起微光
    public func endMove(finalClampedRect: CGRect) {
        isDragging = false
        if var existing = spring {
            existing.target = finalClampedRect
            spring = existing
        } else {
            spring = SpringRectState(initial: finalClampedRect, target: finalClampedRect)
        }
        startLinkIfNeeded()
    }

    @discardableResult
    public func stopAndCaptureCurrentRect() -> CGRect? {
        let current = spring?.current
        isDragging = false
        stopLink()
        spring = nil
        liftGlow = 0
        lastEmittedRect = nil
        lastEmittedGlow = nil
        return current
    }

    /// 非线性橡皮筋阻尼函数：小幅越界时轻微回弹，绝不超出 limit
    public nonisolated static func rubberBandOffset(_ offset: CGFloat, limit: CGFloat = 16) -> CGFloat {
        guard offset != 0, limit > 0 else { return 0 }
        let absVal = abs(offset)
        let damped = (absVal * limit) / (absVal + limit * 2.2)
        return offset >= 0 ? damped : -damped
    }

    private func rubberBand(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        Self.rubberBandOffset(offset, limit: limit)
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

        // 拖拽中跟手敏捷略带柔韧；松手后稍微降低阻尼呈现细腻 Q 弹收尾
        let stiffness: CGFloat = isDragging ? 640 : 480
        let damping: CGFloat = isDragging ? 38 : 26
        let settled = currentSpring.step(dt: dt, stiffness: stiffness, damping: damping)
        spring = currentSpring

        let targetGlow: CGFloat = isDragging ? 0.75 : 0
        if isDragging {
            liftGlow = min(targetGlow, liftGlow + dt * 5.0)
        } else {
            liftGlow = max(targetGlow, liftGlow - dt * 4.2)
        }

        let glowSettled = abs(liftGlow - targetGlow) < 0.001
        if glowSettled {
            liftGlow = targetGlow
        }

        if !isDragging && settled && glowSettled {
            liftGlow = 0
            emit(isSettled: true)
            stopLink()
            spring = nil
            lastEmittedRect = nil
            lastEmittedGlow = nil
            return
        }

        if settled && glowSettled {
            if hasVisualChange(rect: currentSpring.current, glow: liftGlow) {
                emit(isSettled: false)
            }
            // 按住静止时暂停 DisplayLink，直到下次移动或松手再唤醒，零空转绘制
            stopLink()
            return
        }

        if hasVisualChange(rect: currentSpring.current, glow: liftGlow) {
            emit(isSettled: false)
        }
    }

    private func hasVisualChange(rect: CGRect, glow: CGFloat) -> Bool {
        guard let lastEmittedRect, let lastEmittedGlow else { return true }
        return abs(rect.origin.x - lastEmittedRect.origin.x) >= 0.05
            || abs(rect.origin.y - lastEmittedRect.origin.y) >= 0.05
            || abs(rect.width - lastEmittedRect.width) >= 0.05
            || abs(rect.height - lastEmittedRect.height) >= 0.05
            || abs(glow - lastEmittedGlow) >= 0.001
    }

    private func emit(isSettled: Bool) {
        guard let rect = spring?.current else { return }
        lastEmittedRect = rect
        lastEmittedGlow = liftGlow
        onFrame(RenderFrame(rect: rect, liftGlow: liftGlow, isSettled: isSettled))
    }
}
