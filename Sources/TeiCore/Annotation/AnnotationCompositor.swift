import AppKit
import CoreGraphics
import CoreText

/// 将批注图元精确合成到裁剪后的高分 Retina `CGImage` 上（支持马赛克像素块、荧光笔、矢量画笔/箭头/图形、序号标号、外描边与零偏移文字）。
public enum AnnotationCompositor {
    /// 荧光笔单层通透不透明度（在深色 IDE 与浅色网页下均明亮清晰，且单路径绘制零回折叠深）。
    public static let highlighterOpacity: CGFloat = 0.38
    /// 生成像素风马赛克图像：采用纯 CoreGraphics 降采样 + 最近邻放大，零 CoreImage 编译延迟且像素块边界锐利。
    public static func makePixelatedImage(from image: CGImage, blockSizePixels: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let block = max(2, blockSizePixels)
        let smallW = max(1, (width + block - 1) / block)
        let smallH = max(1, (height + block - 1) / block)
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let downCtx = CGContext(
            data: nil,
            width: smallW,
            height: smallH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        downCtx.interpolationQuality = .medium
        downCtx.draw(image, in: CGRect(x: 0, y: 0, width: smallW, height: smallH))
        guard let tiny = downCtx.makeImage() else { return nil }

        guard let upCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        upCtx.interpolationQuality = .none
        upCtx.setShouldAntialias(false)
        upCtx.draw(tiny, in: CGRect(x: 0, y: 0, width: width, height: height))
        return upCtx.makeImage()
    }

    /// 把视图坐标下的全部批注按原始绘制顺序合成到已裁剪的 `croppedImage` 上（圆角遮罩应在合成之后再应用）。
    /// 传入 `fullSnapshotImage` 时，即便放大镜取景框放在白框之外（跨选区编辑），也能高清采样全屏原图内容。
    public static func render(
        annotations: [AnnotationItem],
        onto croppedImage: CGImage,
        selectionInView: CGRect,
        viewSize: CGSize,
        fullSnapshotImage: CGImage? = nil
    ) -> CGImage? {
        guard !annotations.isEmpty else { return croppedImage }

        let stdSelection = selectionInView.standardized
        let width = croppedImage.width
        let height = croppedImage.height
        guard width > 0, height > 0, stdSelection.width > 0, stdSelection.height > 0, viewSize.width > 0 else {
            return croppedImage
        }

        let scaleX = CGFloat(width) / stdSelection.width
        let scaleY = CGFloat(height) / stdSelection.height
        let scale = (scaleX + scaleY) * 0.5

        let colorSpace = croppedImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.draw(croppedImage, in: canvasRect)

        // 按马赛克量化块像素边长惰性缓存像素化底图，保持与图层绘制顺序严格一致
        var mosaicCache: [Int: CGImage] = [:]
        let toExport = AnnotationPathBuilder.viewToExportTransform(
            selectionInView: stdSelection,
            scaleX: scaleX,
            scaleY: scaleY
        )

        for item in annotations {
            let hasRotation = abs(item.rotation) > 1e-5

            switch item.kind {
            case .mosaic(let points, let strokeWidth):
                guard !points.isEmpty else { continue }
                let blockPx = max(4, Int((strokeWidth.mosaicBlockPoints * scale).rounded()))
                let pixelated: CGImage?
                if let cached = mosaicCache[blockPx] {
                    pixelated = cached
                } else {
                    let generated = makePixelatedImage(from: croppedImage, blockSizePixels: blockPx)
                    if let generated { mosaicCache[blockPx] = generated }
                    pixelated = generated
                }
                guard let pixelated else { continue }

                // 马赛克只旋转裁剪遮罩路径，不旋转底层像素化图像，确保采样像素坐标与画面严丝合缝
                let rawViewPath = AnnotationPathBuilder.smoothStrokePath(points: points)
                let rotatedViewPath: CGPath
                if hasRotation {
                    var rot = AnnotationHitTester.rotationTransform(for: item)
                    rotatedViewPath = rawViewPath.copy(using: &rot) ?? rawViewPath
                } else {
                    rotatedViewPath = rawViewPath
                }
                var transform = toExport
                let exportPath = rotatedViewPath.copy(using: &transform) ?? rotatedViewPath
                let stroked = exportPath.copy(
                    strokingWithWidth: strokeWidth.mosaicBrushPoints * scale,
                    lineCap: .round,
                    lineJoin: .round,
                    miterLimit: 10
                )
                context.saveGState()
                context.addPath(stroked)
                context.clip()
                context.draw(pixelated, in: canvasRect)
                context.restoreGState()

            case .brush, .highlighter, .arrow, .rectangle, .ellipse, .text, .counter, .magnifier:
                context.saveGState()
                if hasRotation {
                    let pivotExport = AnnotationHitTester.rotationPivot(of: item).applying(toExport)
                    context.translateBy(x: pivotExport.x, y: pivotExport.y)
                    context.rotate(by: item.rotation)
                    context.translateBy(x: -pivotExport.x, y: -pivotExport.y)
                }

                switch item.kind {
                case .brush(let samples, let color, let strokeWidth, let outlineColor, let outlineWidth):
                    guard !samples.isEmpty else { break }
                    var transform = toExport
                    let viewPath = AnnotationPathBuilder.fountainPenPath(
                        samples: samples,
                        baseWidth: strokeWidth.strokePoints
                    )
                    let exportPath = viewPath.copy(using: &transform) ?? viewPath
                    if let outlineColor {
                        context.setStrokeColor(outlineColor.cgColor)
                        context.setLineWidth(outlineWidth.points * 2.0 * scale)
                        context.setLineJoin(.round)
                        context.setLineCap(.round)
                        context.addPath(exportPath)
                        context.strokePath()
                    }
                    context.setFillColor(color.cgColor)
                    context.addPath(exportPath)
                    context.fillPath()

                case .highlighter(let points, let color, let strokeWidth, let opacity):
                    guard !points.isEmpty else { break }
                    var transform = toExport
                    let viewPath = AnnotationPathBuilder.highlighterPath(points: points)
                    let exportPath = viewPath.copy(using: &transform) ?? viewPath
                    let inkColor = color.cgColor.copy(alpha: opacity.alpha) ?? color.cgColor
                    context.setStrokeColor(inkColor)
                    context.setLineWidth(strokeWidth.highlighterPoints * scale)
                    context.setLineCap(.round)
                    context.setLineJoin(.round)
                    context.addPath(exportPath)
                    context.strokePath()

                case .arrow(let start, let end, let color, let strokeWidth, let outlineColor, let outlineWidth):
                    let p0 = start.applying(toExport)
                    let p1 = end.applying(toExport)
                    let arrowPath = AnnotationPathBuilder.filledArrowPath(
                        from: p0,
                        to: p1,
                        strokeWidth: strokeWidth.strokePoints * scale
                    )
                    if let outlineColor {
                        context.setStrokeColor(outlineColor.cgColor)
                        context.setLineWidth(outlineWidth.points * 2.0 * scale)
                        context.setLineJoin(.round)
                        context.setLineCap(.round)
                        context.addPath(arrowPath)
                        context.strokePath()
                    }
                    context.setFillColor(color.cgColor)
                    context.addPath(arrowPath)
                    context.fillPath()

                case .rectangle(let rect, let color, let strokeWidth, let outlineColor, let outlineWidth, let isFilled):
                    let mapped = rect.applying(toExport)
                    let path = AnnotationPathBuilder.rectanglePath(rect: mapped, cornerRadius: 3.0 * scale)
                    context.setLineJoin(.round)
                    if let outlineColor {
                        context.setStrokeColor(outlineColor.cgColor)
                        context.setLineWidth((strokeWidth.strokePoints + outlineWidth.points * 2.0) * scale)
                        context.addPath(path)
                        context.strokePath()
                    }
                    if isFilled {
                        context.setFillColor(color.cgColor)
                        context.addPath(path)
                        context.fillPath()
                    }
                    context.setStrokeColor(color.cgColor)
                    context.setLineWidth(strokeWidth.strokePoints * scale)
                    context.addPath(path)
                    context.strokePath()

                case .ellipse(let rect, let color, let strokeWidth, let outlineColor, let outlineWidth, let isFilled):
                    let mapped = rect.applying(toExport)
                    let path = AnnotationPathBuilder.ellipsePath(rect: mapped)
                    if let outlineColor {
                        context.setStrokeColor(outlineColor.cgColor)
                        context.setLineWidth((strokeWidth.strokePoints + outlineWidth.points * 2.0) * scale)
                        context.addPath(path)
                        context.strokePath()
                    }
                    if isFilled {
                        context.setFillColor(color.cgColor)
                        context.addPath(path)
                        context.fillPath()
                    }
                    context.setStrokeColor(color.cgColor)
                    context.setLineWidth(strokeWidth.strokePoints * scale)
                    context.addPath(path)
                    context.strokePath()

                case .text(let origin, let content, let color, let strokeWidth, let outlineColor, let outlineWidth):
                    drawText(
                        content: content,
                        originInExport: origin.applying(toExport),
                        canvasHeightPixels: CGFloat(height),
                        color: color,
                        outlineColor: outlineColor,
                        fontSizePixels: strokeWidth.fontSizePoints * scale,
                        outlinePixels: outlineWidth.points * scale,
                        scale: scale,
                        in: context
                    )

                case .counter(let center, let number, let tailPoint, let color, let strokeWidth, let outlineColor, let outlineWidth):
                    drawCounterBadge(
                        center: center.applying(toExport),
                        number: number,
                        tailPoint: tailPoint?.applying(toExport),
                        diameter: strokeWidth.counterDiameterPoints * scale,
                        color: color,
                        outlineColor: outlineColor,
                        outlineWidth: outlineWidth.points * scale,
                        scale: scale,
                        in: context
                    )

                case .magnifier(let sourceRect, let lensCenter, let zoom, let ratio, let color, let strokeWidth, let outlineColor, let outlineWidth):
                    let sourceImg = fullSnapshotImage ?? croppedImage
                    let sourceCanvasRect = fullSnapshotImage != nil
                        ? CGRect(origin: .zero, size: viewSize).applying(toExport)
                        : canvasRect
                    drawMagnifier(
                        sourceRect: sourceRect.applying(toExport),
                        lensCenter: lensCenter.applying(toExport),
                        zoom: zoom,
                        cornerRatio: ratio,
                        color: color,
                        borderWidth: strokeWidth.magnifierBorderPoints * scale,
                        outlineColor: outlineColor,
                        outlineWidth: outlineWidth.points * scale,
                        scale: scale,
                        croppedImage: sourceImg,
                        canvasRect: sourceCanvasRect,
                        in: context
                    )

                case .mosaic:
                    break
                }

                context.restoreGState()
            }
        }

        return context.makeImage()
    }

    /// 统一文字主色绘制样式（无外描边时自带柔和暗影保证任意底色可读；有显式外描边时由外描边层承担对比度，字面更干净）。
    public static func makeTextAttributes(
        color: AnnotationColor,
        fontSize: CGFloat,
        shadowScale: CGFloat = 1.0,
        includeShadow: Bool = true
    ) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color.nsColor,
        ]
        if includeShadow {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.65)
            shadow.shadowOffset = NSSize(width: 0, height: -1.0 * shadowScale)
            shadow.shadowBlurRadius = 3.0 * shadowScale
            attrs[.shadow] = shadow
        }
        return attrs
    }

    /// 文字外描边层属性（纯外扩描边、置底绘制于主色文字下方，避免内缩侵占中文字体内部笔画空隙）。
    public static func makeTextOutlineAttributes(
        outlineColor: AnnotationColor,
        fontSize: CGFloat,
        outlineWidth: CGFloat
    ) -> [NSAttributedString.Key: Any] {
        // AppKit 的 .strokeWidth 以字号百分比计，正值表示只画描边不填充
        let strokePercent = Float(min(75.0, max(2.0, (outlineWidth * 2.0 / max(fontSize, 1.0)) * 100.0)))
        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .strokeColor: outlineColor.nsColor,
            .strokeWidth: NSNumber(value: strokePercent),
        ]
    }

    /// 采用与 `NSTextView` 一致的顶部对齐翻转坐标系绘制文字，确保编辑态与提交/导出态严格 0px 垂直零偏移。
    public static func drawTextInFlippedContext(
        content: String,
        topLeft: CGPoint,
        color: AnnotationColor,
        outlineColor: AnnotationColor?,
        fontSize: CGFloat,
        outlineWidth: CGFloat,
        shadowScale: CGFloat,
        in context: CGContext
    ) {
        let fillAttrs = makeTextAttributes(
            color: color,
            fontSize: fontSize,
            shadowScale: shadowScale,
            includeShadow: outlineColor == nil
        )
        let fillStr = NSAttributedString(string: content, attributes: fillAttrs)
        let bounds = fillStr.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        // 在 flipped: true 坐标系中，rect.minY 严格对齐首行顶边，增加宽/高安全余量绝不会把文字往上顶
        let drawRect = CGRect(
            x: topLeft.x,
            y: topLeft.y,
            width: ceil(bounds.width) + 4 * shadowScale,
            height: ceil(bounds.height) + 4 * shadowScale
        )

        if let outlineColor {
            let outlineAttrs = makeTextOutlineAttributes(
                outlineColor: outlineColor,
                fontSize: fontSize,
                outlineWidth: outlineWidth
            )
            let outlineStr = NSAttributedString(string: content, attributes: outlineAttrs)
            context.saveGState()
            context.setLineJoin(.round)
            context.setLineCap(.round)
            outlineStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            context.restoreGState()
        }

        fillStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private static func drawText(
        content: String,
        originInExport: CGPoint,
        canvasHeightPixels: CGFloat,
        color: AnnotationColor,
        outlineColor: AnnotationColor?,
        fontSizePixels: CGFloat,
        outlinePixels: CGFloat,
        scale: CGFloat,
        in context: CGContext
    ) {
        context.saveGState()
        context.translateBy(x: 0, y: canvasHeightPixels)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        drawTextInFlippedContext(
            content: content,
            topLeft: CGPoint(x: originInExport.x, y: canvasHeightPixels - originInExport.y),
            color: color,
            outlineColor: outlineColor,
            fontSize: fontSizePixels,
            outlineWidth: outlinePixels,
            shadowScale: scale,
            in: context
        )
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    /// 共享纯 CoreGraphics 序号标号渲染（实时 2x 图层与最终 Retina 导出严格共用）：
    /// - 支援纯正圆徽章与精致 `● ──── ①` 引线圆点指针（远近距离均利落清爽，不拉成粗萝卜）；
    /// - 两遍合一轮廓绘制（先垫底整套外描边/微白边与投影，再顶层实色填充连线+端点圆点+圆徽章），接缝处完全无缝一体；
    /// - 采用 SF Pro Rounded 粗体 + CoreText 精确字形墨迹包围盒视觉居中，浅色底自动切深炭黑字色。
    public static func drawCounterBadge(
        center: CGPoint,
        number: Int,
        tailPoint: CGPoint?,
        diameter: CGFloat,
        color: AnnotationColor,
        outlineColor: AnnotationColor?,
        outlineWidth: CGFloat,
        scale: CGFloat,
        in context: CGContext
    ) {
        let clampedNum = min(max(number, 1), 99)
        let metrics = AnnotationPathBuilder.counterCalloutMetrics(
            center: center,
            diameter: diameter,
            tailPoint: tailPoint
        )

        func drawUnifiedSilhouette(extraBorder: CGFloat, fillColor: CGColor) {
            if let tip = metrics.activeTailPoint {
                context.setStrokeColor(fillColor)
                context.setLineWidth(metrics.lineWidth + extraBorder * 2.0)
                context.setLineCap(.round)
                context.move(to: center)
                context.addLine(to: tip)
                context.strokePath()

                let dr = metrics.dotRadius + extraBorder
                context.setFillColor(fillColor)
                context.fillEllipse(in: CGRect(x: tip.x - dr, y: tip.y - dr, width: dr * 2, height: dr * 2))
            }
            let cr = metrics.radius + extraBorder
            context.setFillColor(fillColor)
            context.fillEllipse(in: CGRect(x: center.x - cr, y: center.y - cr, width: cr * 2, height: cr * 2))
        }

        context.saveGState()
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)

        if let outlineColor {
            // Pass 1：统一绘制外扩描边底座（连线 + 目标圆点 + 徽章圆），接缝零割裂
            drawUnifiedSilhouette(extraBorder: outlineWidth, fillColor: outlineColor.cgColor)
            // Pass 2：顶层实色填充整个 `● ──── ①` 本体
            drawUnifiedSilhouette(extraBorder: 0, fillColor: color.cgColor)
        } else {
            // 默认无自定义外描边：统一给整套 `● ──── ①` 投柔和暗影 + 1.4pt 极简白边，任何底色都清爽醒目
            let defaultRim = 1.4 * scale
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -1.1 * scale),
                blur: 3.2 * scale,
                color: NSColor.black.withAlphaComponent(0.36).cgColor
            )
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            drawUnifiedSilhouette(
                extraBorder: defaultRim,
                fillColor: NSColor.white.withAlphaComponent(0.92).cgColor
            )
            context.endTransparencyLayer()
            context.restoreGState()

            drawUnifiedSilhouette(extraBorder: 0, fillColor: color.cgColor)
        }

        // 数字按圆体粗体 + CoreText 真实字形墨迹框视觉居中
        let text = "\(clampedNum)"
        let fontSize = diameter * (clampedNum >= 10 ? 0.49 : 0.58)
        let baseFont = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let roundedFont: NSFont
        if let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded),
           let f = NSFont(descriptor: roundedDesc, size: fontSize) {
            roundedFont = f
        } else {
            roundedFont = baseFont
        }
        let digitColor = color.preferredContrastingTextColor.nsColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: roundedFont,
            .foregroundColor: digitColor,
        ]
        let attrString = NSAttributedString(string: text, attributes: attrs)
        let ctLine = CTLineCreateWithAttributedString(attrString)
        let glyphBounds = CTLineGetBoundsWithOptions(ctLine, [.useGlyphPathBounds])
        let drawX = center.x - glyphBounds.midX
        let drawY = center.y - glyphBounds.midY

        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(ctLine, context)
        context.restoreGState()

        context.restoreGState()
    }

    /// 2x Retina 可选区域放大镜特写渲染（0% 直角矩形 ↔ 圆角卡片 ↔ 100% 圆形无级渐变，取景框 + 边线引线 + 光学玻璃特写窗）。
    public static func drawMagnifier(
        sourceRect: CGRect,
        lensCenter: CGPoint,
        zoom: CGFloat,
        cornerRatio: CGFloat = AnnotationItem.defaultMagnifierCornerRatio,
        color: AnnotationColor,
        borderWidth: CGFloat,
        outlineColor: AnnotationColor?,
        outlineWidth: CGFloat,
        scale: CGFloat,
        croppedImage: CGImage,
        canvasRect: CGRect,
        in context: CGContext
    ) {
        let layout = AnnotationPathBuilder.magnifierLayout(
            sourceRect: sourceRect,
            lensCenter: lensCenter,
            zoom: zoom,
            cornerRatio: cornerRatio,
            scale: scale
        )
        let srcPath = AnnotationPathBuilder.magnifierPath(
            in: layout.sourceRect,
            cornerRadius: layout.sourceCornerRadius,
            cornerRatio: layout.cornerRatio
        )
        let lensPath = AnnotationPathBuilder.magnifierPath(
            in: layout.lensRect,
            cornerRadius: layout.lensCornerRadius,
            cornerRatio: layout.cornerRatio
        )
        let sourceStrokeW = min(max(1.5 * scale, borderWidth * 0.72), 2.6 * scale)
        let stemW = min(max(1.5 * scale, borderWidth * 0.75), 2.8 * scale)

        context.saveGState()
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)

        // 1. 取景选框：极轻主题色透明蒙层 + 柔和暗影/外描边 + 纤细清晰的圆角取景边框
        context.setFillColor(color.nsColor.withAlphaComponent(0.07).cgColor)
        context.addPath(srcPath)
        context.fillPath()

        if let outlineColor {
            context.setStrokeColor(outlineColor.cgColor)
            context.setLineWidth(sourceStrokeW + outlineWidth * 1.6)
            context.addPath(srcPath)
            context.strokePath()
        } else {
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.36).cgColor)
            context.setLineWidth(sourceStrokeW + 1.4 * scale)
            context.addPath(srcPath)
            context.strokePath()
        }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(sourceStrokeW)
        context.addPath(srcPath)
        context.strokePath()

        // 2. 取景框边线 → 放大卡片边线的精致引线（重合时自动隐去）
        if let startPt = layout.connectorStart, let endPt = layout.connectorEnd {
            let anchorDotR = max(2.6 * scale, stemW * 1.3)
            if let outlineColor {
                context.setStrokeColor(outlineColor.cgColor)
                context.setLineWidth(stemW + outlineWidth * 1.6)
                context.setLineCap(.round)
                context.move(to: startPt)
                context.addLine(to: endPt)
                context.strokePath()

                let dr = anchorDotR + outlineWidth * 0.8
                context.setFillColor(outlineColor.cgColor)
                context.fillEllipse(in: CGRect(x: startPt.x - dr, y: startPt.y - dr, width: dr * 2, height: dr * 2))
            } else {
                context.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
                context.setLineWidth(stemW + 1.4 * scale)
                context.setLineCap(.round)
                context.move(to: startPt)
                context.addLine(to: endPt)
                context.strokePath()
            }

            context.setStrokeColor(color.cgColor)
            context.setLineWidth(stemW)
            context.setLineCap(.round)
            context.move(to: startPt)
            context.addLine(to: endPt)
            context.strokePath()

            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(x: startPt.x - anchorDotR, y: startPt.y - anchorDotR, width: anchorDotR * 2, height: anchorDotR * 2))
        }

        // 3. 悬浮特写卡片柔和立体投影
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -6.0 * scale),
            blur: 18.0 * scale,
            color: NSColor.black.withAlphaComponent(0.42).cgColor
        )
        context.setFillColor(NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0).cgColor)
        context.addPath(lensPath)
        context.fillPath()
        context.restoreGState()

        // 4. 圆角卡片内按 zoom 高清铺满渲染所选 sourceRect 内容（严格对齐 0.0px）
        context.saveGState()
        context.addPath(lensPath)
        context.clip()
        context.setFillColor(NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0).cgColor)
        context.fill(layout.lensRect)
        context.translateBy(x: layout.lensRect.minX, y: layout.lensRect.minY)
        context.scaleBy(x: zoom, y: zoom)
        context.translateBy(x: -layout.sourceRect.minX, y: -layout.sourceRect.minY)
        context.interpolationQuality = .high
        context.draw(croppedImage, in: canvasRect)
        context.restoreGState()

        // 5. 内侧 0.75pt 光学玻璃微高光环 + 精致彩色外框（及可选外描边）
        let sheenInset = borderWidth * 0.5 + 0.7 * scale
        let sheenRect = layout.lensRect.insetBy(dx: sheenInset, dy: sheenInset)
        if sheenRect.width > 4, sheenRect.height > 4 {
            let sheenCR = max(0, layout.lensCornerRadius - sheenInset)
            let sheenPath = AnnotationPathBuilder.magnifierPath(in: sheenRect, cornerRadius: sheenCR, cornerRatio: layout.cornerRatio)
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.26).cgColor)
            context.setLineWidth(0.75 * scale)
            context.addPath(sheenPath)
            context.strokePath()
        }

        if let outlineColor {
            context.setStrokeColor(outlineColor.cgColor)
            context.setLineWidth(borderWidth + outlineWidth * 2.0)
            context.addPath(lensPath)
            context.strokePath()
        } else {
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
            context.setLineWidth(borderWidth + 1.2 * scale)
            context.addPath(lensPath)
            context.strokePath()
        }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(borderWidth)
        context.addPath(lensPath)
        context.strokePath()

        context.restoreGState()
    }
}
