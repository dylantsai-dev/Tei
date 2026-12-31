import CoreGraphics
import Foundation
import os

/// 录屏点击波纹类型（左键冷蓝白光环、右键暖琥珀光环，方便教程观众一眼区分左右键）。
public enum RecordingClickKind: Sendable, Equatable {
    case left
    case right
}

/// 活跃中的单枚点击波纹渲染快照（归一化底图坐标，左下原点，与 `CIImage` 及 AppKit 坐标系完全一致）。
public struct RecordingRippleSnapshot: Sendable, Equatable {
    public let originNormalized: CGPoint
    /// 归一化动画进度 `0.0...1.0`
    public let progress: CGFloat
    public let kind: RecordingClickKind

    public init(originNormalized: CGPoint, progress: CGFloat, kind: RecordingClickKind) {
        self.originNormalized = originNormalized
        self.progress = progress
        self.kind = kind
    }
}

/// 录屏虚拟摄像机与点击波纹纯物理引擎（线程安全、零 AppKit 依赖、100% 可确定性单测）：
/// - 采用临界阻尼弹簧驱动缩放倍率（`1.0× ↔ 1.4×–3.0×`）与焦心平移，丝滑无回弹过冲；
/// - 放大状态下内置 48% 居中「防晕死区」：鼠标在安全区内移动或点按按钮时镜头纹丝不动，只有逼近视口边缘才柔和跟镜；
/// - 数学上严格钳制每帧视口落在 `[0, 1] × [0, 1]`，推拉与边缘追焦绝不出现任何黑边。
public final class RecordingCameraEngine: @unchecked Sendable {
    public static let minZoomPreset: CGFloat = 1.4
    public static let maxZoomPreset: CGFloat = 3.0
    public static let defaultZoomPreset: CGFloat = 2.0
    public static let rippleDuration: TimeInterval = 0.48

    public struct FrameState: Sendable, Equatable {
        /// 当前帧需要从源画面裁剪的归一化视口（左下原点，`[0, 1] × [0, 1]` 内严格防黑边）
        public let viewportNormalized: CGRect
        /// 当前实时平滑倍率（`>= 1.0`）
        public let currentZoom: CGFloat
        /// 当前目标是否处于聚焦放大态
        public let isZoomedIn: Bool
        /// 当前目标预设倍率（如 `2.0`）
        public let targetZoomPreset: CGFloat
        /// 所有活跃中的点击波纹（源画面归一化坐标，渲染器会按当前视口精确投影，缩放中亦锁死按钮位置）
        public let ripples: [RecordingRippleSnapshot]
        /// 是否仍有动画在进行（缩放/平移弹簧未收敛或有活跃波纹），供静态画面帧补偿定时器按需驱动
        public let isAnimating: Bool

        public init(
            viewportNormalized: CGRect,
            currentZoom: CGFloat,
            isZoomedIn: Bool,
            targetZoomPreset: CGFloat,
            ripples: [RecordingRippleSnapshot],
            isAnimating: Bool
        ) {
            self.viewportNormalized = viewportNormalized
            self.currentZoom = currentZoom
            self.isZoomedIn = isZoomedIn
            self.targetZoomPreset = targetZoomPreset
            self.ripples = ripples
            self.isAnimating = isAnimating
        }
    }

    private struct StoredRipple {
        let origin: CGPoint
        let startTime: TimeInterval
        let kind: RecordingClickKind
    }

    private struct State {
        var preferredZoomPreset: CGFloat
        var clickRipplesEnabled: Bool

        var isZoomedIn: Bool = false
        var targetZoom: CGFloat = 1.0
        var currentZoom: CGFloat = 1.0
        var zoomVelocity: CGFloat = 0.0

