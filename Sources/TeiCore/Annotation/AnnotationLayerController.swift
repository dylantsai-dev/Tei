import AppKit
import QuartzCore

/// 选区批注纯 GPU 图层渲染器：
/// - `containerLayer` 挂载在 `SelectionCanvasView.rootLayer` 的 `snapshotLayer` 与 `maskLayer` 之间，天然继承圆角/正圆镂空裁剪；
/// - `selectionOverlayLayer` 挂载在 `maskLayer` / 选区角标之上，确保贴近选区边缘的选中虚线框与控制手柄不被遮罩压暗；
/// - 矢量图元采用「外描边底图 + 主色顶图」双层 GPU 渲染，120Hz 拖动/缩放/改色/改描边均原地更新零位图重绘。
@MainActor
public final class AnnotationLayerController {
    private struct CommittedEntry {
        var item: AnnotationItem
        var layer: CALayer
        var renderedFontSize: CGFloat?
    }

    /// 矢量批注专用双层节点（底描边 + 顶主色），原地切换路径/颜色/外描边零图层重建。
    private final class VectorAnnotationLayer: CALayer {
        let outlineShape = CAShapeLayer()
        let mainShape = CAShapeLayer()

        init(bounds: CGRect, scaleFactor: CGFloat) {
            super.init()
            frame = bounds
            contentsScale = scaleFactor

            outlineShape.frame = bounds
            outlineShape.contentsScale = scaleFactor
            outlineShape.fillColor = nil
            outlineShape.lineCap = .round
            outlineShape.lineJoin = .round
            outlineShape.isHidden = true

            mainShape.frame = bounds
            mainShape.contentsScale = scaleFactor

            addSublayer(outlineShape)
            addSublayer(mainShape)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func updateFrames(_ bounds: CGRect) {
            frame = bounds
            outlineShape.frame = bounds
            mainShape.frame = bounds
        }
    }

    /// 荧光笔专用单层通透节点：整层统一 0.38 透明度，同笔自交回折绝无叠深接缝。
    private final class HighlighterAnnotationLayer: CAShapeLayer {
        init(bounds: CGRect, scaleFactor: CGFloat) {
            super.init()
            frame = bounds
            contentsScale = scaleFactor
            fillColor = nil
            lineCap = .round
            lineJoin = .round
            opacity = Float(AnnotationCompositor.highlighterOpacity)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    /// 可选区域放大镜专用 120Hz 纯 GPU 图层：
    /// 精致圆角取景框 + 边线引线 + 悬浮光学玻璃特写卡片（零拷贝缩放底图、预设 `shadowPath`、零位图分配）。
    private final class MagnifierAnnotationLayer: CALayer {
        let sourceFillShape = CAShapeLayer()
        let sourceOutlineShape = CAShapeLayer()
        let sourceBorderShape = CAShapeLayer()
        let pointerOutlineShape = CAShapeLayer()
        let pointerDotOutlineShape = CAShapeLayer()
        let pointerFillShape = CAShapeLayer()
        let pointerDotFillShape = CAShapeLayer()
        let lensShadowLayer = CAShapeLayer()
        let lensClipLayer = CALayer()
        let lensClipMaskLayer = CAShapeLayer()
        let magnifiedImageLayer = CALayer()
        let lensInnerSheenShape = CAShapeLayer()
        let lensBorderOutlineShape = CAShapeLayer()
        let lensBorderShape = CAShapeLayer()

        init(bounds: CGRect, snapshotImage: CGImage, scaleFactor: CGFloat) {
            super.init()
            frame = bounds
            contentsScale = scaleFactor

            for shape in [
                sourceFillShape,
                sourceOutlineShape,
                sourceBorderShape,
                pointerOutlineShape,
                pointerDotOutlineShape,
                pointerFillShape,
                pointerDotFillShape,
                lensInnerSheenShape,
                lensBorderOutlineShape,
                lensBorderShape,
            ] {
                shape.frame = bounds
                shape.contentsScale = scaleFactor
                shape.fillColor = nil
                shape.lineCap = .round
                shape.lineJoin = .round
            }

            lensShadowLayer.contentsScale = scaleFactor
            lensShadowLayer.fillColor = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0).cgColor
            lensShadowLayer.shadowColor = NSColor.black.cgColor
            lensShadowLayer.shadowOpacity = 0.42
            lensShadowLayer.shadowOffset = CGSize(width: 0, height: -6)
            lensShadowLayer.shadowRadius = 15

            lensClipLayer.contentsScale = scaleFactor
            lensClipLayer.backgroundColor = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0).cgColor
            lensClipLayer.masksToBounds = true
            lensClipMaskLayer.contentsScale = scaleFactor
            lensClipMaskLayer.fillColor = NSColor.black.cgColor
            lensClipLayer.mask = lensClipMaskLayer

            magnifiedImageLayer.contents = snapshotImage
            magnifiedImageLayer.contentsGravity = .resize
            magnifiedImageLayer.contentsScale = scaleFactor
            lensClipLayer.addSublayer(magnifiedImageLayer)

            lensInnerSheenShape.strokeColor = NSColor.white.withAlphaComponent(0.26).cgColor
            lensInnerSheenShape.lineWidth = 0.75

            addSublayer(sourceFillShape)
            addSublayer(sourceOutlineShape)
            addSublayer(sourceBorderShape)
            addSublayer(pointerOutlineShape)
            addSublayer(pointerDotOutlineShape)
            addSublayer(pointerFillShape)
            addSublayer(pointerDotFillShape)
            addSublayer(lensShadowLayer)
            addSublayer(lensClipLayer)
            addSublayer(lensInnerSheenShape)
            addSublayer(lensBorderOutlineShape)
            addSublayer(lensBorderShape)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func updateFrames(_ bounds: CGRect) {
            frame = bounds
            for shape in [
                sourceFillShape,
                sourceOutlineShape,
                sourceBorderShape,
                pointerOutlineShape,
                pointerDotOutlineShape,
                pointerFillShape,
                pointerDotFillShape,
                lensInnerSheenShape,
                lensBorderOutlineShape,
                lensBorderShape,
            ] {
                shape.frame = bounds
            }
        }

        func configure(
            sourceRect: CGRect,
            lensCenter: CGPoint,
            zoom: CGFloat,
            cornerRatio: CGFloat,
            color: AnnotationColor,
            strokeWidth: AnnotationStrokeWidth,
            outlineColor: AnnotationColor?,
            outlineWidth: AnnotationOutlineWidth,
            canvasBounds: CGRect
        ) {
            let layout = AnnotationPathBuilder.magnifierLayout(
                sourceRect: sourceRect,
                lensCenter: lensCenter,
                zoom: zoom,
                cornerRatio: cornerRatio
            )
            let borderW = strokeWidth.magnifierBorderPoints
            let sourceStrokeW = min(max(1.5, borderW * 0.72), 2.6)
            let stemW = min(max(1.5, borderW * 0.75), 2.8)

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
            let localLensPath = AnnotationPathBuilder.magnifierPath(
                in: CGRect(origin: .zero, size: layout.lensRect.size),
                cornerRadius: layout.lensCornerRadius,
                cornerRatio: layout.cornerRatio
            )

            // 1. 取景选框
            sourceFillShape.fillColor = color.nsColor.withAlphaComponent(0.07).cgColor
            sourceFillShape.path = srcPath

            if let outlineColor {
                sourceOutlineShape.strokeColor = outlineColor.cgColor
                sourceOutlineShape.lineWidth = sourceStrokeW + outlineWidth.points * 1.6
            } else {
                sourceOutlineShape.strokeColor = NSColor.black.withAlphaComponent(0.36).cgColor
                sourceOutlineShape.lineWidth = sourceStrokeW + 1.4
            }
            sourceOutlineShape.path = srcPath

            sourceBorderShape.strokeColor = color.cgColor
            sourceBorderShape.lineWidth = sourceStrokeW
            sourceBorderShape.path = srcPath

            // 2. 悬浮特写卡片 + 零拷贝 GPU 精准放大映射（圆形/真椭圆/圆角矩形统一由 CAShapeLayer 遮罩与阴影零瑕疵贴合）
            lensShadowLayer.frame = layout.lensRect
            lensShadowLayer.path = localLensPath
            lensShadowLayer.shadowPath = localLensPath

            lensClipLayer.frame = layout.lensRect
            lensClipMaskLayer.frame = CGRect(origin: .zero, size: layout.lensRect.size)
            lensClipMaskLayer.path = localLensPath
            magnifiedImageLayer.frame = CGRect(
                x: -layout.sourceRect.minX * zoom,
                y: -layout.sourceRect.minY * zoom,
                width: canvasBounds.width * zoom,
                height: canvasBounds.height * zoom
            )

            let sheenInset = borderW * 0.5 + 0.7
            let sheenRect = layout.lensRect.insetBy(dx: sheenInset, dy: sheenInset)
            if sheenRect.width > 4, sheenRect.height > 4 {
                let sheenCR = max(0, layout.lensCornerRadius - sheenInset)
                lensInnerSheenShape.isHidden = false
                lensInnerSheenShape.path = AnnotationPathBuilder.magnifierPath(
                    in: sheenRect,
                    cornerRadius: sheenCR,
                    cornerRatio: layout.cornerRatio
                )
            } else {
                lensInnerSheenShape.isHidden = true
                lensInnerSheenShape.path = nil
            }

            if let outlineColor {
                lensBorderOutlineShape.isHidden = false
                lensBorderOutlineShape.strokeColor = outlineColor.cgColor
                lensBorderOutlineShape.lineWidth = borderW + outlineWidth.points * 2.0
                lensBorderOutlineShape.path = lensPath
            } else {
                lensBorderOutlineShape.isHidden = false
                lensBorderOutlineShape.strokeColor = NSColor.black.withAlphaComponent(0.32).cgColor
                lensBorderOutlineShape.lineWidth = borderW + 1.2
                lensBorderOutlineShape.path = lensPath
            }

            lensBorderShape.strokeColor = color.cgColor
            lensBorderShape.lineWidth = borderW
            lensBorderShape.path = lensPath

            // 3. 精致边线引线与锚点微圆
            if let startPt = layout.connectorStart, let endPt = layout.connectorEnd {
                let dotR = max(2.6, stemW * 1.3)
                let stemPath = CGMutablePath()
                stemPath.move(to: startPt)
                stemPath.addLine(to: endPt)
                let dotPath = CGPath(
                    ellipseIn: CGRect(x: startPt.x - dotR, y: startPt.y - dotR, width: dotR * 2, height: dotR * 2),
                    transform: nil
                )

                if let outlineColor {
                    let dr = dotR + outlineWidth.points * 0.8
                    pointerOutlineShape.isHidden = false
                    pointerOutlineShape.strokeColor = outlineColor.cgColor
                    pointerOutlineShape.lineWidth = stemW + outlineWidth.points * 1.6
                    pointerOutlineShape.path = stemPath

                    pointerDotOutlineShape.isHidden = false
                    pointerDotOutlineShape.fillColor = outlineColor.cgColor
                    pointerDotOutlineShape.path = CGPath(
                        ellipseIn: CGRect(x: startPt.x - dr, y: startPt.y - dr, width: dr * 2, height: dr * 2),
                        transform: nil
                    )
                } else {
                    pointerOutlineShape.isHidden = false
                    pointerOutlineShape.strokeColor = NSColor.black.withAlphaComponent(0.32).cgColor
                    pointerOutlineShape.lineWidth = stemW + 1.4
                    pointerOutlineShape.path = stemPath

                    let dr = dotR + 0.7
                    pointerDotOutlineShape.isHidden = false
                    pointerDotOutlineShape.fillColor = NSColor.black.withAlphaComponent(0.32).cgColor
                    pointerDotOutlineShape.path = CGPath(
                        ellipseIn: CGRect(x: startPt.x - dr, y: startPt.y - dr, width: dr * 2, height: dr * 2),
                        transform: nil
                    )
                }

                pointerFillShape.isHidden = false
                pointerFillShape.strokeColor = color.cgColor
                pointerFillShape.lineWidth = stemW
                pointerFillShape.path = stemPath

                pointerDotFillShape.isHidden = false
                pointerDotFillShape.fillColor = color.cgColor
                pointerDotFillShape.path = dotPath
            } else {
                pointerOutlineShape.isHidden = true
                pointerOutlineShape.path = nil
                pointerDotOutlineShape.isHidden = true
                pointerDotOutlineShape.path = nil
                pointerFillShape.isHidden = true
                pointerFillShape.path = nil
                pointerDotFillShape.isHidden = true
                pointerDotFillShape.path = nil
            }
        }
    }

