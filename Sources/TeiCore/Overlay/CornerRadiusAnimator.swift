import AppKit
import QuartzCore

public enum CornerRadiusMath {
    /// 根据归一化圆角比例（0...1）计算视图点半径
    public static func resolvedRadius(ratio: CGFloat, in rect: CGRect) -> CGFloat {
        let clamped = min(max(ratio, 0), 1)
        let maxRadius = min(rect.width, rect.height) / 2.0
        return clamped * maxRadius
    }

    /// 将任意矩形以中心收束为严格 1:1 正方形（配合 100% 圆角形成正圆形），并约束在屏幕边界内
    public static func centeredSquareRect(from rect: CGRect, within bounds: CGRect) -> CGRect {
        let side = min(rect.width, rect.height)
        let raw = CGRect(
            x: rect.midX - side / 2.0,
            y: rect.midY - side / 2.0,
            width: side,
            height: side
        )
        return clampOrigin(raw, within: bounds)
    }

    /// 以当前圆心为锚点还原进入圆形前的原始宽高，避免拖动圆形后再滚回矩形时位置跳走
    public static func restoredRect(
        originalSize: CGSize,
        centeredAt currentRect: CGRect,
        within bounds: CGRect
    ) -> CGRect {
        let width = min(originalSize.width, bounds.width)
        let height = min(originalSize.height, bounds.height)
        let raw = CGRect(
            x: currentRect.midX - width / 2.0,
            y: currentRect.midY - height / 2.0,
            width: width,
            height: height
        )
        return clampOrigin(raw, within: bounds)
    }

    private static func clampOrigin(_ rect: CGRect, within bounds: CGRect) -> CGRect {
        let maxX = max(bounds.minX, bounds.maxX - rect.width)
        let maxY = max(bounds.minY, bounds.maxY - rect.height)
        return CGRect(
            x: min(max(rect.origin.x, bounds.minX), maxX),
            y: min(max(rect.origin.y, bounds.minY), maxY),
            width: rect.width,
            height: rect.height
        )
    }
}

/// 120Hz 选区圆角阻尼弹簧控制器：处理滚轮调节圆角、滚到极值收束成正圆与完全可逆展开。
@MainActor
public final class CornerRadiusAnimator: NSObject {
    public struct Output: Sendable, Equatable {
        public let ratio: CGFloat
        public let isCircle: Bool
        public let glowIntensity: CGFloat
        public let showHUDBadge: Bool
        /// 当进入或退出正圆模式时，输出需要平滑过渡的新选区矩形（由外部弹簧缩放器衔接）
        public let morphTargetRect: CGRect?
    }

    private weak var hostView: NSView?
    private let onUpdate: (Output) -> Void

    public private(set) var currentRatio: CGFloat = 0
    public private(set) var targetRatio: CGFloat = 0
    public private(set) var isCircleMode = false

    private var velocity: CGFloat = 0
    private var glowIntensity: CGFloat = 0
    private var showHUDBadge = false
    private var savedSizeBeforeCircle: CGSize?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var hideBadgeTask: Task<Void, Never>?

    public init(hostView: NSView, onUpdate: @escaping (Output) -> Void) {
        self.hostView = hostView
        self.onUpdate = onUpdate
        super.init()
    }

    /// 滚轮增量调整圆角比例（delta > 0 变圆，delta < 0 变方）
    public func adjust(
        delta: CGFloat,
        isPrecise: Bool,
        currentRect: CGRect,
        bounds: CGRect
    ) {
        guard currentRect.width > 1, currentRect.height > 1 else { return }

        let step: CGFloat
        if isPrecise {
            step = min(max(delta * 0.008, -0.14), 0.14)
        } else {
            step = delta > 0 ? 0.12 : -0.12
        }

        let nextRatio = min(max(targetRatio + step, 0), 1)
        applyTargetRatio(nextRatio, currentRect: currentRect, bounds: bounds)
    }

    /// 单击胶囊快速循环：直角（0） → 柔和圆角（~18pt） → 正圆形（1.0） → 直角
    public func cyclePreset(currentRect: CGRect, bounds: CGRect) {
        let minSide = max(1, min(currentRect.width, currentRect.height))
        let softRatio = min(0.45, 36.0 / minSide)

        let nextRatio: CGFloat
        if targetRatio < 0.04 {
            nextRatio = softRatio
        } else if !isCircleMode && targetRatio < 0.96 {
            nextRatio = 1.0
        } else {
            nextRatio = 0.0
        }
        applyTargetRatio(nextRatio, currentRect: currentRect, bounds: bounds)
    }

    /// 用户手动重新拉框/改尺寸时，清除缓存的圆前尺寸（保留当前圆角比例手感）
    public func invalidateSavedPreCircleSize() {
        savedSizeBeforeCircle = nil
    }

    public func stop() {
        hideBadgeTask?.cancel()
        hideBadgeTask = nil
        stopLink()
        glowIntensity = 0
        showHUDBadge = false
    }

    private func applyTargetRatio(_ nextRatio: CGFloat, currentRect: CGRect, bounds: CGRect) {
        let enteringCircle = !isCircleMode && nextRatio >= 0.995
        let leavingCircle = isCircleMode && nextRatio < 0.995

        var morphRect: CGRect?
        if enteringCircle {
            isCircleMode = true
            targetRatio = 1.0
            if abs(currentRect.width - currentRect.height) > 1.5 {
                savedSizeBeforeCircle = currentRect.size
                morphRect = CornerRadiusMath.centeredSquareRect(from: currentRect, within: bounds)
            }
        } else if leavingCircle {
            isCircleMode = false
            targetRatio = nextRatio
            if let saved = savedSizeBeforeCircle {
                morphRect = CornerRadiusMath.restoredRect(
                    originalSize: saved,
                    centeredAt: currentRect,
                    within: bounds
                )
                savedSizeBeforeCircle = nil
            }
        } else {
            targetRatio = nextRatio
            if nextRatio < 0.005 {
                targetRatio = 0
                isCircleMode = false
            }
        }

        glowIntensity = 1.0
        showHUDBadge = true
        scheduleBadgeHide()
        startLinkIfNeeded()
        emit(morphTargetRect: morphRect)
    }

    private func scheduleBadgeHide() {
        hideBadgeTask?.cancel()
        hideBadgeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self else { return }
            self.showHUDBadge = false
            self.emit(morphTargetRect: nil)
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

        let stiffness: CGFloat = 360
        let damping: CGFloat = 28
        let force = (targetRatio - currentRatio) * stiffness
        velocity = (velocity + force * dt) * max(0, 1.0 - damping * dt)
        currentRatio = min(max(currentRatio + velocity * dt, 0), 1)

        let settled = abs(currentRatio - targetRatio) < 0.002 && abs(velocity) < 0.01
        if settled {
            currentRatio = targetRatio
            velocity = 0
            glowIntensity = max(0, glowIntensity - dt * 3.8)
        } else {
            glowIntensity = min(1.0, max(0.35, glowIntensity - dt * 1.2))
        }

        if settled && glowIntensity <= 0.005 {
            glowIntensity = 0
            emit(morphTargetRect: nil)
            stopLink()
        } else {
            emit(morphTargetRect: nil)
        }
    }

    private func emit(morphTargetRect: CGRect?) {
        onUpdate(
            Output(
                ratio: currentRatio,
                isCircle: isCircleMode,
                glowIntensity: glowIntensity,
                showHUDBadge: showHUDBadge,
                morphTargetRect: morphTargetRect
            )
        )
    }
}