        var targetCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)
        var currentCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)
        var centerVelocity: CGPoint = .zero

        var lastStepTime: TimeInterval?
        var ripples: [StoredRipple] = []
    }

    private let lock: OSAllocatedUnfairLock<State>

    // 临界阻尼弹簧参数：约 0.32s 到达 90%，~0.55s 无过冲优雅定焦
    private static let zoomStiffness: CGFloat = 145.0
    private static let zoomDamping: CGFloat = 24.0
    private static let panStiffness: CGFloat = 110.0
    private static let panDamping: CGFloat = 21.0
    // 放大态居中安全死区占比（占当前可见视口宽高的 48%，单侧 24%）
    private static let deadzoneHalfRatio: CGFloat = 0.24

    public init(
        preferredZoomPreset: CGFloat = RecordingCameraEngine.defaultZoomPreset,
        clickRipplesEnabled: Bool = true
    ) {
        let clampedPreset = Self.clampPreset(preferredZoomPreset)
        self.lock = OSAllocatedUnfairLock(
            initialState: State(
                preferredZoomPreset: clampedPreset,
                clickRipplesEnabled: clickRipplesEnabled
            )
        )
    }

    public var isZoomedIn: Bool {
        lock.withLock { $0.isZoomedIn }
    }

    public var activeZoomPreset: CGFloat {
        lock.withLock { $0.preferredZoomPreset }
    }

    public var displayedZoomFactor: CGFloat {
        lock.withLock { $0.isZoomedIn ? $0.preferredZoomPreset : 1.0 }
    }

    /// 一键切换「全景 `1.0×` ↔ 局部聚焦 `preferredZoomPreset`」（供快捷键 `⌥Z` 或控制条按钮调用）。
    /// 返回切换后的目标是否处于放大态以及目标倍率。
    @discardableResult
    public func toggleZoom(atNormalizedCursor cursor: CGPoint?) -> (isZoomedIn: Bool, targetZoom: CGFloat) {
        lock.withLock { s in
            if s.isZoomedIn {
                s.isZoomedIn = false
                s.targetZoom = 1.0
                s.targetCenter = CGPoint(x: 0.5, y: 0.5)
            } else {
                s.isZoomedIn = true
                s.targetZoom = s.preferredZoomPreset
                let focus = cursor.map(Self.clampUnitPoint) ?? CGPoint(x: 0.5, y: 0.5)
                s.targetCenter = Self.clampedCenter(focus, forZoom: s.targetZoom)
                // 从全景刚开始推近时，将当前中心预对齐到聚焦点，使画面直线丝滑推近光标而非先拐弯再拉近
                if s.currentZoom <= 1.02 {
                    s.currentCenter = s.targetCenter
                    s.centerVelocity = .zero
                }
            }
            return (s.isZoomedIn, s.targetZoom)
        }
    }

    /// 步进调节聚焦倍率（如 `+0.3` / `-0.3`，供快捷键 `⌥=` / `⌥-` 或控制条滚轮调用）。
    /// 若当前处于全景且向上放大，自动丝滑推入聚焦态；若向下缩小低于最小档位，自动退回 `1.0×` 全景。
    @discardableResult
    public func adjustZoom(by delta: CGFloat, atNormalizedCursor cursor: CGPoint?) -> (isZoomedIn: Bool, targetZoom: CGFloat, preset: CGFloat) {
        lock.withLock { s in
            if !s.isZoomedIn {
                guard delta > 0 else {
                    return (false, 1.0, s.preferredZoomPreset)
                }
                s.isZoomedIn = true
                s.preferredZoomPreset = Self.clampPreset(s.preferredZoomPreset)
                s.targetZoom = s.preferredZoomPreset
                let focus = cursor.map(Self.clampUnitPoint) ?? CGPoint(x: 0.5, y: 0.5)
                s.targetCenter = Self.clampedCenter(focus, forZoom: s.targetZoom)
                if s.currentZoom <= 1.02 {
                    s.currentCenter = s.targetCenter
                    s.centerVelocity = .zero
                }
                return (true, s.targetZoom, s.preferredZoomPreset)
            }

            let rawNext = s.preferredZoomPreset + delta
            if delta < 0 && rawNext < Self.minZoomPreset - 0.12 {
                s.isZoomedIn = false
                s.targetZoom = 1.0
                s.targetCenter = CGPoint(x: 0.5, y: 0.5)
                return (false, 1.0, s.preferredZoomPreset)
            }

            let nextPreset = Self.clampPreset(rawNext)
            s.preferredZoomPreset = nextPreset
            s.targetZoom = nextPreset
            s.targetCenter = Self.clampedCenter(s.targetCenter, forZoom: nextPreset)
            return (true, nextPreset, nextPreset)
        }
    }

    /// 立即回退全景（用于重置或暂停收口）。
    public func resetToOverview() {
        lock.withLock { s in
            s.isZoomedIn = false
            s.targetZoom = 1.0
            s.targetCenter = CGPoint(x: 0.5, y: 0.5)
        }
    }

    /// 在指定归一化位置生成一枚点击波纹（`timestamp` 为统一单调时钟，如 `CACurrentMediaTime()`）。
    public func triggerClickRipple(
        atNormalizedPoint point: CGPoint,
        kind: RecordingClickKind,
        at timestamp: TimeInterval
    ) {
        guard point.x >= -0.02, point.x <= 1.02, point.y >= -0.02, point.y <= 1.02 else { return }
        let clamped = Self.clampUnitPoint(point)
        lock.withLock { s in
            guard s.clickRipplesEnabled else { return }
            s.ripples.append(StoredRipple(origin: clamped, startTime: timestamp, kind: kind))
            if s.ripples.count > 12 {
                s.ripples.removeFirst(s.ripples.count - 12)
            }
        }
    }

    /// 供暂停恢复时重置时间步基准，避免长时间暂停后产生巨大 `dt`。
    public func resetClock(to timestamp: TimeInterval) {
        lock.withLock { s in
            s.lastStepTime = timestamp
        }
    }

    /// 轻量查询当前是否需要静态画面补偿渲染（弹簧仍在收敛或存在未播完波纹）。
    public func needsAnimationTick(at timestamp: TimeInterval) -> Bool {
        lock.withLock { s in
            let hasActiveRipple = s.ripples.contains { (timestamp - $0.startTime) < Self.rippleDuration }
            if hasActiveRipple { return true }
            let zoomActive = abs(s.currentZoom - s.targetZoom) > 0.0008 || abs(s.zoomVelocity) > 0.002
            if zoomActive { return true }
            let panActive = hypot(s.currentCenter.x - s.targetCenter.x, s.currentCenter.y - s.targetCenter.y) > 0.0006
                || hypot(s.centerVelocity.x, s.centerVelocity.y) > 0.002
            return panActive
        }
    }

    /// 推进物理引擎一帧并返回当前精确视口与波纹渲染状态。
    public func step(at timestamp: TimeInterval, cursorNormalized: CGPoint?) -> FrameState {
        lock.withLock { s in
            let rawDT: TimeInterval
            if let prev = s.lastStepTime {
                rawDT = max(0.0, timestamp - prev)
            } else {
                rawDT = 1.0 / 60.0
            }
            s.lastStepTime = timestamp

            // 1. 放大态防晕死区追焦：光标只在离开当前视口中间 48% 安全区时柔和推镜
            if s.isZoomedIn, let rawCursor = cursorNormalized,
               rawCursor.x >= 0, rawCursor.x <= 1, rawCursor.y >= 0, rawCursor.y <= 1 {
                let vw = 1.0 / max(1.0, s.targetZoom)
                let vh = 1.0 / max(1.0, s.targetZoom)
                let deadHalfW = vw * Self.deadzoneHalfRatio
                let deadHalfH = vh * Self.deadzoneHalfRatio

                var desiredX = s.targetCenter.x
                var desiredY = s.targetCenter.y
                if rawCursor.x < desiredX - deadHalfW {
                    desiredX = rawCursor.x + deadHalfW
                } else if rawCursor.x > desiredX + deadHalfW {
                    desiredX = rawCursor.x - deadHalfW
                }
                if rawCursor.y < desiredY - deadHalfH {
                    desiredY = rawCursor.y + deadHalfH
                } else if rawCursor.y > desiredY + deadHalfH {
                    desiredY = rawCursor.y - deadHalfH
                }
                s.targetCenter = Self.clampedCenter(CGPoint(x: desiredX, y: desiredY), forZoom: s.targetZoom)
            }

            // 2. 分小步推进临界阻尼弹簧（单子步 <= 1/240s），保证在 24/30/60/120fps 下曲线高度一致且绝对稳定
            let clampedTotalDT = min(rawDT, 0.12)
            let subSteps = max(1, Int(ceil(clampedTotalDT / (1.0 / 240.0))))
            let dt = CGFloat(clampedTotalDT / Double(subSteps))

            if dt > 0 {
                for _ in 0..<subSteps {
                    let zForce = (s.targetZoom - s.currentZoom) * Self.zoomStiffness
                    s.zoomVelocity += (zForce - s.zoomVelocity * Self.zoomDamping) * dt
                    s.currentZoom = max(1.0, s.currentZoom + s.zoomVelocity * dt)

                    let pxForce = (s.targetCenter.x - s.currentCenter.x) * Self.panStiffness
                    let pyForce = (s.targetCenter.y - s.currentCenter.y) * Self.panStiffness
                    s.centerVelocity.x += (pxForce - s.centerVelocity.x * Self.panDamping) * dt
                    s.centerVelocity.y += (pyForce - s.centerVelocity.y * Self.panDamping) * dt
                    s.currentCenter.x = min(max(s.currentCenter.x + s.centerVelocity.x * dt, 0.0), 1.0)
                    s.currentCenter.y = min(max(s.currentCenter.y + s.centerVelocity.y * dt, 0.0), 1.0)
                }
            }

            // 收敛吸附，消除极小数值漂移
            if abs(s.currentZoom - s.targetZoom) < 0.0006 && abs(s.zoomVelocity) < 0.002 {
                s.currentZoom = s.targetZoom
                s.zoomVelocity = 0
            }
            if hypot(s.currentCenter.x - s.targetCenter.x, s.currentCenter.y - s.targetCenter.y) < 0.0005
                && hypot(s.centerVelocity.x, s.centerVelocity.y) < 0.002 {
                s.currentCenter = s.targetCenter
                s.centerVelocity = .zero
            }

            // 3. 清理过期波纹并构建活跃快照
            s.ripples.removeAll { (timestamp - $0.startTime) >= Self.rippleDuration }
            let rippleSnapshots: [RecordingRippleSnapshot] = s.ripples.compactMap { r in
                let age = timestamp - r.startTime
                guard age >= 0, age < Self.rippleDuration else { return nil }
                return RecordingRippleSnapshot(
                    originNormalized: r.origin,
                    progress: CGFloat(age / Self.rippleDuration),
                    kind: r.kind
                )
            }

            // 4. 计算严格不越界的归一化裁剪视口
            let zoom = max(1.0, s.currentZoom)
            let vw = 1.0 / zoom
            let vh = 1.0 / zoom
            let clampedC = Self.clampedCenter(s.currentCenter, forZoom: zoom)
            let viewport = CGRect(
                x: max(0.0, min(1.0 - vw, clampedC.x - vw * 0.5)),
                y: max(0.0, min(1.0 - vh, clampedC.y - vh * 0.5)),
                width: vw,
                height: vh
            )

            let zoomMoving = abs(s.currentZoom - s.targetZoom) > 0.0006 || abs(s.zoomVelocity) > 0.002
            let panMoving = hypot(s.currentCenter.x - s.targetCenter.x, s.currentCenter.y - s.targetCenter.y) > 0.0005
                || hypot(s.centerVelocity.x, s.centerVelocity.y) > 0.002
            let isAnimating = zoomMoving || panMoving || !rippleSnapshots.isEmpty

            return FrameState(
                viewportNormalized: viewport,
                currentZoom: zoom,
                isZoomedIn: s.isZoomedIn,
                targetZoomPreset: s.preferredZoomPreset,
                ripples: rippleSnapshots,
                isAnimating: isAnimating
            )
        }
    }

    public static func clampPreset(_ raw: CGFloat) -> CGFloat {
        let clamped = min(max(raw, minZoomPreset), maxZoomPreset)
        return (clamped * 10.0).rounded() / 10.0
    }

    private static func clampUnitPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0.0), 1.0), y: min(max(p.y, 0.0), 1.0))
    }

    private static func clampedCenter(_ raw: CGPoint, forZoom zoom: CGFloat) -> CGPoint {
        let z = max(1.0, zoom)
        let half = 0.5 / z
        return CGPoint(
            x: min(max(raw.x, half), 1.0 - half),
            y: min(max(raw.y, half), 1.0 - half)
        )
    }
}
