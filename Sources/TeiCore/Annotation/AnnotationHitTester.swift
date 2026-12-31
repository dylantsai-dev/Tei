import AppKit
import CoreGraphics

/// 已选中批注图元的控制手柄类型（箭头双端点、标号引线圆点、放大镜取景框四角、矩形/椭圆/放大窗四角、以及 360° 顶部旋转柄）。
public enum AnnotationControlHandle: Sendable, Equatable {
    case arrowStart
    case arrowEnd
    case counterTail
    case magnifierSourceTopLeft
    case magnifierSourceTopRight
    case magnifierSourceBottomRight
    case magnifierSourceBottomLeft
    case topLeft
    case topRight
    case bottomRight
    case bottomLeft
    case rotate
}

/// 纯几何批注命中检测与包围盒/旋转/手柄计算器（不依赖视图状态，100% 可单元测试）。
public enum AnnotationHitTester {
    public static let rotateHandleStemLength: CGFloat = 22.0

    /// 计算图元在自身局部未旋转坐标系中的包围盒。
    public static func unrotatedBoundingBox(of item: AnnotationItem) -> CGRect {
        switch item.kind {
        case .brush(let samples, _, let width, let outlineColor, let outlineWidth):
            let path = AnnotationPathBuilder.fountainPenPath(samples: samples, baseWidth: width.strokePoints)
            let box = path.boundingBoxOfPath
            guard !box.isNull else { return .zero }
            let extra = outlineColor != nil ? outlineWidth.points : 0
            return extra > 0 ? box.insetBy(dx: -extra, dy: -extra) : box

        case .highlighter(let points, _, let width, _):
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x)
                maxX = max(maxX, p.x)
                minY = min(minY, p.y)
                maxY = max(maxY, p.y)
            }
            let half = width.highlighterPoints * 0.5
            return CGRect(x: minX - half, y: minY - half, width: (maxX - minX) + half * 2, height: (maxY - minY) + half * 2)

