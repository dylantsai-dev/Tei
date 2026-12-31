import CoreGraphics
import Foundation

public struct DisplayTarget: Sendable, Equatable {
    public let displayID: CGDirectDisplayID
    public let frame: CGRect
    public let scaleFactor: CGFloat

    public init(displayID: CGDirectDisplayID, frame: CGRect, scaleFactor: CGFloat) {
        self.displayID = displayID
        self.frame = frame
        self.scaleFactor = scaleFactor
    }
}

public struct CapturedDisplay: @unchecked Sendable {
    public let displayID: CGDirectDisplayID
    public let frame: CGRect
    public let scaleFactor: CGFloat
    public let image: CGImage

    public init(
        displayID: CGDirectDisplayID,
        frame: CGRect,
        scaleFactor: CGFloat,
        image: CGImage
    ) {
        self.displayID = displayID
        self.frame = frame
        self.scaleFactor = scaleFactor
        self.image = image
    }
}

public struct CaptureSelection: Sendable, Equatable {
    /// 选区在遮罩视图内的归一化矩形（左下原点，点坐标）
    public let rectInView: CGRect
    /// 选区在屏幕全局坐标系中的矩形（AppKit 左下原点，点坐标）
    public let rectInScreen: CGRect
    /// 遮罩视图总尺寸（点坐标）
    public let viewSize: CGSize
    /// 选区圆角半径（视图点坐标，0 表示直角矩形）
    public let cornerRadiusInView: CGFloat
    /// 选区上的批注图元列表（视图点坐标，导出时按顺序合成并应用圆角裁剪）
    public let annotations: [AnnotationItem]

    public init(
        rectInView: CGRect,
        rectInScreen: CGRect,
        viewSize: CGSize,
        cornerRadiusInView: CGFloat = 0,
        annotations: [AnnotationItem] = []
    ) {
        self.rectInView = rectInView.standardized
        self.rectInScreen = rectInScreen.standardized
        self.viewSize = viewSize
        self.cornerRadiusInView = max(0, cornerRadiusInView)
        self.annotations = annotations
    }

    public func isValid(minimumDimension: CGFloat = AppConfiguration.minimumSelectionDimension) -> Bool {
        rectInView.width >= minimumDimension && rectInView.height >= minimumDimension
    }
}

public enum CaptureAction: Sendable, Equatable {
    case copyImage
    case pinToScreen
    case scrollCapture
    case recordScreen
    case recognizeText
}

public enum SelectionOutcome: Sendable, Equatable {
    case cancelled
    case completed(CaptureSelection, CaptureAction)
}

public enum CaptureError: LocalizedError, Sendable {
    case noActiveDisplay
    case displayNotFound
    case permissionDenied
    case imageCaptureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noActiveDisplay:
            return L10n.string(.errorNoActiveDisplay)
        case .displayNotFound:
            return L10n.string(.errorDisplayNotFound)
        case .permissionDenied:
            return L10n.string(.errorPermissionDenied)
        case .imageCaptureFailed(let detail):
            return L10n.format(.errorImageCaptureFailed, detail)
        }
    }
}
