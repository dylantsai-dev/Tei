import CoreGraphics
import Foundation

/// 长截屏启动上下文：由 F1 选区确认后传入。
public struct ScrollCaptureRequest: @unchecked Sendable {
    public let displayTarget: DisplayTarget
    public let selection: CaptureSelection
    public let initialFrame: CGImage
    public let settings: ScrollCaptureSettings

    public init(
        displayTarget: DisplayTarget,
        selection: CaptureSelection,
        initialFrame: CGImage,
        settings: ScrollCaptureSettings
    ) {
        self.displayTarget = displayTarget
        self.selection = selection
        self.initialFrame = initialFrame
        self.settings = settings
    }
}

/// 单帧拼接后的状态反馈，驱动侧边预览条提示与自动滚动触底检测。
public enum ScrollStitchFeedback: Sendable, Equatable {
    case idle
    case stitched(deltaPixels: Int, totalWidth: Int, totalHeight: Int)
    case noChange
    case scrolledTooFast
    case reachedMaxHeight(totalWidth: Int, totalHeight: Int)
}

/// 长截屏会话结束输出：取消或产出完整拼接长图及目标动作（复制 / 贴图）。
public enum ScrollCaptureOutcome: @unchecked Sendable {
    case cancelled
    case completed(CGImage, CaptureAction)
}

/// 单帧拼接算法匹配输出（供 Stitcher 与 CanvasBuilder 衔接）。
public struct ScrollStitchDecision: Sendable, Equatable {
    public let deltaPixels: Int
    public let stickyTopPixels: Int
    public let stickyBottomPixels: Int
    public let confidence: Double

    public init(
        deltaPixels: Int,
        stickyTopPixels: Int,
        stickyBottomPixels: Int,
        confidence: Double
    ) {
        self.deltaPixels = deltaPixels
        self.stickyTopPixels = stickyTopPixels
        self.stickyBottomPixels = stickyBottomPixels
        self.confidence = confidence
    }
}