    public let containerLayer = CALayer()
    public let selectionOverlayLayer = CALayer()

    private let snapshotImage: CGImage
    private let scaleFactor: CGFloat

    private let committedLayer = CALayer()
    private let draftOutlineLayer = CAShapeLayer()
    private let draftVectorLayer = CAShapeLayer()
    private let draftHighlighterLayer = CAShapeLayer()
    private let draftCounterLayer = CALayer()
    private let draftMagnifierLayer: MagnifierAnnotationLayer
    private let draftSheenLayer = CAShapeLayer()
    private let penTipHaloLayer = CAShapeLayer()
    private let draftMosaicLayer = CALayer()
    private let draftMosaicMaskLayer = CAShapeLayer()

    private let multiSelectionOutlinesLayer = CAShapeLayer()
    private let marqueeLayer = CAShapeLayer()
    private let selectionBoxContrastLayer = CAShapeLayer()
    private let selectionBoxLayer = CAShapeLayer()
    private let rotateOrbitTrackLayer = CAShapeLayer()
    private let rotateAnchorRingLayer = CAShapeLayer()
    private let selectionStemContrastLayer = CAShapeLayer()
    private let selectionStemLayer = CAShapeLayer()
    private let selectionHandlesContrastLayer = CAShapeLayer()
    private let selectionHandlesLayer = CAShapeLayer()
    private let rotateHandleAccentLayer = CAShapeLayer()

    private var committedEntries: [UUID: CommittedEntry] = [:]
    private var committedOrder: [UUID] = []
    private var mosaicImageCache: [Int: CGImage] = [:]
    private var currentBounds: CGRect = .zero

    /// 正在用行内文本框原位编辑某条已有文字时，暂时隐藏其已提交位图层避免重影。
    public var hiddenEditingID: UUID? {
        didSet {
            guard hiddenEditingID != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let oldValue, let entry = committedEntries[oldValue] {
                entry.layer.isHidden = false
            }
            if let hiddenEditingID, let entry = committedEntries[hiddenEditingID] {
                entry.layer.isHidden = true
            }
            CATransaction.commit()
        }
    }

    public init(snapshotImage: CGImage, scaleFactor: CGFloat) {
        self.snapshotImage = snapshotImage
        self.scaleFactor = max(1.0, scaleFactor)
        self.draftMagnifierLayer = MagnifierAnnotationLayer(
            bounds: .zero,
            snapshotImage: snapshotImage,
            scaleFactor: max(1.0, scaleFactor)
        )
        self.draftMagnifierLayer.isHidden = true

        containerLayer.contentsScale = self.scaleFactor
        committedLayer.contentsScale = self.scaleFactor
        selectionOverlayLayer.contentsScale = self.scaleFactor

        draftOutlineLayer.contentsScale = self.scaleFactor
        draftOutlineLayer.fillColor = nil
        draftOutlineLayer.lineCap = .round
        draftOutlineLayer.lineJoin = .round
        draftOutlineLayer.isHidden = true

        draftVectorLayer.contentsScale = self.scaleFactor
        draftVectorLayer.isHidden = true

        draftHighlighterLayer.contentsScale = self.scaleFactor
        draftHighlighterLayer.fillColor = nil
        draftHighlighterLayer.lineCap = .round
        draftHighlighterLayer.lineJoin = .round
        draftHighlighterLayer.opacity = Float(AnnotationCompositor.highlighterOpacity)
        draftHighlighterLayer.isHidden = true

        draftCounterLayer.contentsScale = self.scaleFactor
        draftCounterLayer.isHidden = true

        // 书写中极轻量 GPU 液态高光脊线（零位图内存开销，抬笔即干收起）
        draftSheenLayer.contentsScale = self.scaleFactor
        draftSheenLayer.fillColor = nil
        draftSheenLayer.strokeColor = NSColor.white.withAlphaComponent(0.30).cgColor
        draftSheenLayer.lineCap = .round
        draftSheenLayer.lineJoin = .round
        draftSheenLayer.isHidden = true

        // 书写笔尖处的轻盈玻璃水滴光环（纯预分配 CAShapeLayer，零 NSGlassEffectView 负担）
        penTipHaloLayer.contentsScale = self.scaleFactor
        penTipHaloLayer.lineWidth = 1.15
        penTipHaloLayer.strokeColor = NSColor.white.withAlphaComponent(0.82).cgColor
        penTipHaloLayer.isHidden = true

        draftMosaicLayer.contentsGravity = .resize
        draftMosaicLayer.contentsScale = self.scaleFactor
        draftMosaicLayer.isHidden = true

        draftMosaicMaskLayer.fillColor = nil
        draftMosaicMaskLayer.strokeColor = NSColor.white.cgColor
        draftMosaicMaskLayer.lineCap = .round
        draftMosaicMaskLayer.lineJoin = .round
        draftMosaicMaskLayer.contentsScale = self.scaleFactor
        draftMosaicLayer.mask = draftMosaicMaskLayer

        // 多选个体高亮与 120Hz 蓝透拉框（纯 GPU CAShapeLayer，零位图分配）
        multiSelectionOutlinesLayer.contentsScale = self.scaleFactor
        multiSelectionOutlinesLayer.fillColor = nil
        multiSelectionOutlinesLayer.strokeColor = NSColor(srgbRed: 0.16, green: 0.60, blue: 1.0, alpha: 0.84).cgColor
        multiSelectionOutlinesLayer.lineWidth = 1.35
        multiSelectionOutlinesLayer.lineCap = .round
        multiSelectionOutlinesLayer.lineJoin = .round
        multiSelectionOutlinesLayer.isHidden = true

        marqueeLayer.contentsScale = self.scaleFactor
        marqueeLayer.fillColor = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.14).cgColor
        marqueeLayer.strokeColor = NSColor(srgbRed: 0.22, green: 0.62, blue: 1.0, alpha: 0.92).cgColor
        marqueeLayer.lineWidth = 1.0
        marqueeLayer.isHidden = true