        case .arrow(let start, let end, _, let width, let outlineColor, let outlineWidth):
            let path = AnnotationPathBuilder.filledArrowPath(from: start, to: end, strokeWidth: width.strokePoints)
            let box = path.boundingBoxOfPath
            let extra = outlineColor != nil ? outlineWidth.points : 0
            if !box.isNull {
                return extra > 0 ? box.insetBy(dx: -extra, dy: -extra) : box
            }
            return CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: abs(end.x - start.x),
                height: abs(end.y - start.y)
            ).insetBy(dx: -(6 + extra), dy: -(6 + extra))

        case .rectangle(let rect, _, let width, let outlineColor, let outlineWidth, _),
             .ellipse(let rect, _, let width, let outlineColor, let outlineWidth, _):
            let half = width.strokePoints * 0.5 + (outlineColor != nil ? outlineWidth.points : 0)
            return rect.standardized.insetBy(dx: -half, dy: -half)

        case .mosaic(let points, let width):
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x)
                maxX = max(maxX, p.x)
                minY = min(minY, p.y)
                maxY = max(maxY, p.y)
            }
            let half = width.mosaicBrushPoints * 0.5
            return CGRect(x: minX - half, y: minY - half, width: (maxX - minX) + half * 2, height: (maxY - minY) + half * 2)

        case .text(let origin, let content, let color, let width, let outlineColor, let outlineWidth):
            let size = measureTextSize(content: content, color: color, fontSize: width.fontSizePoints)
            let pad = outlineColor != nil ? outlineWidth.points : 0
            return CGRect(
                x: origin.x - pad,
                y: origin.y - size.height - pad,
                width: max(12, size.width + pad * 2),
                height: max(12, size.height + pad * 2)
            )

        case .counter(let center, _, let tailPoint, _, let width, let outlineColor, let outlineWidth):
            let base = AnnotationPathBuilder.counterBoundingBox(
                center: center,
                diameter: width.counterDiameterPoints,
                tailPoint: tailPoint
            )
            let extra = outlineColor != nil ? outlineWidth.points : 1.5
            return base.insetBy(dx: -extra, dy: -extra)

        case .magnifier(let sourceRect, let lensCenter, let zoom, let ratio, _, let width, let outlineColor, let outlineWidth):
            let layout = AnnotationPathBuilder.magnifierLayout(sourceRect: sourceRect, lensCenter: lensCenter, zoom: zoom, cornerRatio: ratio)
            let border = width.magnifierBorderPoints
            let extra = border * 0.5 + (outlineColor != nil ? outlineWidth.points : 2.0)
            return layout.sourceRect.insetBy(dx: -extra, dy: -extra)
                .union(layout.lensRect.insetBy(dx: -extra, dy: -extra))
        }
    }

    /// 图元绕自身几何中心旋转的枢轴点（视图坐标）。
    public static func rotationPivot(of item: AnnotationItem) -> CGPoint {
        switch item.kind {
        case .rectangle(let rect, _, _, _, _, _), .ellipse(let rect, _, _, _, _, _):
            let std = rect.standardized
            return CGPoint(x: std.midX, y: std.midY)
        case .text(let origin, let content, let color, let width, _, _):
            let size = measureTextSize(content: content, color: color, fontSize: width.fontSizePoints)
            return CGPoint(x: origin.x + size.width * 0.5, y: origin.y - size.height * 0.5)
        case .counter(let center, _, _, _, _, _, _):
            return center
        case .magnifier(_, let lensCenter, _, _, _, _, _, _):
            return lensCenter
        default:
            let box = unrotatedBoundingBox(of: item)
            return CGPoint(x: box.midX, y: box.midY)
        }
    }

    /// 局部坐标 -> 旋转后视图坐标变换矩阵。
    public static func rotationTransform(for item: AnnotationItem) -> CGAffineTransform {
        guard abs(item.rotation) > 1e-5 else { return .identity }
        let pivot = rotationPivot(of: item)
        return CGAffineTransform(translationX: pivot.x, y: pivot.y)
            .rotated(by: item.rotation)
            .translatedBy(x: -pivot.x, y: -pivot.y)
    }

    /// 视图坐标 -> 图元自身局部未旋转坐标逆变换矩阵。
    public static func inverseRotationTransform(for item: AnnotationItem) -> CGAffineTransform {
        guard abs(item.rotation) > 1e-5 else { return .identity }
        let pivot = rotationPivot(of: item)
        return CGAffineTransform(translationX: pivot.x, y: pivot.y)
            .rotated(by: -item.rotation)
            .translatedBy(x: -pivot.x, y: -pivot.y)
    }

    /// 选中态虚线引导框的局部未旋转矩形（矩形/椭圆紧贴几何边线，文字/画笔/荧光笔/马赛克/标号外扩 5pt，箭头与放大镜返回 `nil`）。
    public static func localSelectionGuideRect(for item: AnnotationItem) -> CGRect? {
        switch item.kind {
        case .arrow, .magnifier:
            return nil
        case .rectangle(let rect, _, _, _, _, _), .ellipse(let rect, _, _, _, _, _):
            return rect.standardized
        case .brush, .highlighter, .mosaic, .text, .counter:
            let box = unrotatedBoundingBox(of: item)
            return box.isEmpty ? nil : box.insetBy(dx: -5, dy: -5)
        }
    }

    /// 顶部旋转连杆起止点（视图坐标，含旋转）：`anchor` 在选框顶边中点，`handle` 在其正上方 22pt 处。
    public static func rotateStemEndpoints(for item: AnnotationItem) -> (anchor: CGPoint, handle: CGPoint)? {
        guard let guide = localSelectionGuideRect(for: item), !guide.isEmpty else { return nil }
        let xform = rotationTransform(for: item)
        let localAnchor = CGPoint(x: guide.midX, y: guide.maxY)
        let localHandle = CGPoint(x: guide.midX, y: guide.maxY + rotateHandleStemLength)
        return (localAnchor.applying(xform), localHandle.applying(xform))
    }

    /// 计算单条批注在视图坐标系中的外接轴对齐包围盒（已计入 360° 旋转）。
    public static func boundingBox(of item: AnnotationItem) -> CGRect {
        let local = unrotatedBoundingBox(of: item)
        guard !local.isEmpty else { return .zero }
        guard abs(item.rotation) > 1e-5 else { return local }
        return local.applying(rotationTransform(for: item))
    }

    /// 返回选中态全部控制手柄列表（视图坐标，含 360° 旋转映射与顶部旋转柄）。
    public static func controlHandles(for item: AnnotationItem) -> [(handle: AnnotationControlHandle, point: CGPoint)] {
        let xform = rotationTransform(for: item)
        var handles: [(handle: AnnotationControlHandle, point: CGPoint)] = []
        switch item.kind {
        case .arrow(let start, let end, _, _, _, _):
            handles.append((.arrowStart, start.applying(xform)))
            handles.append((.arrowEnd, end.applying(xform)))
        case .rectangle(let rect, _, _, _, _, _), .ellipse(let rect, _, _, _, _, _):
            let std = rect.standardized
            handles.append((.topLeft, CGPoint(x: std.minX, y: std.maxY).applying(xform)))
            handles.append((.topRight, CGPoint(x: std.maxX, y: std.maxY).applying(xform)))
            handles.append((.bottomRight, CGPoint(x: std.maxX, y: std.minY).applying(xform)))
            handles.append((.bottomLeft, CGPoint(x: std.minX, y: std.minY).applying(xform)))
        case .brush, .highlighter, .mosaic, .text:
            break
        case .counter(_, _, let tailPoint, _, _, _, _):
            if let tailPoint {
                handles.append((.counterTail, tailPoint.applying(xform)))
            }
        case .magnifier(let sourceRect, let lensCenter, let zoom, let ratio, _, _, _, _):
            let layout = AnnotationPathBuilder.magnifierLayout(sourceRect: sourceRect, lensCenter: lensCenter, zoom: zoom, cornerRatio: ratio)
            let lens = layout.lensRect
            let src = layout.sourceRect
            // 四角手柄随圆角率无级沿 45° 内缩，始终严丝合缝贴合真实圆角弧线（0% 贴直角、100% 贴正圆弧）
            let arcInsetFactor: CGFloat = 1.0 - 0.70710678
            let lInset = layout.lensCornerRadius * arcInsetFactor
            let sInset = layout.sourceCornerRadius * arcInsetFactor
            handles.append((.topLeft, CGPoint(x: lens.minX + lInset, y: lens.maxY - lInset)))
            handles.append((.topRight, CGPoint(x: lens.maxX - lInset, y: lens.maxY - lInset)))
            handles.append((.bottomRight, CGPoint(x: lens.maxX - lInset, y: lens.minY + lInset)))
            handles.append((.bottomLeft, CGPoint(x: lens.minX + lInset, y: lens.minY + lInset)))
            handles.append((.magnifierSourceTopLeft, CGPoint(x: src.minX + sInset, y: src.maxY - sInset)))
            handles.append((.magnifierSourceTopRight, CGPoint(x: src.maxX - sInset, y: src.maxY - sInset)))
            handles.append((.magnifierSourceBottomRight, CGPoint(x: src.maxX - sInset, y: src.minY + sInset)))
            handles.append((.magnifierSourceBottomLeft, CGPoint(x: src.minX + sInset, y: src.minY + sInset)))
        }
        if let stem = rotateStemEndpoints(for: item) {
            handles.append((.rotate, stem.handle))
        }
        return handles
    }

    public static func hitTestHandle(
        for item: AnnotationItem,
        at point: CGPoint,
        tolerance: CGFloat = 10.5
    ) -> AnnotationControlHandle? {
        for entry in controlHandles(for: item) {
            let hitRadius = (entry.handle == .rotate) ? max(tolerance, 13.5) : tolerance
            if hypot(point.x - entry.point.x, point.y - entry.point.y) <= hitRadius {
                return entry.handle
            }
        }
        return nil
    }

    /// 按绘制叠放顺序自顶向下命中检测；`includeBrushAndMosaic` 在非选择工具下可关闭以免干扰连续落笔。
    public static func hitTest(
        items: [AnnotationItem],
        at point: CGPoint,
        includeBrushAndMosaic: Bool = true,
        selectedID: UUID? = nil
    ) -> UUID? {
        if let selectedID, let selected = items.first(where: { $0.id == selectedID }) {
            if hitTestHandle(for: selected, at: point) != nil {
                return selectedID
            }
            if containsPoint(in: selected, point: point, preferBoundingBox: true) {
                return selectedID
            }
        }

        for item in items.reversed() {
            if !includeBrushAndMosaic {
                switch item.kind {
                case .brush, .highlighter, .mosaic:
                    continue
                default:
                    break
                }
            }
            if containsPoint(in: item, point: point, preferBoundingBox: false) {
                return item.id
            }
        }
        return nil
    }

    public static func containsPoint(
        in item: AnnotationItem,
        point: CGPoint,
        preferBoundingBox: Bool
    ) -> Bool {
        let localBox = unrotatedBoundingBox(of: item)
        guard !localBox.isEmpty else { return false }

        // 将点击坐标逆旋转回图元局部空间，任意 0°–360° 角度下命中均严格精确
        let localPoint = point.applying(inverseRotationTransform(for: item))

        if preferBoundingBox {
            if case .magnifier = item.kind {
                // 放大镜两个分离框体不做整片大外接矩形命中，避免把两框之间的空白误判为拖放大镜
            } else {
                return localBox.insetBy(dx: -6, dy: -6).contains(localPoint)
            }
        }

        guard localBox.insetBy(dx: -10, dy: -10).contains(localPoint) else { return false }

        switch item.kind {
        case .text:
            return localBox.insetBy(dx: -5, dy: -5).contains(localPoint)

        case .arrow(let start, let end, _, let width, let outlineColor, let outlineWidth):
            let filled = AnnotationPathBuilder.filledArrowPath(from: start, to: end, strokeWidth: width.strokePoints)
            if filled.contains(localPoint) { return true }
            let extra = outlineColor != nil ? outlineWidth.points * 2.0 : 0
            let hitWidth = max(14.0, width.strokePoints * 2.4 + extra)
            let line = CGMutablePath()
            line.move(to: start)
            line.addLine(to: end)
            let stroked = line.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
            return stroked.contains(localPoint)

        case .rectangle(let rect, _, let width, let outlineColor, let outlineWidth, let isFilled):
            let path = AnnotationPathBuilder.rectanglePath(rect: rect)
            if isFilled && path.contains(localPoint) { return true }
            let extra = outlineColor != nil ? outlineWidth.points * 2.0 : 0
            let hitWidth = max(14.0, width.strokePoints + extra + 10.0)
            let stroked = path.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
            return stroked.contains(localPoint)

        case .ellipse(let rect, _, let width, let outlineColor, let outlineWidth, let isFilled):
            let path = AnnotationPathBuilder.ellipsePath(rect: rect)
            if isFilled && path.contains(localPoint) { return true }
            let extra = outlineColor != nil ? outlineWidth.points * 2.0 : 0
            let hitWidth = max(14.0, width.strokePoints + extra + 10.0)
            let stroked = path.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
            return stroked.contains(localPoint)

        case .brush(let samples, _, let width, let outlineColor, let outlineWidth):
            let pts = samples.map(\.point)
            let path = AnnotationPathBuilder.smoothStrokePath(points: pts)
            let extra = outlineColor != nil ? outlineWidth.points * 2.0 : 0
            let hitWidth = max(14.0, width.strokePoints + extra + 10.0)
            let stroked = path.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
            return stroked.contains(localPoint)

        case .highlighter(let points, _, let width, _):
            let path = AnnotationPathBuilder.highlighterPath(points: points)
            let hitWidth = max(18.0, width.highlighterPoints + 6.0)
            let stroked = path.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
            return stroked.contains(localPoint)

        case .mosaic(let points, let width):
            let path = AnnotationPathBuilder.smoothStrokePath(points: points)
            let hitWidth = max(16.0, width.mosaicBrushPoints)
            let stroked = path.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
            return stroked.contains(localPoint)

        case .counter(let center, _, let tailPoint, _, let width, let outlineColor, let outlineWidth):
            let m = AnnotationPathBuilder.counterCalloutMetrics(
                center: center,
                diameter: width.counterDiameterPoints,
                tailPoint: tailPoint
            )
            let extra = outlineColor != nil ? outlineWidth.points : 2.0
            if hypot(localPoint.x - center.x, localPoint.y - center.y) <= m.radius + extra + 4.0 {
                return true
            }
            if let tip = m.activeTailPoint {
                if hypot(localPoint.x - tip.x, localPoint.y - tip.y) <= m.dotRadius + extra + 6.0 {
                    return true
                }
                let line = CGMutablePath()
                line.move(to: center)
                line.addLine(to: tip)
                let hitWidth = max(12.0, m.lineWidth + extra * 2.0 + 8.0)
                let stroked = line.copy(strokingWithWidth: hitWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)
                return stroked.contains(localPoint)
            }
            return false

        case .magnifier(let sourceRect, let lensCenter, let zoom, let ratio, _, let width, let outlineColor, let outlineWidth):
            let layout = AnnotationPathBuilder.magnifierLayout(sourceRect: sourceRect, lensCenter: lensCenter, zoom: zoom, cornerRatio: ratio)
            let border = width.magnifierBorderPoints
            let extra = border * 0.5 + (outlineColor != nil ? outlineWidth.points : 2.0) + 4.0
            let lensHitRect = layout.lensRect.insetBy(dx: -extra, dy: -extra)
            let lensHitPath = AnnotationPathBuilder.magnifierPath(
                in: lensHitRect,
                cornerRadius: layout.lensCornerRadius + extra,
                cornerRatio: ratio
            )
            if lensHitPath.contains(localPoint) {
                return true
            }
            let srcHitRect = layout.sourceRect.insetBy(dx: -extra, dy: -extra)
            let srcHitPath = AnnotationPathBuilder.magnifierPath(
                in: srcHitRect,
                cornerRadius: layout.sourceCornerRadius + extra,
                cornerRatio: ratio
            )
            if srcHitPath.contains(localPoint) {
                return true
            }
            if let s = layout.connectorStart, let e = layout.connectorEnd {
                let line = CGMutablePath()
                line.move(to: s)
                line.addLine(to: e)
                let stroked = line.copy(strokingWithWidth: max(12.0, border + extra * 2.0), lineCap: .round, lineJoin: .round, miterLimit: 4)
                return stroked.contains(localPoint)
            }
            return false
        }
    }

    /// 双击未选中空心矩形/椭圆内部时，自顶向下命中几何内部（不影响单击在空心框内落笔绘制其它批注）。
    public static func hitTestFillableShapeInterior(
        items: [AnnotationItem],
        at point: CGPoint
    ) -> UUID? {
        for item in items.reversed() {
            let localPoint = point.applying(inverseRotationTransform(for: item))
            switch item.kind {
            case .rectangle(let rect, _, _, _, _, _):
                if AnnotationPathBuilder.rectanglePath(rect: rect).contains(localPoint) {
                    return item.id
                }
            case .ellipse(let rect, _, _, _, _, _):
                if AnnotationPathBuilder.ellipsePath(rect: rect).contains(localPoint) {
                    return item.id
                }
            default:
                continue
            }
        }
        return nil
    }

    /// 计算多选编组图元的整体外接轴对齐包围盒（用于多选框与成组边界钳制）。
    public static func groupBoundingBox(of items: [AnnotationItem]) -> CGRect {
        var result: CGRect = .null
        for item in items {
            let box = boundingBox(of: item)
            guard !box.isEmpty else { continue }
            result = result.isNull ? box : result.union(box)
        }
        return result.isNull ? .zero : result
    }

    /// 判断某条批注是否与拉框矩形相交（支持 360° 旋转、斜箭头、放大镜双框及自由笔画，避免对角空白误选）。
    public static func intersectsMarquee(_ marqueeRect: CGRect, item: AnnotationItem) -> Bool {
        let std = marqueeRect.standardized
        guard std.width > 0.5 || std.height > 0.5 else { return false }

        let worldBox = boundingBox(of: item)
        guard !worldBox.isEmpty, worldBox.intersects(std) else { return false }
        if std.contains(worldBox) { return true }

        let rot = rotationTransform(for: item)
        switch item.kind {
        case .arrow(let start, let end, _, let width, _, _):
            let s = start.applying(rot)
            let e = end.applying(rot)
            let pad = max(4.0, width.strokePoints * 0.6)
            return segmentIntersectsRect(s, e, rect: std.insetBy(dx: -pad, dy: -pad))

        case .brush(let samples, _, let width, _, _):
            let pad = max(3.0, width.strokePoints * 0.5)
            let hitRect = std.insetBy(dx: -pad, dy: -pad)
            let pts = samples.map { $0.point.applying(rot) }
            return polylineIntersectsRect(pts, rect: hitRect)

        case .highlighter(let points, _, let width, _):
            let pad = max(4.0, width.highlighterPoints * 0.5)
            let hitRect = std.insetBy(dx: -pad, dy: -pad)
            let pts = points.map { $0.applying(rot) }
            return polylineIntersectsRect(pts, rect: hitRect)

        case .mosaic(let points, let width):
            let pad = max(4.0, width.mosaicBrushPoints * 0.5)
            let hitRect = std.insetBy(dx: -pad, dy: -pad)
            let pts = points.map { $0.applying(rot) }
            return polylineIntersectsRect(pts, rect: hitRect)

        case .magnifier(let sourceRect, let lensCenter, let zoom, let ratio, _, let width, _, _):
            let layout = AnnotationPathBuilder.magnifierLayout(
                sourceRect: sourceRect,
                lensCenter: lensCenter,
                zoom: zoom,
                cornerRatio: ratio
            )
            let pad = width.magnifierBorderPoints * 0.5 + 1.0
            if layout.sourceRect.insetBy(dx: -pad, dy: -pad).intersects(std) { return true }
            if layout.lensRect.insetBy(dx: -pad, dy: -pad).intersects(std) { return true }
            if let s = layout.connectorStart, let e = layout.connectorEnd {
                return segmentIntersectsRect(s, e, rect: std.insetBy(dx: -pad, dy: -pad))
            }
            return false

        case .counter(let center, _, let tailPoint, _, let width, _, _):
            let m = AnnotationPathBuilder.counterCalloutMetrics(
                center: center,
                diameter: width.counterDiameterPoints,
                tailPoint: tailPoint
            )
            let cWorld = center.applying(rot)
            let closestX = min(max(cWorld.x, std.minX), std.maxX)
            let closestY = min(max(cWorld.y, std.minY), std.maxY)
            if hypot(cWorld.x - closestX, cWorld.y - closestY) <= m.radius + 1.5 {
                return true
            }
            if let tip = m.activeTailPoint {
                let tWorld = tip.applying(rot)
                return segmentIntersectsRect(cWorld, tWorld, rect: std.insetBy(dx: -m.dotRadius, dy: -m.dotRadius))
            }
            return false

        case .rectangle, .ellipse, .text:
            guard abs(item.rotation) > 1e-5 else {
                return true
            }
            let localBox = unrotatedBoundingBox(of: item)
            let corners = [
                CGPoint(x: localBox.minX, y: localBox.minY).applying(rot),
                CGPoint(x: localBox.maxX, y: localBox.minY).applying(rot),
                CGPoint(x: localBox.maxX, y: localBox.maxY).applying(rot),
                CGPoint(x: localBox.minX, y: localBox.maxY).applying(rot),
            ]
            for i in 0..<4 {
                if segmentIntersectsRect(corners[i], corners[(i + 1) % 4], rect: std) {
                    return true
                }
            }
            // 拉框完全落在旋转矩形内部时，检查拉框中心逆旋转后是否落在局部矩形内
            let inv = inverseRotationTransform(for: item)
            let marqueeCenter = CGPoint(x: std.midX, y: std.midY).applying(inv)
            return localBox.contains(marqueeCenter)
        }
    }

    private static func polylineIntersectsRect(_ points: [CGPoint], rect: CGRect) -> Bool {
        guard let first = points.first else { return false }
        if points.count == 1 { return rect.contains(first) }
        for i in 0..<(points.count - 1) {
            if segmentIntersectsRect(points[i], points[i + 1], rect: rect) {
                return true
            }
        }
        return false
    }

    /// Liang-Barsky 精确线段-矩形相交测试。
    private static func segmentIntersectsRect(_ p0: CGPoint, _ p1: CGPoint, rect: CGRect) -> Bool {
        if rect.contains(p0) || rect.contains(p1) { return true }
        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        var t0: CGFloat = 0.0
        var t1: CGFloat = 1.0
        let tests: [(CGFloat, CGFloat)] = [
            (-dx, p0.x - rect.minX),
            (dx, rect.maxX - p0.x),
            (-dy, p0.y - rect.minY),
            (dy, rect.maxY - p0.y),
        ]
        for (p, q) in tests {
            if abs(p) < 1e-9 {
                if q < 0 { return false }
            } else {
                let r = q / p
                if p < 0 {
                    if r > t1 { return false }
                    if r > t0 { t0 = r }
                } else {
                    if r < t0 { return false }
                    if r < t1 { t1 = r }
                }
            }
        }
        return t0 <= t1
    }

    public static func measureTextSize(
        content: String,
        color: AnnotationColor,
        fontSize: CGFloat
    ) -> CGSize {
        let attrs = AnnotationCompositor.makeTextAttributes(color: color, fontSize: fontSize, shadowScale: 1.0)
        let attrStr = NSAttributedString(string: content, attributes: attrs)
        let rect = attrStr.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }
}
