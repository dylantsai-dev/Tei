import AppKit

/// 负责构建选区暗化镂空遮罩、像素级发丝外框与贴边四角抓手的几何路径（支持任意圆角与正圆形），
/// 供 GPU 合成 `CAShapeLayer` 管线与 CoreGraphics 回退绘制共用。
@MainActor
public enum SelectionRenderer {
    /// 所有存储的 `CGPath` 均为不可变副本，可安全跨并发域只读共享。
    public struct Geometry: @unchecked Sendable {
        public let alignedRect: CGRect?
        public let clampedCornerRadius: CGFloat
        public let maskPath: CGPath
        public let borderPath: CGPath?
        public let bracketsPath: CGPath?
    }

    public nonisolated static func buildGeometry(
        bounds: CGRect,
        selectionRect: CGRect,
        showHandles: Bool,
        zoomGlow: CGFloat = 0,
        cornerRadius: CGFloat = 0
    ) -> Geometry {
        let aligned = pixelAlignedRect(for: selectionRect)
        let clampedRadius: CGFloat
        if let aligned {
            clampedRadius = clampedCornerRadius(cornerRadius, in: aligned)
        } else {
            clampedRadius = 0
        }

        let mask = maskPath(bounds: bounds, selectionRect: aligned, cornerRadius: clampedRadius)
        guard let aligned else {
            return Geometry(
                alignedRect: nil,
                clampedCornerRadius: 0,
                maskPath: mask,
                borderPath: nil,
                bracketsPath: nil
            )
        }

        let border = borderPath(for: aligned, cornerRadius: clampedRadius)
        let brackets: CGPath?
        if showHandles, aligned.width >= 28, aligned.height >= 28 {
            brackets = cornerBracketsPath(
                for: aligned,
                cornerRadius: clampedRadius,
                zoomGlow: zoomGlow
            )
        } else {
            brackets = nil
        }

        return Geometry(
            alignedRect: aligned,
            clampedCornerRadius: clampedRadius,
            maskPath: mask,
            borderPath: border,
            bracketsPath: brackets
        )
    }

    public nonisolated static func pixelAlignedRect(for rect: CGRect) -> CGRect? {
        let std = rect.standardized
        guard std.width >= 1, std.height >= 1 else { return nil }
        return CGRect(
            x: round(std.minX),
            y: round(std.minY),
            width: max(1, round(std.width)),
            height: max(1, round(std.height))
        )
    }

    public nonisolated static func clampedCornerRadius(_ cornerRadius: CGFloat, in alignedRect: CGRect) -> CGFloat {
        min(max(0, cornerRadius), min(alignedRect.width, alignedRect.height) / 2.0)
    }

    public nonisolated static func maskPath(
        bounds: CGRect,
        selectionRect alignedRect: CGRect?,
        cornerRadius clampedRadius: CGFloat
    ) -> CGPath {
        let maskPath = CGMutablePath()
        maskPath.addRect(bounds)
        if let alignedRect {
            if clampedRadius > 0.5 {
                let hole = CGPath(
                    roundedRect: alignedRect,
                    cornerWidth: clampedRadius,
                    cornerHeight: clampedRadius,
                    transform: nil
                )
                maskPath.addPath(hole)
            } else {
                maskPath.addRect(alignedRect)
            }
        }
        return maskPath.copy() ?? maskPath
    }

    public nonisolated static func borderPath(
        for alignedRect: CGRect,
        cornerRadius clampedRadius: CGFloat
    ) -> CGPath {
        let strokeRect = alignedRect.insetBy(dx: -0.5, dy: -0.5)
        let strokeRadius = clampedRadius > 0.5
            ? min(clampedRadius + 0.5, min(strokeRect.width, strokeRect.height) / 2.0)
            : 0
        return strokeRadius > 0.5
            ? CGPath(roundedRect: strokeRect, cornerWidth: strokeRadius, cornerHeight: strokeRadius, transform: nil)
            : CGPath(rect: strokeRect, transform: nil)
    }

