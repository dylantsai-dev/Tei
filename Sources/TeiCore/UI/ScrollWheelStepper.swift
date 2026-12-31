import CoreGraphics

/// 将鼠标离散滚轮与触控板高精度双指滑动统一转换为「滚一下切一格」的离散步进器：
/// - 鼠标滚轮每格稳定输出 ±1，避免快滚跳过多项；
/// - 触控板累积到设定阈值后步进 ±1，并自动过滤抬手后的惯性余滑（momentum），手感干脆不漂移；
/// - 同时兼容垂直滚轮（向下滚 = 下一项）与水平双指滑（向右滑 = 下一项）。
public struct ScrollWheelStepper: Sendable, Equatable {
    private let preciseThreshold: CGFloat
    private var preciseAccumulator: CGFloat = 0

    public init(preciseThreshold: CGFloat = 22.0) {
        self.preciseThreshold = max(4.0, preciseThreshold)
    }

    /// 消费单次滚动事件，返回应步进的格数（`+1` 为下一项，`-1` 为上一项，`0` 表示尚未跨过步进阈值或已忽略惯性）。
    public mutating func consume(
        deltaX: CGFloat,
        deltaY: CGFloat,
        isPrecise: Bool,
        isMomentum: Bool = false,
        shouldResetPhase: Bool = false
    ) -> Int {
        if shouldResetPhase {
            preciseAccumulator = 0
        }
        if isMomentum {
            return 0
        }

        let dominantDelta = abs(deltaX) > abs(deltaY) ? deltaX : deltaY
        guard dominantDelta != 0 else { return 0 }

        if !isPrecise {
            preciseAccumulator = 0
            // AppKit 滚轮语义：deltaY < 0 为向下滚动（下一项），deltaX < 0 为向右滚动（下一项）
            return dominantDelta < 0 ? 1 : -1
        }

        let directed = -dominantDelta
        if (preciseAccumulator > 0 && directed < 0) || (preciseAccumulator < 0 && directed > 0) {
            preciseAccumulator = 0
        }
        preciseAccumulator += directed

        guard abs(preciseAccumulator) >= preciseThreshold else { return 0 }
        let step = preciseAccumulator > 0 ? 1 : -1
        preciseAccumulator -= CGFloat(step) * preciseThreshold
        return step
    }

    public mutating func reset() {
        preciseAccumulator = 0
    }

    /// 循环步进索引（首尾无缝相接）。
    public static func steppedIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((current + delta) % count + count) % count
    }
}
