import AppKit
import QuartzCore

/// 120Hz 贴图窗口弹性运动控制器：
/// 驱动无边框 PinPanel 的按住拖动平移与滚轮缩放，保持与选区一致的 Q 弹优雅手感；
/// 收敛后自动停表，关闭贴图时立即失效，零后台 CPU 消耗。
@MainActor
public final class PinDragMotionController: NSObject {
    private weak var panel: NSPanel?
    private let onFrameApplied: (CGRect) -> Void

    private var spring: SpringRectState?
    private var isDragging = false
    private var lastAppliedFrame: CGRect?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    public init(panel: NSPanel, onFrameApplied: @escaping (CGRect) -> Void) {
        self.panel = panel
        self.onFrameApplied = onFrameApplied
        super.init()
    }

    public func beginDrag() {
        guard let panel else { return }
        isDragging = true
        lastAppliedFrame = panel.frame
        if spring == nil {
            spring = SpringRectState(initial: panel.frame, target: panel.frame)
        }
    }

    public func updateDragOrigin(_ targetOrigin: CGPoint) {
        guard let panel else { return }
        let current = spring?.current ?? panel.frame
        let size = spring?.target.size ?? panel.frame.size
        let targetRect = CGRect(origin: targetOrigin, size: size)

        if var existing = spring {
            let originUnchanged = abs(existing.target.origin.x - targetOrigin.x) < 0.05
                && abs(existing.target.origin.y - targetOrigin.y) < 0.05
            let alreadySettled = originUnchanged
                && existing.current == existing.target
                && existing.vx == 0 && existing.vy == 0
                && existing.vw == 0 && existing.vh == 0
            if alreadySettled {
                return
            }
            existing.target = targetRect
            spring = existing
        } else {
            spring = SpringRectState(initial: current, target: targetRect)
        }
        startLinkIfNeeded()
    }

    public func endDrag() {
        isDragging = false
        guard let existing = spring else { return }
        let alreadySettled = existing.current == existing.target
            && existing.vx == 0 && existing.vy == 0
            && existing.vw == 0 && existing.vh == 0
        if alreadySettled {
            stopLink()
            spring = nil
            lastAppliedFrame = nil
        } else {
            startLinkIfNeeded()
        }
    }

    public func animateFrame(to targetFrame: CGRect) {
        guard let panel else { return }
        if lastAppliedFrame == nil {
            lastAppliedFrame = panel.frame
        }
        if var existing = spring {
            existing.target = targetFrame
            spring = existing
        } else {
            spring = SpringRectState(initial: panel.frame, target: targetFrame)
        }
        startLinkIfNeeded()
    }

    public func stop() {
        isDragging = false
        stopLink()
        spring = nil
        lastAppliedFrame = nil
    }

    private func startLinkIfNeeded() {
        guard displayLink == nil, let panel else { return }
        let link = panel.displayLink(target: self, selector: #selector(handleTick(_:)))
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

        guard let panel, var currentSpring = spring else {
            stopLink()
            return
        }

        let stiffness: CGFloat = isDragging ? 640 : 480
        let damping: CGFloat = isDragging ? 38 : 27
        let settled = currentSpring.step(dt: dt, stiffness: stiffness, damping: damping)
        spring = currentSpring

        let nextFrame = currentSpring.current
        let prevFrame = lastAppliedFrame ?? panel.frame
        let dx = abs(nextFrame.origin.x - prevFrame.origin.x)
        let dy = abs(nextFrame.origin.y - prevFrame.origin.y)
        let dw = abs(nextFrame.size.width - prevFrame.size.width)
        let dh = abs(nextFrame.size.height - prevFrame.size.height)

        let sizeChanged = dw >= 0.05 || dh >= 0.05
        let originMoved = dx >= 0.1 || dy >= 0.1
        let needsFinalSnap = settled && (dx > 0.001 || dy > 0.001 || dw > 0.001 || dh > 0.001)

        if sizeChanged || originMoved || needsFinalSnap {
            if sizeChanged || (settled && (dw > 0.001 || dh > 0.001)) {
                panel.setFrame(nextFrame, display: false)
            } else {
                panel.setFrameOrigin(nextFrame.origin)
            }
            lastAppliedFrame = nextFrame
            onFrameApplied(nextFrame)
        }

        if settled {
            if !isDragging {
                stopLink()
                spring = nil
                lastAppliedFrame = nil
            } else {
                // 按住不动时暂停 DisplayLink，下次鼠标移动或松手再唤醒，零空转
                stopLink()
            }
        }
    }
}
