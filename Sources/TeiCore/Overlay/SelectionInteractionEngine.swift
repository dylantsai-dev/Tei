import CoreGraphics

/// 纯几何选区交互状态机：不依赖 NSView，负责框选、拖动平移、八方向缩放与键盘微调。
public struct SelectionInteractionEngine: Sendable, Equatable {
    public enum DragMode: Sendable, Equatable {
        case idle
        case creating(origin: CGPoint)
        case moving(anchorPoint: CGPoint, originalRect: CGRect)
        case resizing(handle: SelectionHandle, originalRect: CGRect, grabOffset: CGPoint)
    }

    public private(set) var selectionRect: CGRect = .zero
    public private(set) var dragMode: DragMode = .idle

    private let cornerHitRadius: CGFloat
    private let edgeHitHalfWidth: CGFloat

    public var isInteracting: Bool {
        dragMode != .idle
    }

    public var hasSelection: Bool {
        !selectionRect.isEmpty
    }

    public init(
        initialRect: CGRect = .zero,
        cornerHitRadius: CGFloat = 10,
        edgeHitHalfWidth: CGFloat = 6
    ) {
        self.selectionRect = initialRect.standardized
        self.cornerHitRadius = cornerHitRadius
        self.edgeHitHalfWidth = edgeHitHalfWidth
    }

    public func hitTest(point: CGPoint, cornerRadius: CGFloat = 0) -> SelectionHandle {
        guard !selectionRect.isEmpty else { return .none }

        let r = min(max(0, cornerRadius), min(selectionRect.width, selectionRect.height) / 2.0)

        // 1. 优先命中贴在真实圆角弧线上的四角控制点
        let effectiveCornerHit = max(cornerHitRadius, r > 8 ? 12 : cornerHitRadius)
        for corner in SelectionHandle.cornerHandles {
            let center = corner.anchorPoint(in: selectionRect, cornerRadius: r)
            if hypot(point.x - center.x, point.y - center.y) <= effectiveCornerHit {
                return corner
            }
        }

        // 大圆角/正圆时，沿四分之一圆角弧线 ±26° 范围内也归属对应角缩放手柄
        if r > 10, let arcCorner = hitTestCornerArc(point: point, radius: r) {
            return arcCorner
        }

        // 2. 其次命中四条有效直边（大圆角/正圆时保留四极中点附近可拉伸段，绝不延伸进角外空白）
        let t = edgeHitHalfWidth
        let minEdgeHalf: CGFloat = 14
        let topBotLeft = min(selectionRect.minX + r, selectionRect.midX - minEdgeHalf)
        let topBotRight = max(selectionRect.maxX - r, selectionRect.midX + minEdgeHalf)
        let leftRightBot = min(selectionRect.minY + r, selectionRect.midY - minEdgeHalf)
        let leftRightTop = max(selectionRect.maxY - r, selectionRect.midY + minEdgeHalf)

        if abs(point.y - selectionRect.maxY) <= t,
           point.x >= topBotLeft - t, point.x <= topBotRight + t {
            return .top
        }
        if abs(point.y - selectionRect.minY) <= t,
           point.x >= topBotLeft - t, point.x <= topBotRight + t {
            return .bottom
        }
        if abs(point.x - selectionRect.minX) <= t,
           point.y >= leftRightBot - t, point.y <= leftRightTop + t {
            return .left
        }
        if abs(point.x - selectionRect.maxX) <= t,
           point.y >= leftRightBot - t, point.y <= leftRightTop + t {
            return .right
        }

        // 3. 命中真实圆角/圆形选区内部（角外暗化遮罩区域不误判为内部拖动）
        if r > 0.5 {
            let path = CGPath(roundedRect: selectionRect, cornerWidth: r, cornerHeight: r, transform: nil)
            if path.contains(point) {
                return .inside
            }
        } else if selectionRect.contains(point) {
            return .inside
        }

        return .none
    }

