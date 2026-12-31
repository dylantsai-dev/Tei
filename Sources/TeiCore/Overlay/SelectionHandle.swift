import CoreGraphics

/// 选区命中区域（AppKit 左下原点坐标系：top 对应 maxY，bottom 对应 minY）
public enum SelectionHandle: CaseIterable, Sendable, Equatable {
    case none
    case inside
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    public static let resizeHandles: [SelectionHandle] = [
        .topLeft, .top, .topRight, .right,
        .bottomRight, .bottom, .bottomLeft, .left,
    ]

    public static let cornerHandles: [SelectionHandle] = [
        .topLeft, .topRight, .bottomRight, .bottomLeft,
    ]

    public var isResizeHandle: Bool {
        switch self {
        case .none, .inside:
            return false
        default:
            return true
        }
    }

    public func anchorPoint(in rect: CGRect, cornerRadius: CGFloat = 0) -> CGPoint {
        let r = min(max(0, cornerRadius), min(rect.width, rect.height) / 2.0)
        // 圆角四分之一弧 45° 中点相对直角外顶点的内缩量：r * (1 - √2 / 2)
        let inward = r * (1.0 - CGFloat(0.5).squareRoot())
        switch self {
        case .topLeft:     return CGPoint(x: rect.minX + inward, y: rect.maxY - inward)
        case .top:         return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight:    return CGPoint(x: rect.maxX - inward, y: rect.maxY - inward)
        case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX - inward, y: rect.minY + inward)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft:  return CGPoint(x: rect.minX + inward, y: rect.minY + inward)
        case .left:        return CGPoint(x: rect.minX, y: rect.midY)
        case .inside, .none:
            return CGPoint(x: rect.midX, y: rect.midY)
        }
    }
}