    /// 沿真实边框几何构建四个角抓手路径：
    /// - `r == 0`：标准直角 L 标；
    /// - 小圆角（`arm > π/4 * r`）：直线切段 + 精确圆角弧 + 直线切段；
    /// - 大圆角/正圆（`arm <= π/4 * r`）：沿 45°/135°/225°/315° 圆弧中心对称延展的贴边弧段。
    public nonisolated static func cornerBracketsPath(
        for alignedRect: CGRect,
        cornerRadius clampedRadius: CGFloat,
        zoomGlow: CGFloat = 0
    ) -> CGPath {
        let clampedGlow = min(max(zoomGlow, 0), 1)
        let frame = alignedRect.insetBy(dx: -0.5, dy: -0.5)
        let sr = clampedRadius > 0.5
            ? min(clampedRadius + 0.5, min(frame.width, frame.height) / 2.0)
            : 0
        let arm = min(11.0 + 2.5 * clampedGlow, min(frame.width, frame.height) * 0.22)

        let path = CGMutablePath()

        if sr <= 0.5 {
            path.move(to: CGPoint(x: frame.minX, y: frame.maxY - arm))
            path.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
            path.addLine(to: CGPoint(x: frame.minX + arm, y: frame.maxY))

            path.move(to: CGPoint(x: frame.maxX - arm, y: frame.maxY))
            path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY - arm))

            path.move(to: CGPoint(x: frame.maxX, y: frame.minY + arm))
            path.addLine(to: CGPoint(x: frame.maxX, y: frame.minY))
            path.addLine(to: CGPoint(x: frame.maxX - arm, y: frame.minY))