    public mutating func beginDrag(at point: CGPoint, in bounds: CGRect, cornerRadius: CGFloat = 0) {
        let clamped = clamp(point, to: bounds)
        let handle = hitTest(point: clamped, cornerRadius: cornerRadius)

        switch handle {
        case .inside:
            dragMode = .moving(anchorPoint: clamped, originalRect: selectionRect)
        case .none:
            selectionRect = CGRect(origin: clamped, size: .zero)
            dragMode = .creating(origin: clamped)
        default:
            // 记录圆角弧上抓点到外接矩形角点的偏移量，保证从圆角弧开始拖拽时选区零跳变
            let grabOffset: CGPoint
            if SelectionHandle.cornerHandles.contains(handle) {
                let r = min(max(0, cornerRadius), min(selectionRect.width, selectionRect.height) / 2.0)
                if r > 0.5 {
                    let squareCorner = handle.anchorPoint(in: selectionRect, cornerRadius: 0)
                    grabOffset = CGPoint(x: squareCorner.x - clamped.x, y: squareCorner.y - clamped.y)
                } else {
                    grabOffset = .zero
                }
            } else {
                grabOffset = .zero
            }
            dragMode = .resizing(handle: handle, originalRect: selectionRect, grabOffset: grabOffset)
        }
    }

    public mutating func updateDrag(
        to point: CGPoint,
        in bounds: CGRect,
        constrainSquare: Bool = false
    ) {
        let clamped = clamp(point, to: bounds)

        switch dragMode {
        case .idle:
            return
        case .creating(let origin):
            if constrainSquare {
                selectionRect = squareRect(from: origin, toward: clamped, in: bounds)
            } else {
                selectionRect = CGRect(
                    x: min(origin.x, clamped.x),
                    y: min(origin.y, clamped.y),
                    width: abs(clamped.x - origin.x),
                    height: abs(clamped.y - origin.y)
                )
            }
        case .moving(let anchor, let original):
            let dx = clamped.x - anchor.x
            let dy = clamped.y - anchor.y
            selectionRect = clampedTranslatedRect(original, dx: dx, dy: dy, within: bounds)
        case .resizing(let handle, let original, let grabOffset):
            let adjusted = clamp(
                CGPoint(x: clamped.x + grabOffset.x, y: clamped.y + grabOffset.y),
                to: bounds
            )
            if constrainSquare, let opposite = oppositeCorner(for: handle, in: original) {
                selectionRect = squareRect(from: opposite, toward: adjusted, in: bounds)
            } else {
                selectionRect = resizedRect(from: original, handle: handle, to: adjusted)
            }
        }
    }

    private func hitTestCornerArc(point: CGPoint, radius r: CGFloat) -> SelectionHandle? {
        let tol = edgeHitHalfWidth + 2.0
        let corners: [(handle: SelectionHandle, center: CGPoint, midAngle: CGFloat)] = [
            (.topLeft, CGPoint(x: selectionRect.minX + r, y: selectionRect.maxY - r), 3.0 * .pi / 4.0),
            (.topRight, CGPoint(x: selectionRect.maxX - r, y: selectionRect.maxY - r), .pi / 4.0),
            (.bottomRight, CGPoint(x: selectionRect.maxX - r, y: selectionRect.minY + r), -.pi / 4.0),
            (.bottomLeft, CGPoint(x: selectionRect.minX + r, y: selectionRect.minY + r), -3.0 * .pi / 4.0),
        ]
        let maxAngleDiff: CGFloat = .pi / 7.0 // ~25.7° around 45° diagonal
        for item in corners {
            let dx = point.x - item.center.x
            let dy = point.y - item.center.y
            let dist = hypot(dx, dy)
            guard abs(dist - r) <= tol else { continue }
            var delta = atan2(dy, dx) - item.midAngle
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            if abs(delta) <= maxAngleDiff {
                return item.handle
            }
        }
        return nil
    }

    /// 返回当前平移拖拽未经边界裁剪的原始目标框（供弹性橡皮筋边缘缓冲计算）
    public func rawMovingRect(for point: CGPoint) -> CGRect? {
        guard case .moving(let anchor, let original) = dragMode else { return nil }
        return CGRect(
            x: original.origin.x + (point.x - anchor.x),
            y: original.origin.y + (point.y - anchor.y),
            width: original.width,
            height: original.height
        )
    }

    public mutating func endDrag() {
        dragMode = .idle
    }