        // 选中态纯 GPU 虚线框与高对比度圆形控制手柄
        selectionBoxContrastLayer.contentsScale = self.scaleFactor
        selectionBoxContrastLayer.fillColor = nil
        selectionBoxContrastLayer.strokeColor = NSColor.black.withAlphaComponent(0.48).cgColor
        selectionBoxContrastLayer.lineWidth = 2.6
        selectionBoxContrastLayer.lineDashPattern = [5, 4]
        selectionBoxContrastLayer.lineCap = .round
        selectionBoxContrastLayer.isHidden = true

        selectionBoxLayer.contentsScale = self.scaleFactor
        selectionBoxLayer.fillColor = nil
        selectionBoxLayer.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
        selectionBoxLayer.lineWidth = 1.25
        selectionBoxLayer.lineDashPattern = [5, 4]
        selectionBoxLayer.lineCap = .round
        selectionBoxLayer.isHidden = true

        selectionStemContrastLayer.contentsScale = self.scaleFactor
        selectionStemContrastLayer.fillColor = nil
        selectionStemContrastLayer.strokeColor = NSColor.black.withAlphaComponent(0.46).cgColor
        selectionStemContrastLayer.lineWidth = 2.6
        selectionStemContrastLayer.lineCap = .round
        selectionStemContrastLayer.isHidden = true

        selectionStemLayer.contentsScale = self.scaleFactor
        selectionStemLayer.fillColor = nil
        selectionStemLayer.strokeColor = NSColor.white.withAlphaComponent(0.94).cgColor
        selectionStemLayer.lineWidth = 1.3
        selectionStemLayer.lineCap = .round
        selectionStemLayer.isHidden = true

        selectionHandlesContrastLayer.contentsScale = self.scaleFactor
        selectionHandlesContrastLayer.fillColor = nil
        selectionHandlesContrastLayer.strokeColor = NSColor.black.withAlphaComponent(0.45).cgColor
        selectionHandlesContrastLayer.lineWidth = 3.0
        selectionHandlesContrastLayer.isHidden = true

        selectionHandlesLayer.contentsScale = self.scaleFactor
        selectionHandlesLayer.fillColor = NSColor.white.cgColor
        selectionHandlesLayer.strokeColor = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.96).cgColor
        selectionHandlesLayer.lineWidth = 1.6
        selectionHandlesLayer.isHidden = true

        rotateHandleAccentLayer.contentsScale = self.scaleFactor
        rotateHandleAccentLayer.fillColor = nil
        rotateHandleAccentLayer.strokeColor = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.96).cgColor
        rotateHandleAccentLayer.lineWidth = 1.35
        rotateHandleAccentLayer.lineCap = .round
        rotateHandleAccentLayer.isHidden = true

        // 滚轮锁轴旋转时的极轻量轨道牵引弧与光标锁点环（纯 GPU 路径，零额外内存）
        rotateOrbitTrackLayer.contentsScale = self.scaleFactor
        rotateOrbitTrackLayer.fillColor = nil
        rotateOrbitTrackLayer.strokeColor = NSColor(srgbRed: 0.28, green: 0.72, blue: 1.0, alpha: 0.78).cgColor
        rotateOrbitTrackLayer.lineWidth = 1.3
        rotateOrbitTrackLayer.lineDashPattern = [3.5, 3.5]
        rotateOrbitTrackLayer.lineCap = .round
        rotateOrbitTrackLayer.isHidden = true