            path.move(to: CGPoint(x: frame.minX + arm, y: frame.minY))
            path.addLine(to: CGPoint(x: frame.minX, y: frame.minY))
            path.addLine(to: CGPoint(x: frame.minX, y: frame.minY + arm))
        } else {
            let halfQuarterArcLength = (.pi / 4.0) * sr
            let corners: [(center: CGPoint, startAngle: CGFloat, endAngle: CGFloat, pStart: CGPoint, pEnd: CGPoint)] = [
                // 左上角：从左侧边向上绕弧到顶边（π -> π/2，顺时针）
                (
                    CGPoint(x: frame.minX + sr, y: frame.maxY - sr),
                    .pi,
                    .pi / 2.0,
                    CGPoint(x: frame.minX, y: frame.maxY - sr),
                    CGPoint(x: frame.minX + sr, y: frame.maxY)
                ),
                // 右上角：从顶边向右绕弧到右侧边（π/2 -> 0，顺时针）
                (
                    CGPoint(x: frame.maxX - sr, y: frame.maxY - sr),
                    .pi / 2.0,
                    0,
                    CGPoint(x: frame.maxX - sr, y: frame.maxY),
                    CGPoint(x: frame.maxX, y: frame.maxY - sr)
                ),
                // 右下角：从右侧边向下绕弧到底边（0 -> -π/2，顺时针）
                (
                    CGPoint(x: frame.maxX - sr, y: frame.minY + sr),
                    0,
                    -.pi / 2.0,
                    CGPoint(x: frame.maxX, y: frame.minY + sr),
                    CGPoint(x: frame.maxX - sr, y: frame.minY)
                ),
                // 左下角：从底边向左绕弧到左侧边（-π/2 -> -π，顺时针）
                (
                    CGPoint(x: frame.minX + sr, y: frame.minY + sr),
                    -.pi / 2.0,
                    -.pi,
                    CGPoint(x: frame.minX + sr, y: frame.minY),
                    CGPoint(x: frame.minX, y: frame.minY + sr)
                ),
            ]

            if arm <= halfQuarterArcLength {
                let halfSpan = arm / sr
                for c in corners {
                    let mid = (c.startAngle + c.endAngle) / 2.0
                    let a0 = mid + halfSpan
                    let a1 = mid - halfSpan
                    path.move(to: CGPoint(x: c.center.x + sr * cos(a0), y: c.center.y + sr * sin(a0)))
                    path.addArc(center: c.center, radius: sr, startAngle: a0, endAngle: a1, clockwise: true)
                }
            } else {
                let straight = arm - halfQuarterArcLength
                let tangents: [(startVec: CGPoint, endVec: CGPoint)] = [
                    (CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0)),  // 左上
                    (CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1)), // 右上
                    (CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0)),  // 右下
                    (CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)),   // 左下
                ]
                for (idx, c) in corners.enumerated() {
                    let t = tangents[idx]
                    let entry = CGPoint(x: c.pStart.x + t.startVec.x * straight, y: c.pStart.y + t.startVec.y * straight)
                    let exit = CGPoint(x: c.pEnd.x + t.endVec.x * straight, y: c.pEnd.y + t.endVec.y * straight)
                    path.move(to: entry)
                    path.addLine(to: c.pStart)
                    path.addArc(center: c.center, radius: sr, startAngle: c.startAngle, endAngle: c.endAngle, clockwise: true)
                    path.addLine(to: exit)
                }
            }
        }

        return path.copy() ?? path
    }

    public static func draw(
        in context: CGContext,
        bounds: CGRect,
        snapshotImage: CGImage,
        selectionRect: CGRect,
        showHandles: Bool,
        zoomGlow: CGFloat = 0,
        cornerRadius: CGFloat = 0
    ) {
        context.draw(snapshotImage, in: bounds)

        let geometry = buildGeometry(
            bounds: bounds,
            selectionRect: selectionRect,
            showHandles: showHandles,
            zoomGlow: zoomGlow,
            cornerRadius: cornerRadius
        )

        context.saveGState()
        context.setFillColor(NSColor.black.withAlphaComponent(0.42).cgColor)
        context.addPath(geometry.maskPath)
        context.fillPath(using: .evenOdd)
        context.restoreGState()

        guard let borderPath = geometry.borderPath else { return }
        let clampedGlow = min(max(zoomGlow, 0), 1)

        if clampedGlow > 0.01 {
            context.saveGState()
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.16 * clampedGlow).cgColor)
            context.setLineWidth(2.5 + 5.5 * clampedGlow)
            context.addPath(borderPath)
            context.strokePath()

            context.setStrokeColor(NSColor.white.withAlphaComponent(0.32 * clampedGlow).cgColor)
            context.setLineWidth(1.6 + 2.0 * clampedGlow)
            context.addPath(borderPath)
            context.strokePath()
            context.restoreGState()
        }

        context.saveGState()
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
        context.setLineWidth(2.4)
        context.addPath(borderPath)
        context.strokePath()

        context.setStrokeColor(NSColor.white.withAlphaComponent(0.86 + 0.12 * clampedGlow).cgColor)
        context.setLineWidth(1.0)
        context.addPath(borderPath)
        context.strokePath()
        context.restoreGState()

        if let bracketsPath = geometry.bracketsPath {
            let lineWidth = 2.2 + 0.35 * clampedGlow
            context.saveGState()
            context.setLineCap(.round)
            context.setLineJoin(.round)

            if clampedGlow > 0.2 {
                context.setStrokeColor(NSColor.white.withAlphaComponent(0.28 * clampedGlow).cgColor)
                context.setLineWidth(lineWidth + 3.0 * clampedGlow)
            } else {
                context.setStrokeColor(NSColor.black.withAlphaComponent(0.36).cgColor)
                context.setLineWidth(3.8)
            }
            context.addPath(bracketsPath)
            context.strokePath()

            context.setStrokeColor(NSColor.white.withAlphaComponent(0.98).cgColor)
            context.setLineWidth(lineWidth)
            context.addPath(bracketsPath)
            context.strokePath()
            context.restoreGState()
        }
    }
}