    public mutating func nudge(dx: CGFloat, dy: CGFloat, in bounds: CGRect) {
        guard !selectionRect.isEmpty else { return }
        selectionRect = clampedTranslatedRect(selectionRect, dx: dx, dy: dy, within: bounds)
    }

    public mutating func syncSelectionRect(_ rect: CGRect) {
        selectionRect = rect.standardized
    }

    /// 以选区中心为锚点等比放大/缩小选区，保持宽高比且自动贴边不越界。
    public mutating func scale(
        by factor: CGFloat,
        minimumDimension: CGFloat = 16,
        in bounds: CGRect
    ) {
        guard !selectionRect.isEmpty,
              factor > 0,
              selectionRect.width > 0,
              selectionRect.height > 0,
              bounds.width > 0,
              bounds.height > 0
        else {
            return
        }

        let minScale = max(minimumDimension / selectionRect.width, minimumDimension / selectionRect.height)
        let maxScale = min(bounds.width / selectionRect.width, bounds.height / selectionRect.height)
        let effectiveMin = min(minScale, maxScale)
        let appliedFactor = min(max(factor, effectiveMin), maxScale)

        let newWidth = selectionRect.width * appliedFactor
        let newHeight = selectionRect.height * appliedFactor
        let centerX = selectionRect.midX
        let centerY = selectionRect.midY

        let rawRect = CGRect(
            x: centerX - newWidth / 2,
            y: centerY - newHeight / 2,
            width: newWidth,
            height: newHeight
        )
        selectionRect = clampedTranslatedRect(rawRect, dx: 0, dy: 0, within: bounds)
    }

    private func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    private func clampedTranslatedRect(
        _ rect: CGRect,
        dx: CGFloat,
        dy: CGFloat,
        within bounds: CGRect
    ) -> CGRect {
        let maxOriginX = max(bounds.minX, bounds.maxX - rect.width)
        let maxOriginY = max(bounds.minY, bounds.maxY - rect.height)
        let x = min(max(rect.origin.x + dx, bounds.minX), maxOriginX)
        let y = min(max(rect.origin.y + dy, bounds.minY), maxOriginY)
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }

    private func squareRect(from anchor: CGPoint, toward point: CGPoint, in bounds: CGRect) -> CGRect {
        let dx = point.x - anchor.x
        let dy = point.y - anchor.y
        let dirX: CGFloat = dx >= 0 ? 1 : -1
        let dirY: CGFloat = dy >= 0 ? 1 : -1

        let maxW = dirX > 0 ? (bounds.maxX - anchor.x) : (anchor.x - bounds.minX)
        let maxH = dirY > 0 ? (bounds.maxY - anchor.y) : (anchor.y - bounds.minY)
        let side = min(max(abs(dx), abs(dy)), max(0, maxW), max(0, maxH))

        let endX = anchor.x + dirX * side
        let endY = anchor.y + dirY * side
        return CGRect(
            x: min(anchor.x, endX),
            y: min(anchor.y, endY),
            width: side,
            height: side
        )
    }

    private func oppositeCorner(for handle: SelectionHandle, in rect: CGRect) -> CGPoint? {
        switch handle {
        case .topLeft:     return CGPoint(x: rect.maxX, y: rect.minY)
        case .topRight:    return CGPoint(x: rect.minX, y: rect.minY)
        case .bottomLeft:  return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.minX, y: rect.maxY)
        default:           return nil
        }
    }

    private func resizedRect(
        from original: CGRect,
        handle: SelectionHandle,
        to point: CGPoint
    ) -> CGRect {
        var minX = original.minX
        var maxX = original.maxX
        var minY = original.minY
        var maxY = original.maxY

        switch handle {
        case .left, .topLeft, .bottomLeft:
            minX = min(point.x, original.maxX)
            maxX = max(point.x, original.maxX)
        case .right, .topRight, .bottomRight:
            minX = min(original.minX, point.x)
            maxX = max(original.minX, point.x)
        default:
            break
        }

        switch handle {
        case .top, .topLeft, .topRight:
            minY = min(original.minY, point.y)
            maxY = max(original.minY, point.y)
        case .bottom, .bottomLeft, .bottomRight:
            minY = min(point.y, original.maxY)
            maxY = max(point.y, original.maxY)
        default:
            break
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
