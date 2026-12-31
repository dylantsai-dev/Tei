import AppKit
import QuartzCore

/// 纯数学阻尼弹簧矩形状态：供 120Hz 驱动真实 NSView.frame 触发系统液态融合着色器，可单测。
public struct SpringRectState: Sendable, Equatable {
    public var current: CGRect
    public var target: CGRect
    public var vx: CGFloat = 0
    public var vy: CGFloat = 0
    public var vw: CGFloat = 0
    public var vh: CGFloat = 0

    public init(initial: CGRect, target: CGRect? = nil) {
        self.current = initial
        self.target = target ?? initial
    }

    public mutating func step(dt: CGFloat, stiffness: CGFloat = 310, damping: CGFloat = 24) -> Bool {
        let clampedDt = min(max(dt, 1.0 / 240.0), 1.0 / 30.0)

        let (nx, nvx) = advance(current.origin.x, target.origin.x, vx, clampedDt, stiffness, damping)
        let (ny, nvy) = advance(current.origin.y, target.origin.y, vy, clampedDt, stiffness, damping)
        let (nw, nvw) = advance(current.size.width, target.size.width, vw, clampedDt, stiffness, damping)
        let (nh, nvh) = advance(current.size.height, target.size.height, vh, clampedDt, stiffness, damping)

        current = CGRect(x: nx, y: ny, width: max(1, nw), height: max(1, nh))
        vx = nvx
        vy = nvy
        vw = nvw
        vh = nvh

        let posError = abs(nx - target.origin.x) + abs(ny - target.origin.y)
            + abs(nw - target.size.width) + abs(nh - target.size.height)
        let speed = abs(vx) + abs(vy) + abs(vw) + abs(vh)

        if posError < 0.08 && speed < 0.4 {
            current = target
            vx = 0
            vy = 0
            vw = 0
            vh = 0
            return true
        }
        return false
    }

    private func advance(
        _ value: CGFloat,
        _ target: CGFloat,
        _ velocity: CGFloat,
        _ dt: CGFloat,
        _ stiffness: CGFloat,
        _ damping: CGFloat
    ) -> (CGFloat, CGFloat) {
        let force = (target - value) * stiffness
        let nextVelocity = (velocity + force * dt) * max(0, 1.0 - damping * dt)
        let nextValue = value + nextVelocity * dt
        return (nextValue, nextVelocity)
    }
}

/// 基于 CADisplayLink 的 120Hz 视图 frame 弹簧驱动器；静止时自动停止，零常驻 CPU 消耗。
@MainActor
public final class SpringFrameDriver: NSObject {
    private final class TrackedItem {
        weak var view: NSView?
        var state: SpringRectState
        let onFrameApplied: ((CGRect) -> Void)?

        init(view: NSView, state: SpringRectState, onFrameApplied: ((CGRect) -> Void)?) {
            self.view = view
            self.state = state
            self.onFrameApplied = onFrameApplied
        }
    }

    private weak var hostView: NSView?
    private var items: [ObjectIdentifier: TrackedItem] = [:]
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    public var stiffness: CGFloat = 310
    public var damping: CGFloat = 24
    public var isAnimating: Bool { displayLink != nil }

    public init(hostView: NSView) {
        self.hostView = hostView
        super.init()
    }

    public func snap(
        _ view: NSView,
        to frame: CGRect,
        onFrameApplied: ((CGRect) -> Void)? = nil
    ) {
        let key = ObjectIdentifier(view)
        items.removeValue(forKey: key)
        view.frame = frame
        onFrameApplied?(frame)
        if items.isEmpty {
            stop()
        }
    }

    public func animate(
        _ view: NSView,
        to targetFrame: CGRect,
        onFrameApplied: ((CGRect) -> Void)? = nil
    ) {
        let key = ObjectIdentifier(view)
        if let existing = items[key] {
            existing.state.target = targetFrame
        } else {
            items[key] = TrackedItem(
                view: view,
                state: SpringRectState(initial: view.frame, target: targetFrame),
                onFrameApplied: onFrameApplied
            )
        }
        startLinkIfNeeded()
    }

    public func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
        items.removeAll()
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
        let dt: CGFloat
        if let lastTimestamp {
            dt = CGFloat(now - lastTimestamp)
        } else {
            dt = 1.0 / 120.0
        }
        lastTimestamp = now

        var keysToRemove: [ObjectIdentifier] = []
        for (key, item) in items {
            guard let view = item.view else {
                keysToRemove.append(key)
                continue
            }
            let settled = item.state.step(dt: dt, stiffness: stiffness, damping: damping)
            view.frame = item.state.current
            item.onFrameApplied?(item.state.current)
            if settled {
                keysToRemove.append(key)
            }
        }

        for key in keysToRemove {
            items.removeValue(forKey: key)
        }

        if items.isEmpty {
            stop()
        }
    }
}