        rotateAnchorRingLayer.contentsScale = self.scaleFactor
        rotateAnchorRingLayer.fillColor = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.22).cgColor
        rotateAnchorRingLayer.strokeColor = NSColor(srgbRed: 0.35, green: 0.78, blue: 1.0, alpha: 0.94).cgColor
        rotateAnchorRingLayer.lineWidth = 1.35
        rotateAnchorRingLayer.isHidden = true

        containerLayer.addSublayer(committedLayer)
        containerLayer.addSublayer(draftMosaicLayer)
        containerLayer.addSublayer(draftHighlighterLayer)
        containerLayer.addSublayer(draftOutlineLayer)
        containerLayer.addSublayer(draftVectorLayer)
        containerLayer.addSublayer(draftCounterLayer)
        containerLayer.addSublayer(draftMagnifierLayer)
        containerLayer.addSublayer(draftSheenLayer)
        containerLayer.addSublayer(penTipHaloLayer)

        selectionOverlayLayer.addSublayer(multiSelectionOutlinesLayer)
        selectionOverlayLayer.addSublayer(selectionBoxContrastLayer)
        selectionOverlayLayer.addSublayer(selectionBoxLayer)
        selectionOverlayLayer.addSublayer(rotateOrbitTrackLayer)
        selectionOverlayLayer.addSublayer(rotateAnchorRingLayer)
        selectionOverlayLayer.addSublayer(selectionStemContrastLayer)
        selectionOverlayLayer.addSublayer(selectionStemLayer)
        selectionOverlayLayer.addSublayer(selectionHandlesContrastLayer)
        selectionOverlayLayer.addSublayer(selectionHandlesLayer)
        selectionOverlayLayer.addSublayer(rotateHandleAccentLayer)
        selectionOverlayLayer.addSublayer(marqueeLayer)
    }

    public func updateBounds(_ bounds: CGRect) {
        guard currentBounds != bounds else { return }
        currentBounds = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.frame = bounds
        committedLayer.frame = bounds
        draftOutlineLayer.frame = bounds
        draftVectorLayer.frame = bounds
        draftHighlighterLayer.frame = bounds
        draftMagnifierLayer.updateFrames(bounds)
        draftSheenLayer.frame = bounds
        penTipHaloLayer.frame = bounds
        draftMosaicLayer.frame = bounds
        draftMosaicMaskLayer.frame = bounds
        selectionOverlayLayer.frame = bounds
        multiSelectionOutlinesLayer.frame = bounds
        marqueeLayer.frame = bounds
        selectionBoxContrastLayer.frame = bounds
        selectionBoxLayer.frame = bounds
        rotateOrbitTrackLayer.frame = bounds
        rotateAnchorRingLayer.frame = bounds
        selectionStemContrastLayer.frame = bounds
        selectionStemLayer.frame = bounds
        selectionHandlesContrastLayer.frame = bounds
        selectionHandlesLayer.frame = bounds
        rotateHandleAccentLayer.frame = bounds
        for entry in committedEntries.values {
            if let vectorLayer = entry.layer as? VectorAnnotationLayer {
                vectorLayer.updateFrames(bounds)
            } else if let magLayer = entry.layer as? MagnifierAnnotationLayer {
                magLayer.updateFrames(bounds)
            } else if entry.layer.mask != nil || entry.layer is CAShapeLayer {
                entry.layer.frame = bounds
                entry.layer.mask?.frame = bounds
            }
        }
        CATransaction.commit()
    }

    /// 按 UUID 差分同步已提交图元列表：
    /// - 未变动的图元 O(1) 跳过；
    /// - 移动/缩放/改色/改描边的单个图元原地更新图层（文字平移/旋转及滚轮缩放过渡期内均走纯 GPU 矩阵零位图重建）；
    /// - 撤销/重做/删除时严格保持图层叠放顺序一致。
    public func syncCommitted(items: [AnnotationItem], deferTextRasterizeID: UUID? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        hideDraftLayers()

        let nextIDs = Set(items.map(\.id))
        var removedAny = false
        for existingID in Array(committedEntries.keys) where !nextIDs.contains(existingID) {
            committedEntries[existingID]?.layer.removeFromSuperlayer()
            committedEntries.removeValue(forKey: existingID)
            removedAny = true
        }

        var replacedLayer = false
        for item in items {
            if var existing = committedEntries[item.id] {
                if existing.item != item {
                    let allowDeferredTextScale = (deferTextRasterizeID == item.id)
                    if updateExistingLayer(
                        existing.layer,
                        from: existing.item,
                        to: item,
                        renderedFontSize: existing.renderedFontSize,
                        allowDeferredTextScale: allowDeferredTextScale
                    ) {
                        existing.item = item
                        committedEntries[item.id] = existing
                    } else {
                        let replacement = makeLayer(for: item)
                        replacement.isHidden = (item.id == hiddenEditingID)
                        committedLayer.replaceSublayer(existing.layer, with: replacement)
                        existing.item = item
                        existing.layer = replacement
                        existing.renderedFontSize = item.isText ? item.strokeWidth.fontSizePoints : nil
                        committedEntries[item.id] = existing
                        replacedLayer = true
                    }
                }
                existing.layer.isHidden = (item.id == hiddenEditingID)
            } else {
                let layer = makeLayer(for: item)
                layer.isHidden = (item.id == hiddenEditingID)
                committedLayer.addSublayer(layer)
                let fontSize = item.isText ? item.strokeWidth.fontSizePoints : nil
                committedEntries[item.id] = CommittedEntry(item: item, layer: layer, renderedFontSize: fontSize)
            }
        }

        let nextOrder = items.map(\.id)
        if nextOrder != committedOrder || removedAny || replacedLayer {
            let isPureAppend = !removedAny && !replacedLayer
                && nextOrder.count == committedOrder.count + 1
                && nextOrder.dropLast().elementsEqual(committedOrder)
            if !isPureAppend {
                committedLayer.sublayers = nextOrder.compactMap { committedEntries[$0]?.layer }
            }
            committedOrder = nextOrder
        }

        CATransaction.commit()
    }

    /// 120Hz 实时应用选中文字的纯 GPU 缩放矩阵（零位图分配，与旋转无缝叠加）。
    public func applyLiveTextVisualScale(id: UUID, visualFontSize: CGFloat, item: AnnotationItem) {
        guard item.isText, let entry = committedEntries[id] else { return }
        let baseFontSize = max(1.0, entry.renderedFontSize ?? item.strokeWidth.fontSizePoints)
        let gpuScale = max(0.25, visualFontSize / baseFontSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rot = CATransform3DMakeRotation(item.rotation, 0, 0, 1)
        entry.layer.transform = CATransform3DScale(rot, gpuScale, gpuScale, 1.0)
        CATransaction.commit()
    }

    /// 120Hz 文字缩放弹簧收敛后，按精确目标字号一次性重绘 2x Retina 清晰位图（零像素跳动）。
    public func finalizeLiveTextScale(id: UUID, items: [AnnotationItem]) {
        guard var existing = committedEntries[id],
              let item = items.first(where: { $0.id == id }),
              item.isText else {
            return
        }
        let targetFontSize = item.strokeWidth.fontSizePoints
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let rendered = existing.renderedFontSize, abs(rendered - targetFontSize) <= 0.01 {
            existing.layer.transform = CATransform3DMakeRotation(item.rotation, 0, 0, 1)
            existing.item = item
            committedEntries[id] = existing
        } else {
            let replacement = makeLayer(for: item)
            replacement.isHidden = (item.id == hiddenEditingID)
            committedLayer.replaceSublayer(existing.layer, with: replacement)
            existing.item = item
            existing.layer = replacement
            existing.renderedFontSize = targetFontSize
            committedEntries[id] = existing
        }
        CATransaction.commit()
    }

    /// 更新当前选中图元（单选 / 多选编组 / 拉框实时预览）的纯 GPU 矢量叠加层。
    public func updateSelectionOverlay(
        selectedItem: AnnotationItem?,
        isRotateHandleActive: Bool = false,
        wheelRotateAnchor: CGPoint? = nil,
        visualScale: CGFloat = 1.0
    ) {
        updateSelectionOverlay(
            selectedItems: selectedItem.map { [$0] } ?? [],
            marqueeRect: nil,
            isRotateHandleActive: isRotateHandleActive,
            wheelRotateAnchor: wheelRotateAnchor,
            visualScale: visualScale
        )
    }

    /// 支持单选、多选编组与 120Hz 蓝透拉框预览的统一选区叠加更新。
    public func updateSelectionOverlay(
        selectedItems: [AnnotationItem],
        marqueeRect: CGRect? = nil,
        isRotateHandleActive: Bool = false,
        wheelRotateAnchor: CGPoint? = nil,
        visualScale: CGFloat = 1.0
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let visibleItems = selectedItems.filter { $0.id != hiddenEditingID }
        let activeMarquee: CGRect?
        if let raw = marqueeRect?.standardized, raw.width >= 1.0 || raw.height >= 1.0 {
            activeMarquee = raw
        } else {
            activeMarquee = nil
        }

        if let mRect = activeMarquee {
            let cr = min(3.0, min(mRect.width, mRect.height) * 0.25)
            marqueeLayer.isHidden = false
            marqueeLayer.path = cr > 0.3
                ? CGPath(roundedRect: mRect, cornerWidth: cr, cornerHeight: cr, transform: nil)
                : CGPath(rect: mRect, transform: nil)
        } else {
            marqueeLayer.isHidden = true
            marqueeLayer.path = nil
        }

        guard !visibleItems.isEmpty else {
            hideSelectionDetailLayers()
            CATransaction.commit()
            return
        }

        // 多选态或拉框拖拽中：逐个绘制蓝色实时高亮轮廓，并在松手后呈现整洁的成组虚线外框
        if visibleItems.count > 1 || activeMarquee != nil {
            hideSingleSelectionHandleLayers()

            let outlines = CGMutablePath()
            for item in visibleItems {
                appendHighlightOutline(for: item, into: outlines)
            }
            multiSelectionOutlinesLayer.isHidden = outlines.isEmpty
            multiSelectionOutlinesLayer.path = outlines.isEmpty ? nil : outlines

            if visibleItems.count > 1 && activeMarquee == nil {
                let groupBox = AnnotationHitTester.groupBoundingBox(of: visibleItems)
                if !groupBox.isEmpty {
                    let padded = groupBox.insetBy(dx: -5.0, dy: -5.0)
                    let cr = min(6.0, min(padded.width, padded.height) * 0.2)
                    let groupPath = CGPath(roundedRect: padded, cornerWidth: cr, cornerHeight: cr, transform: nil)
                    selectionBoxContrastLayer.isHidden = false
                    selectionBoxContrastLayer.path = groupPath
                    selectionBoxLayer.isHidden = false
                    selectionBoxLayer.path = groupPath
                } else {
                    selectionBoxContrastLayer.isHidden = true
                    selectionBoxContrastLayer.path = nil
                    selectionBoxLayer.isHidden = true
                    selectionBoxLayer.path = nil
                }
            } else {
                selectionBoxContrastLayer.isHidden = true
                selectionBoxContrastLayer.path = nil
                selectionBoxLayer.isHidden = true
                selectionBoxLayer.path = nil
            }

            CATransaction.commit()
            return
        }

        // 单选态：隐藏多选轮廓，呈现完整单图元虚线框、控制柄与 360° 旋转柄
        multiSelectionOutlinesLayer.isHidden = true
        multiSelectionOutlinesLayer.path = nil
        let item = visibleItems[0]

        let effectiveScale: CGFloat = (item.isText && abs(visualScale - 1.0) > 0.002) ? max(0.25, visualScale) : 1.0
        let pivot = AnnotationHitTester.rotationPivot(of: item)
        var rot = AnnotationHitTester.rotationTransform(for: item)

        let scaledLocalGuide: CGRect?
        if let baseGuide = AnnotationHitTester.localSelectionGuideRect(for: item) {
            if abs(effectiveScale - 1.0) > 0.002 {
                let w = baseGuide.width * effectiveScale
                let h = baseGuide.height * effectiveScale
                scaledLocalGuide = CGRect(
                    x: pivot.x + (baseGuide.midX - pivot.x) * effectiveScale - w * 0.5,
                    y: pivot.y + (baseGuide.midY - pivot.y) * effectiveScale - h * 0.5,
                    width: w,
                    height: h
                )
            } else {
                scaledLocalGuide = baseGuide
            }
        } else {
            scaledLocalGuide = nil
        }

        let guidePath: CGPath?
        switch item.kind {
        case .arrow(let start, let end, _, _, _, _):
            let spine = CGMutablePath()
            spine.move(to: start.applying(rot))
            spine.addLine(to: end.applying(rot))
            guidePath = spine

        case .rectangle, .ellipse:
            if let localRect = scaledLocalGuide {
                let raw = CGPath(rect: localRect, transform: nil)
                guidePath = abs(item.rotation) > 1e-5 ? raw.copy(using: &rot) : raw
            } else {
                guidePath = nil
            }

        case .brush, .highlighter, .mosaic, .text, .counter:
            if let padded = scaledLocalGuide {
                let corner = min(5.0, min(padded.width, padded.height) * 0.25)
                let raw = CGPath(roundedRect: padded, cornerWidth: corner, cornerHeight: corner, transform: nil)
                guidePath = abs(item.rotation) > 1e-5 ? raw.copy(using: &rot) : raw
            } else {
                guidePath = nil
            }

        case .magnifier:
            // 取景框与特写卡片本身已有精致外框，选中态只显示轻巧四角手柄，不再套丑陋的冗余虚线框
            guidePath = nil
        }

        if let guidePath {
            selectionBoxContrastLayer.isHidden = false
            selectionBoxContrastLayer.path = guidePath
            selectionBoxLayer.isHidden = false
            selectionBoxLayer.path = guidePath
        } else {
            selectionBoxContrastLayer.isHidden = true
            selectionBoxContrastLayer.path = nil
            selectionBoxLayer.isHidden = true
            selectionBoxLayer.path = nil
        }

        // 顶部旋转连接短杆（文字缩放动画时随边框同步丝滑伸缩，连杆本身保持清晰 22pt 长度）
        let stemEndpoints: (anchor: CGPoint, handle: CGPoint)?
        if let guide = scaledLocalGuide, !guide.isEmpty {
            let localAnchor = CGPoint(x: guide.midX, y: guide.maxY)
            let localHandle = CGPoint(x: guide.midX, y: guide.maxY + AnnotationHitTester.rotateHandleStemLength)
            stemEndpoints = (localAnchor.applying(rot), localHandle.applying(rot))
        } else {
            stemEndpoints = AnnotationHitTester.rotateStemEndpoints(for: item)
        }

        if let stem = stemEndpoints {
            let stemPath = CGMutablePath()
            stemPath.move(to: stem.anchor)
            stemPath.addLine(to: stem.handle)
            selectionStemContrastLayer.isHidden = false
            selectionStemContrastLayer.path = stemPath
            selectionStemLayer.isHidden = false
            selectionStemLayer.path = stemPath
        } else {
            selectionStemContrastLayer.isHidden = true
            selectionStemContrastLayer.path = nil
            selectionStemLayer.isHidden = true
            selectionStemLayer.path = nil
        }

        // 滚轮锁轴旋转时：在静止光标锁点与公转中的小天线之间绘制柔和蓝色轨道弧与光标锚环，消除脱靶疑虑
        if let anchor = wheelRotateAnchor, let stem = stemEndpoints {
            let orbitRadius = hypot(stem.handle.x - pivot.x, stem.handle.y - pivot.y)
            let anchorAngle = atan2(anchor.y - pivot.y, anchor.x - pivot.x)
            let handleAngle = atan2(stem.handle.y - pivot.y, stem.handle.x - pivot.x)
            var deltaAngle = handleAngle - anchorAngle
            while deltaAngle > .pi { deltaAngle -= 2.0 * .pi }
            while deltaAngle < -.pi { deltaAngle += 2.0 * .pi }

            if orbitRadius >= 12.0 && abs(deltaAngle) > 0.03 {
                let orbitPath = CGMutablePath()
                orbitPath.addArc(
                    center: pivot,
                    radius: orbitRadius,
                    startAngle: anchorAngle,
                    endAngle: anchorAngle + deltaAngle,
                    clockwise: deltaAngle < 0
                )
                rotateOrbitTrackLayer.isHidden = false
                rotateOrbitTrackLayer.path = orbitPath
            } else {
                rotateOrbitTrackLayer.isHidden = true
                rotateOrbitTrackLayer.path = nil
            }

            let ringRadius: CGFloat = 4.6
            let ringRect = CGRect(
                x: anchor.x - ringRadius,
                y: anchor.y - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            )
            rotateAnchorRingLayer.isHidden = false
            rotateAnchorRingLayer.path = CGPath(ellipseIn: ringRect, transform: nil)
        } else {
            rotateOrbitTrackLayer.isHidden = true
            rotateOrbitTrackLayer.path = nil
            rotateAnchorRingLayer.isHidden = true
            rotateAnchorRingLayer.path = nil
        }

        var handles = AnnotationHitTester.controlHandles(for: item)
        if let stem = stemEndpoints, let rotIdx = handles.firstIndex(where: { $0.handle == .rotate }) {
            handles[rotIdx] = (.rotate, stem.handle)
        }
        if handles.isEmpty {
            selectionHandlesContrastLayer.isHidden = true
            selectionHandlesContrastLayer.path = nil
            selectionHandlesLayer.isHidden = true
            selectionHandlesLayer.path = nil
            rotateHandleAccentLayer.isHidden = true
            rotateHandleAccentLayer.path = nil
        } else {
            let handlesPath = CGMutablePath()
            var rotateCenter: CGPoint?
            for entry in handles {
                let radius: CGFloat
                switch entry.handle {
                case .rotate:
                    radius = isRotateHandleActive ? 7.4 : 6.2
                case .magnifierSourceTopLeft, .magnifierSourceTopRight, .magnifierSourceBottomRight, .magnifierSourceBottomLeft:
                    radius = 3.5
                default:
                    radius = item.isMagnifier ? 3.8 : 4.5
                }
                if entry.handle == .rotate {
                    rotateCenter = entry.point
                }
                let rect = CGRect(
                    x: entry.point.x - radius,
                    y: entry.point.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                handlesPath.addEllipse(in: rect)
            }
            selectionHandlesContrastLayer.isHidden = false
            selectionHandlesContrastLayer.path = handlesPath
            selectionHandlesLayer.isHidden = false
            selectionHandlesLayer.path = handlesPath

            // 在旋转柄白色圆钮内部绘制简洁的 260° 蓝色旋转弧标志，悬停/滚轮旋转时微微放大提亮
            if let rc = rotateCenter {
                let glyph = CGMutablePath()
                let baseStart = item.rotation + .pi * 0.2
                glyph.addArc(
                    center: rc,
                    radius: isRotateHandleActive ? 3.7 : 3.1,
                    startAngle: baseStart,
                    endAngle: baseStart + .pi * 1.45,
                    clockwise: false
                )
                rotateHandleAccentLayer.isHidden = false
                rotateHandleAccentLayer.lineWidth = isRotateHandleActive ? 1.7 : 1.35
                rotateHandleAccentLayer.strokeColor = isRotateHandleActive
                    ? NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1.0).cgColor
                    : NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.96).cgColor
                rotateHandleAccentLayer.path = glyph
            } else {
                rotateHandleAccentLayer.isHidden = true
                rotateHandleAccentLayer.path = nil
            }
        }

        CATransaction.commit()
    }

    /// 实时更新绘制中的单条批注（纯 GPU 路径更新，无位图重绘，同步支持外描边实时预览）。
    public func updateDraft(_ draft: AnnotationItem?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        guard let draft else {
            hideDraftLayers()
            CATransaction.commit()
            return
        }

        draftMagnifierLayer.isHidden = true

        switch draft.kind {
        case .mosaic(let points, let width):
            draftHighlighterLayer.isHidden = true
            draftCounterLayer.isHidden = true
            draftOutlineLayer.isHidden = true
            draftVectorLayer.isHidden = true
            draftSheenLayer.isHidden = true
            penTipHaloLayer.isHidden = true
            guard !points.isEmpty, let pixelated = pixelatedSnapshot(for: width) else {
                draftMosaicLayer.isHidden = true
                break
            }
            draftMosaicLayer.contents = pixelated
            draftMosaicLayer.isHidden = false
            draftMosaicMaskLayer.lineWidth = width.mosaicBrushPoints
            draftMosaicMaskLayer.path = AnnotationPathBuilder.smoothStrokePath(points: points)

        case .highlighter(let points, let color, let width, let opacity):
            draftMosaicLayer.isHidden = true
            draftOutlineLayer.isHidden = true
            draftVectorLayer.isHidden = true
            draftCounterLayer.isHidden = true
            draftSheenLayer.isHidden = true
            penTipHaloLayer.isHidden = true
            guard !points.isEmpty else {
                draftHighlighterLayer.isHidden = true
                break
            }
            draftHighlighterLayer.isHidden = false
            draftHighlighterLayer.strokeColor = color.cgColor
            draftHighlighterLayer.lineWidth = width.highlighterPoints
            draftHighlighterLayer.opacity = Float(opacity.alpha)
            draftHighlighterLayer.path = AnnotationPathBuilder.highlighterPath(points: points)

        case .brush(let samples, let color, let width, let outlineColor, let outlineWidth):
            draftMosaicLayer.isHidden = true
            draftHighlighterLayer.isHidden = true
            draftCounterLayer.isHidden = true
            let path = AnnotationPathBuilder.fountainPenPath(samples: samples, baseWidth: width.strokePoints)
            applyVectorStyling(
                outlineShape: draftOutlineLayer,
                mainShape: draftVectorLayer,
                path: path,
                isFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            draftVectorLayer.isHidden = false

            // 湿墨液态高光脊线 + 笔尖玻璃水滴微环（纯 GPU 路径，零额外内存）
            if samples.count >= 2 && width.strokePoints >= 2.5 {
                let spinePoints = AnnotationPathBuilder.stabilizedPoints(from: samples)
                var sheenShift = CGAffineTransform(translationX: 0, y: 0.45)
                let centerPath = AnnotationPathBuilder.smoothStrokePath(points: spinePoints)
                draftSheenLayer.isHidden = false
                draftSheenLayer.lineWidth = max(0.75, width.strokePoints * 0.20)
                draftSheenLayer.path = centerPath.copy(using: &sheenShift) ?? centerPath
            } else {
                draftSheenLayer.isHidden = true
            }

            if let tip = samples.last?.point {
                let haloDiameter = max(9.0, width.strokePoints * 1.45)
                let haloRect = CGRect(
                    x: tip.x - haloDiameter * 0.5,
                    y: tip.y - haloDiameter * 0.5,
                    width: haloDiameter,
                    height: haloDiameter
                )
                penTipHaloLayer.isHidden = false
                penTipHaloLayer.fillColor = color.nsColor.withAlphaComponent(0.16).cgColor
                penTipHaloLayer.path = CGPath(ellipseIn: haloRect, transform: nil)
            } else {
                penTipHaloLayer.isHidden = true
            }

        case .arrow(let start, let end, let color, let width, let outlineColor, let outlineWidth):
            draftMosaicLayer.isHidden = true
            draftHighlighterLayer.isHidden = true
            draftCounterLayer.isHidden = true
            draftSheenLayer.isHidden = true
            penTipHaloLayer.isHidden = true
            let path = AnnotationPathBuilder.filledArrowPath(from: start, to: end, strokeWidth: width.strokePoints)
            applyVectorStyling(
                outlineShape: draftOutlineLayer,
                mainShape: draftVectorLayer,
                path: path,
                isFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            draftVectorLayer.isHidden = false

        case .rectangle(let rect, let color, let width, let outlineColor, let outlineWidth, let isFilled):
            draftMosaicLayer.isHidden = true
            draftHighlighterLayer.isHidden = true
            draftCounterLayer.isHidden = true
            draftSheenLayer.isHidden = true
            penTipHaloLayer.isHidden = true
            let path = AnnotationPathBuilder.rectanglePath(rect: rect)
            applyVectorStyling(
                outlineShape: draftOutlineLayer,
                mainShape: draftVectorLayer,
                path: path,
                isFilled: isFilled,
                strokeWhenFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            draftVectorLayer.isHidden = false

        case .ellipse(let rect, let color, let width, let outlineColor, let outlineWidth, let isFilled):
            draftMosaicLayer.isHidden = true
            draftHighlighterLayer.isHidden = true
            draftCounterLayer.isHidden = true
            draftSheenLayer.isHidden = true
            penTipHaloLayer.isHidden = true
            let path = AnnotationPathBuilder.ellipsePath(rect: rect)
            applyVectorStyling(
                outlineShape: draftOutlineLayer,
                mainShape: draftVectorLayer,
                path: path,
                isFilled: isFilled,
                strokeWhenFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            draftVectorLayer.isHidden = false

        case .counter(let center, let number, let tailPoint, let color, let width, let outlineColor, let outlineWidth):
            draftMosaicLayer.isHidden = true
            draftHighlighterLayer.isHidden = true
            draftMagnifierLayer.isHidden = true
            draftOutlineLayer.isHidden = true
            draftVectorLayer.isHidden = true
            draftSheenLayer.isHidden = true
            penTipHaloLayer.isHidden = true
            configureCounterBitmapLayer(
                draftCounterLayer,
                center: center,
                number: number,
                tailPoint: tailPoint,
                color: color,
                diameter: width.counterDiameterPoints,
                outlineColor: outlineColor,
                outlinePoints: outlineWidth.points,
                rotation: draft.rotation
            )
            draftCounterLayer.isHidden = false

        case .magnifier(let src, let lens, let zoom, let ratio, let color, let width, let outlineColor, let outlineWidth):
            draftMosaicLayer.isHidden = true
            draftHighlighterLayer.isHidden = true
            draftCounterLayer.isHidden = true
            draftOutlineLayer.isHidden = true
            draftVectorLayer.isHidden = true
            draftSheenLayer.isHidden = true
            penTipHaloLayer.isHidden = true
            draftMagnifierLayer.configure(
                sourceRect: src,
                lensCenter: lens,
                zoom: zoom,
                cornerRatio: ratio,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth,
                canvasBounds: currentBounds
            )
            draftMagnifierLayer.isHidden = false

        case .text:
            hideDraftLayers()
        }

        CATransaction.commit()
    }

    public func releaseTransientResources() {
        mosaicImageCache.removeAll()
        draftMosaicLayer.contents = nil
        draftCounterLayer.contents = nil
        draftMagnifierLayer.isHidden = true
        draftMagnifierLayer.magnifiedImageLayer.contents = nil
        hiddenEditingID = nil
        hideSelectionOverlayLayers()
        for entry in committedEntries.values {
            entry.layer.removeFromSuperlayer()
        }
        committedEntries.removeAll()
        committedOrder.removeAll()
    }

    private func hideDraftLayers() {
        draftOutlineLayer.isHidden = true
        draftOutlineLayer.path = nil
        draftVectorLayer.isHidden = true
        draftVectorLayer.path = nil
        draftHighlighterLayer.isHidden = true
        draftHighlighterLayer.path = nil
        draftCounterLayer.isHidden = true
        draftCounterLayer.contents = nil
        draftMagnifierLayer.isHidden = true
        draftSheenLayer.isHidden = true
        draftSheenLayer.path = nil
        penTipHaloLayer.isHidden = true
        penTipHaloLayer.path = nil
        draftMosaicLayer.isHidden = true
        draftMosaicMaskLayer.path = nil
    }

    private func hideSelectionOverlayLayers() {
        marqueeLayer.isHidden = true
        marqueeLayer.path = nil
        hideSelectionDetailLayers()
    }

    private func hideSelectionDetailLayers() {
        multiSelectionOutlinesLayer.isHidden = true
        multiSelectionOutlinesLayer.path = nil
        selectionBoxContrastLayer.isHidden = true
        selectionBoxContrastLayer.path = nil
        selectionBoxLayer.isHidden = true
        selectionBoxLayer.path = nil
        hideSingleSelectionHandleLayers()
    }

    private func hideSingleSelectionHandleLayers() {
        rotateOrbitTrackLayer.isHidden = true
        rotateOrbitTrackLayer.path = nil
        rotateAnchorRingLayer.isHidden = true
        rotateAnchorRingLayer.path = nil
        selectionStemContrastLayer.isHidden = true
        selectionStemContrastLayer.path = nil
        selectionStemLayer.isHidden = true
        selectionStemLayer.path = nil
        selectionHandlesContrastLayer.isHidden = true
        selectionHandlesContrastLayer.path = nil
        selectionHandlesLayer.isHidden = true
        selectionHandlesLayer.path = nil
        rotateHandleAccentLayer.isHidden = true
        rotateHandleAccentLayer.path = nil
    }

    private func appendHighlightOutline(for item: AnnotationItem, into target: CGMutablePath) {
        var rot = AnnotationHitTester.rotationTransform(for: item)
        switch item.kind {
        case .arrow(let start, let end, _, _, _, _):
            target.move(to: start.applying(rot))
            target.addLine(to: end.applying(rot))
        case .magnifier(let src, let lensCenter, let zoom, let ratio, _, _, _, _):
            let layout = AnnotationPathBuilder.magnifierLayout(
                sourceRect: src,
                lensCenter: lensCenter,
                zoom: zoom,
                cornerRatio: ratio
            )
            let srcPath = AnnotationPathBuilder.magnifierPath(
                in: layout.sourceRect.insetBy(dx: -2, dy: -2),
                cornerRadius: layout.sourceCornerRadius + 2,
                cornerRatio: ratio
            )
            let lensPath = AnnotationPathBuilder.magnifierPath(
                in: layout.lensRect.insetBy(dx: -2, dy: -2),
                cornerRadius: layout.lensCornerRadius + 2,
                cornerRatio: ratio
            )
            target.addPath(srcPath)
            target.addPath(lensPath)
        default:
            let localRect = AnnotationHitTester.localSelectionGuideRect(for: item)
                ?? AnnotationHitTester.unrotatedBoundingBox(of: item)
            guard !localRect.isEmpty else { return }
            let cr = min(4.0, min(localRect.width, localRect.height) * 0.25)
            let raw = cr > 0.3
                ? CGPath(roundedRect: localRect, cornerWidth: cr, cornerHeight: cr, transform: nil)
                : CGPath(rect: localRect, transform: nil)
            if abs(item.rotation) > 1e-5, let transformed = raw.copy(using: &rot) {
                target.addPath(transformed)
            } else {
                target.addPath(raw)
            }
        }
    }

    private func rotatedPath(_ rawPath: CGPath, for item: AnnotationItem) -> CGPath {
        guard abs(item.rotation) > 1e-5 else { return rawPath }
        var xform = AnnotationHitTester.rotationTransform(for: item)
        return rawPath.copy(using: &xform) ?? rawPath
    }

    private func applyVectorStyling(
        outlineShape: CAShapeLayer,
        mainShape: CAShapeLayer,
        path: CGPath,
        isFilled: Bool,
        strokeWhenFilled: Bool = false,
        color: AnnotationColor,
        strokeWidth: AnnotationStrokeWidth,
        outlineColor: AnnotationColor?,
        outlineWidth: AnnotationOutlineWidth
    ) {
        if let outlineColor {
            outlineShape.isHidden = false
            outlineShape.fillColor = nil
            outlineShape.strokeColor = outlineColor.cgColor
            outlineShape.lineCap = .round
            outlineShape.lineJoin = .round
            outlineShape.lineWidth = (isFilled && !strokeWhenFilled)
                ? outlineWidth.points * 2.0
                : (strokeWidth.strokePoints + outlineWidth.points * 2.0)
            outlineShape.path = path
        } else {
            outlineShape.isHidden = true
            outlineShape.path = nil
        }

        if isFilled {
            mainShape.fillColor = color.cgColor
            if strokeWhenFilled {
                mainShape.strokeColor = color.cgColor
                mainShape.lineWidth = strokeWidth.strokePoints
                mainShape.lineCap = .butt
                mainShape.lineJoin = .round
            } else {
                mainShape.strokeColor = nil
            }
        } else {
            mainShape.fillColor = nil
            mainShape.strokeColor = color.cgColor
            mainShape.lineWidth = strokeWidth.strokePoints
            mainShape.lineCap = .butt
            mainShape.lineJoin = .round
        }
        mainShape.path = path
    }

    /// 原地更新已存在图层以达到 120Hz 零分配拖动/缩放/改色/改描边；返回 `false` 表示需重建图层（如文字改字/改色/改描边/跨度过大的改字号）。
    private func updateExistingLayer(
        _ layer: CALayer,
        from oldItem: AnnotationItem,
        to newItem: AnnotationItem,
        renderedFontSize: CGFloat?,
        allowDeferredTextScale: Bool
    ) -> Bool {
        switch (oldItem.kind, newItem.kind) {
        case (.text(let oldOrigin, let oldText, let oldColor, let oldWidth, let oldOutline, let oldOutlineWidth),
              .text(let newOrigin, let newText, let newColor, let newWidth, let newOutline, let newOutlineWidth)):
            guard oldText == newText,
                  oldColor == newColor,
                  oldOutline == newOutline else {
                return false
            }
            if oldWidth != newWidth {
                guard allowDeferredTextScale else { return false }
                let baseFS = max(1.0, renderedFontSize ?? oldWidth.fontSizePoints)
                let ratio = newWidth.fontSizePoints / baseFS
                // 在 0.72x–1.38x 清晰 GPU 缩放区间内走零位图重绘（GPU 同步等比缩放字与外描边，收敛换图零跳变）
                guard ratio >= 0.72 && ratio <= 1.38 else { return false }
                layer.position = AnnotationHitTester.rotationPivot(of: newItem)
                return true
            }
            guard oldOutlineWidth == newOutlineWidth else {
                return false
            }
            // 使用 position 平移 + 3D 绕 Z 轴旋转，120Hz 拖动/旋转文字均零位图重绘
            let dx = newOrigin.x - oldOrigin.x
            let dy = newOrigin.y - oldOrigin.y
            layer.position = CGPoint(x: layer.position.x + dx, y: layer.position.y + dy)
            layer.transform = CATransform3DMakeRotation(newItem.rotation, 0, 0, 1)
            return true

        case (.brush, .brush(let samples, let color, let width, let outlineColor, let outlineWidth)):
            guard let vectorLayer = layer as? VectorAnnotationLayer else { return false }
            let rawPath = AnnotationPathBuilder.fountainPenPath(samples: samples, baseWidth: width.strokePoints)
            let path = rotatedPath(rawPath, for: newItem)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return true

        case (.arrow, .arrow(let start, let end, let color, let width, let outlineColor, let outlineWidth)):
            guard let vectorLayer = layer as? VectorAnnotationLayer else { return false }
            let rawPath = AnnotationPathBuilder.filledArrowPath(from: start, to: end, strokeWidth: width.strokePoints)
            let path = rotatedPath(rawPath, for: newItem)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return true

        case (.rectangle, .rectangle(let rect, let color, let width, let outlineColor, let outlineWidth, let isFilled)):
            guard let vectorLayer = layer as? VectorAnnotationLayer else { return false }
            let path = rotatedPath(AnnotationPathBuilder.rectanglePath(rect: rect), for: newItem)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: isFilled,
                strokeWhenFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return true

        case (.ellipse, .ellipse(let rect, let color, let width, let outlineColor, let outlineWidth, let isFilled)):
            guard let vectorLayer = layer as? VectorAnnotationLayer else { return false }
            let path = rotatedPath(AnnotationPathBuilder.ellipsePath(rect: rect), for: newItem)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: isFilled,
                strokeWhenFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return true

        case (.highlighter, .highlighter(let points, let color, let width, let opacity)):
            guard let hlLayer = layer as? HighlighterAnnotationLayer else { return false }
            let rawPath = AnnotationPathBuilder.highlighterPath(points: points)
            hlLayer.strokeColor = color.cgColor
            hlLayer.lineWidth = width.highlighterPoints
            hlLayer.opacity = Float(opacity.alpha)
            hlLayer.path = rotatedPath(rawPath, for: newItem)
            return true

        case (.counter(let oldCenter, let oldNum, let oldTail, let oldColor, let oldWidth, let oldOutline, let oldOutlineWidth),
              .counter(let newCenter, let newNum, let newTail, let newColor, let newWidth, let newOutline, let newOutlineWidth)):
            let oldRelTail = oldTail.map { CGPoint(x: $0.x - oldCenter.x, y: $0.y - oldCenter.y) }
            let newRelTail = newTail.map { CGPoint(x: $0.x - newCenter.x, y: $0.y - newCenter.y) }
            let sameRelativeTail: Bool
            switch (oldRelTail, newRelTail) {
            case (nil, nil):
                sameRelativeTail = true
            case (let a?, let b?):
                sameRelativeTail = hypot(a.x - b.x, a.y - b.y) < 0.01
            default:
                sameRelativeTail = false
            }
            guard oldNum == newNum,
                  sameRelativeTail,
                  oldColor == newColor,
                  oldWidth == newWidth,
                  oldOutline == newOutline,
                  oldOutlineWidth == newOutlineWidth else {
                return false
            }
            // 纯平移/360° 旋转标号直接改 position 与 transform（anchorPoint 已对齐圆心），120Hz 零重绘
            layer.position = newCenter
            layer.transform = CATransform3DMakeRotation(newItem.rotation, 0, 0, 1)
            return true

        case (.magnifier, .magnifier(let src, let lens, let zoom, let ratio, let color, let width, let outlineColor, let outlineWidth)):
            guard let magLayer = layer as? MagnifierAnnotationLayer else { return false }
            magLayer.configure(
                sourceRect: src,
                lensCenter: lens,
                zoom: zoom,
                cornerRatio: ratio,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth,
                canvasBounds: currentBounds
            )
            return true

        case (.mosaic, .mosaic(let points, let width)):
            guard let mask = layer.mask as? CAShapeLayer else { return false }
            layer.contents = pixelatedSnapshot(for: width)
            mask.lineWidth = width.mosaicBrushPoints
            mask.path = rotatedPath(AnnotationPathBuilder.smoothStrokePath(points: points), for: newItem)
            return true

        default:
            return false
        }
    }

    private func makeLayer(for item: AnnotationItem) -> CALayer {
        switch item.kind {
        case .brush(let samples, let color, let width, let outlineColor, let outlineWidth):
            let vectorLayer = VectorAnnotationLayer(bounds: currentBounds, scaleFactor: scaleFactor)
            let rawPath = AnnotationPathBuilder.fountainPenPath(samples: samples, baseWidth: width.strokePoints)
            let path = rotatedPath(rawPath, for: item)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return vectorLayer

        case .highlighter(let points, let color, let width, let opacity):
            let hlLayer = HighlighterAnnotationLayer(bounds: currentBounds, scaleFactor: scaleFactor)
            let rawPath = AnnotationPathBuilder.highlighterPath(points: points)
            hlLayer.strokeColor = color.cgColor
            hlLayer.lineWidth = width.highlighterPoints
            hlLayer.opacity = Float(opacity.alpha)
            hlLayer.path = rotatedPath(rawPath, for: item)
            return hlLayer

        case .arrow(let start, let end, let color, let width, let outlineColor, let outlineWidth):
            let vectorLayer = VectorAnnotationLayer(bounds: currentBounds, scaleFactor: scaleFactor)
            let rawPath = AnnotationPathBuilder.filledArrowPath(from: start, to: end, strokeWidth: width.strokePoints)
            let path = rotatedPath(rawPath, for: item)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return vectorLayer

        case .rectangle(let rect, let color, let width, let outlineColor, let outlineWidth, let isFilled):
            let vectorLayer = VectorAnnotationLayer(bounds: currentBounds, scaleFactor: scaleFactor)
            let path = rotatedPath(AnnotationPathBuilder.rectanglePath(rect: rect), for: item)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: isFilled,
                strokeWhenFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return vectorLayer

        case .ellipse(let rect, let color, let width, let outlineColor, let outlineWidth, let isFilled):
            let vectorLayer = VectorAnnotationLayer(bounds: currentBounds, scaleFactor: scaleFactor)
            let path = rotatedPath(AnnotationPathBuilder.ellipsePath(rect: rect), for: item)
            applyVectorStyling(
                outlineShape: vectorLayer.outlineShape,
                mainShape: vectorLayer.mainShape,
                path: path,
                isFilled: isFilled,
                strokeWhenFilled: true,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
            return vectorLayer

        case .mosaic(let points, let width):
            let layer = CALayer()
            layer.frame = currentBounds
            layer.contentsScale = scaleFactor
            layer.contentsGravity = .resize
            layer.contents = pixelatedSnapshot(for: width)

            let mask = CAShapeLayer()
            mask.frame = currentBounds
            mask.contentsScale = scaleFactor
            mask.fillColor = nil
            mask.strokeColor = NSColor.white.cgColor
            mask.lineWidth = width.mosaicBrushPoints
            mask.lineCap = .round
            mask.lineJoin = .round
            mask.path = rotatedPath(AnnotationPathBuilder.smoothStrokePath(points: points), for: item)
            layer.mask = mask
            return layer

        case .text(let origin, let content, let color, let width, let outlineColor, let outlineWidth):
            return makeTextBitmapLayer(
                origin: origin,
                content: content,
                color: color,
                outlineColor: outlineColor,
                fontSize: width.fontSizePoints,
                outlinePoints: outlineWidth.points,
                rotation: item.rotation
            )

        case .counter(let center, let number, let tailPoint, let color, let width, let outlineColor, let outlineWidth):
            let layer = CALayer()
            configureCounterBitmapLayer(
                layer,
                center: center,
                number: number,
                tailPoint: tailPoint,
                color: color,
                diameter: width.counterDiameterPoints,
                outlineColor: outlineColor,
                outlinePoints: outlineWidth.points,
                rotation: item.rotation
            )
            return layer

        case .magnifier(let src, let lens, let zoom, let ratio, let color, let width, let outlineColor, let outlineWidth):
            let magLayer = MagnifierAnnotationLayer(
                bounds: currentBounds,
                snapshotImage: snapshotImage,
                scaleFactor: scaleFactor
            )
            magLayer.configure(
                sourceRect: src,
                lensCenter: lens,
                zoom: zoom,
                cornerRatio: ratio,
                color: color,
                strokeWidth: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth,
                canvasBounds: currentBounds
            )
            return magLayer
        }
    }

    private func configureCounterBitmapLayer(
        _ layer: CALayer,
        center: CGPoint,
        number: Int,
        tailPoint: CGPoint?,
        color: AnnotationColor,
        diameter: CGFloat,
        outlineColor: AnnotationColor?,
        outlinePoints: CGFloat,
        rotation: CGFloat
    ) {
        let baseBox = AnnotationPathBuilder.counterBoundingBox(
            center: center,
            diameter: diameter,
            tailPoint: tailPoint
        )
        let pad: CGFloat = 6.0 + (outlineColor != nil ? ceil(outlinePoints) : 2.0)
        let paddedRect = baseBox.insetBy(dx: -pad, dy: -pad)
        let pointW = max(12.0, ceil(paddedRect.width))
        let pointH = max(12.0, ceil(paddedRect.height))
        let pixelW = max(1, Int((pointW * scaleFactor).rounded()))
        let pixelH = max(1, Int((pointH * scaleFactor).rounded()))

        let localCenter = CGPoint(x: center.x - paddedRect.minX, y: center.y - paddedRect.minY)
        let localTail = tailPoint.map { CGPoint(x: $0.x - paddedRect.minX, y: $0.y - paddedRect.minY) }

        layer.contentsScale = scaleFactor
        layer.transform = CATransform3DIdentity
        layer.bounds = CGRect(x: 0, y: 0, width: pointW, height: pointH)
        // anchorPoint 精准锚定徽章圆心，确保带指向尖角时 360° 旋转与平移均严格绕圆心枢轴转动
        layer.anchorPoint = CGPoint(
            x: min(max(localCenter.x / pointW, 0.001), 0.999),
            y: min(max(localCenter.y / pointH, 0.001), 0.999)
        )
        layer.position = center

        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return
        }
        ctx.scaleBy(x: scaleFactor, y: scaleFactor)
        AnnotationCompositor.drawCounterBadge(
            center: localCenter,
            number: number,
            tailPoint: localTail,
            diameter: diameter,
            color: color,
            outlineColor: outlineColor,
            outlineWidth: outlinePoints,
            scale: 1.0,
            in: ctx
        )
        layer.contents = ctx.makeImage()
        if abs(rotation) > 1e-5 {
            layer.transform = CATransform3DMakeRotation(rotation, 0, 0, 1)
        }
    }

    private func makeTextBitmapLayer(
        origin: CGPoint,
        content: String,
        color: AnnotationColor,
        outlineColor: AnnotationColor?,
        fontSize: CGFloat,
        outlinePoints: CGFloat,
        rotation: CGFloat
    ) -> CALayer {
        let attrs = AnnotationCompositor.makeTextAttributes(
            color: color,
            fontSize: fontSize,
            shadowScale: 1.0,
            includeShadow: outlineColor == nil
        )
        let attrStr = NSAttributedString(string: content, attributes: attrs)
        let measured = attrStr.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let pad: CGFloat = 6 + (outlineColor != nil ? ceil(outlinePoints) : 0)
        let pointW = max(8, ceil(measured.width) + pad * 2)
        let pointH = max(8, ceil(measured.height) + pad * 2)
        let pixelW = max(1, Int((pointW * scaleFactor).rounded()))
        let pixelH = max(1, Int((pointH * scaleFactor).rounded()))

        let layer = CALayer()
        layer.contentsScale = scaleFactor
        layer.frame = CGRect(
            x: origin.x - pad,
            y: origin.y - ceil(measured.height) - pad,
            width: pointW,
            height: pointH
        )

        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return layer
        }
        // 使用顶部对齐的 flipped 坐标系，保证文字首行顶边精确落在 origin.y（提交前后 0px 垂直跳动）
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scaleFactor, y: -scaleFactor)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        AnnotationCompositor.drawTextInFlippedContext(
            content: content,
            topLeft: CGPoint(x: pad, y: pad),
            color: color,
            outlineColor: outlineColor,
            fontSize: fontSize,
            outlineWidth: outlinePoints,
            shadowScale: 1.0,
            in: ctx
        )
        NSGraphicsContext.restoreGraphicsState()

        layer.contents = ctx.makeImage()
        if abs(rotation) > 1e-5 {
            layer.transform = CATransform3DMakeRotation(rotation, 0, 0, 1)
        }
        return layer
    }

    private func pixelatedSnapshot(for width: AnnotationStrokeWidth) -> CGImage? {
        let blockPx = max(4, Int((width.mosaicBlockPoints * scaleFactor).rounded()))
        if let cached = mosaicImageCache[blockPx] {
            return cached
        }
        // 控制马赛克缓存上限，避免连续滚轮调节时占用过多内存
        if mosaicImageCache.count >= 6 {
            mosaicImageCache.removeAll(keepingCapacity: true)
        }
        guard let generated = AnnotationCompositor.makePixelatedImage(
            from: snapshotImage,
            blockSizePixels: blockPx
        ) else {
            return nil
        }
        mosaicImageCache[blockPx] = generated
        return generated
    }
}
