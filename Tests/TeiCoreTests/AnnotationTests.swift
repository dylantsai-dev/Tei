import AppKit
import CoreGraphics
import Testing
@testable import TeiCore

@Suite("Annotation Tests")
struct AnnotationTests {
    private static func makeCheckerboardImage(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let isWhite = ((x + y) % 2 == 0)
                let v: UInt8 = isWhite ? 240 : 20
                pixels[offset] = v
                pixels[offset + 1] = v
                pixels[offset + 2] = v
                pixels[offset + 3] = 255
            }
        }
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private static func samplePixel(in image: CGImage, x: Int, yFromTop: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var buf = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &buf,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let cropRect = CGRect(x: x, y: yFromTop, width: 1, height: 1)
        if let onePx = image.cropping(to: cropRect) {
            ctx.draw(onePx, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (buf[0], buf[1], buf[2], buf[3])
    }

    @Test("AnnotationSession 支持自由画笔去重、Shift 约束、撤销/重做与新提交清空重做栈")
    func sessionDrawingConstraintsAndUndoRedo() {
        var session = AnnotationSession()
        session.selectTool(.brush)
        session.color = .red
        session.strokeWidth = .medium

        session.beginStroke(at: CGPoint(x: 10, y: 10), timestamp: 1.00)
        session.updateStroke(to: CGPoint(x: 10.5, y: 10.5), timestamp: 1.01) // 过近点自动去重
        session.updateStroke(to: CGPoint(x: 30, y: 25), timestamp: 1.04)
        #expect(session.endStroke() == true)
        #expect(session.items.count == 1)
        if case .brush(let samples, let color, let width, _, _) = session.items[0].kind {
            #expect(samples.count == 2)
            #expect(color == .red)
            #expect(width == .medium)
        } else {
            Issue.record("Expected brush item")
        }

        // Shift 约束箭头对齐 45°
        session.selectTool(.arrow)
        session.beginStroke(at: CGPoint(x: 50, y: 50))
        session.updateStroke(to: CGPoint(x: 150, y: 60), constrain: true)
        #expect(session.endStroke() == true)
        if case .arrow(let start, let end, _, _, _, _) = session.items[1].kind {
            #expect(abs(end.y - start.y) < 0.001)
            #expect(end.x > start.x + 90)
        } else {
            Issue.record("Expected snapped horizontal arrow")
        }

        // Shift 约束矩形 1:1 正方形
        session.selectTool(.rectangle)
        session.beginStroke(at: CGPoint(x: 100, y: 100))
        session.updateStroke(to: CGPoint(x: 160, y: 120), constrain: true)
        #expect(session.endStroke() == true)
        if case .rectangle(let rect, _, _, _, _, _) = session.items[2].kind {
            #expect(abs(rect.width - 60) < 0.001)
            #expect(abs(rect.height - 60) < 0.001)
        } else {
            Issue.record("Expected square rectangle")
        }

        // 撤销、重做、及新操作清空重做栈
        #expect(session.canUndo && !session.canRedo)
        #expect(session.undo() == true)
        #expect(session.items.count == 2)
        #expect(session.canRedo)

        #expect(session.redo() == true)
        #expect(session.items.count == 3)
        #expect(!session.canRedo)

        #expect(session.undo() == true)
        #expect(session.commitText("   ", at: CGPoint(x: 20, y: 20)) == false)
        #expect(session.commitText("Tei Note", at: CGPoint(x: 20, y: 20)) == true)
        #expect(session.items.count == 3)
        #expect(!session.canRedo)
    }

    @Test("AnnotationCompositor 在 2x Retina 精确合成红笔、马赛克、文字并保留圆角透明")
    func compositorRendersBrushMosaicTextAndPreservesRoundedTransparency() throws {
        // 视图选区 100x100pt 位于 (50, 50)，对应 2x Retina 裁剪图 200x200px
        let cropped = Self.makeCheckerboardImage(width: 200, height: 200)
        let selectionInView = CGRect(x: 50, y: 50, width: 100, height: 100)
        let viewSize = CGSize(width: 400, height: 300)

        let annotations: [AnnotationItem] = [
            // 上半区水平马赛克刷：将 1px 黑白棋盘格融合为均匀像素块
            .mosaic(
                points: [CGPoint(x: 65, y: 125), CGPoint(x: 135, y: 125)],
                width: .medium
            ),
            // 中心粗红钢笔横线：对应导出图中心 y ≈ 100px
            .brush(
                samples: [
                    AnnotationBrushSample(point: CGPoint(x: 70, y: 100), timestamp: 0.0),
                    AnnotationBrushSample(point: CGPoint(x: 100, y: 100), timestamp: 0.06),
                    AnnotationBrushSample(point: CGPoint(x: 130, y: 100), timestamp: 0.12),
                ],
                color: .red,
                width: .thick
            ),
            // 底部箭头与文字
            .arrow(
                start: CGPoint(x: 65, y: 70),
                end: CGPoint(x: 125, y: 70),
                color: .blue,
                width: .medium
            ),
            .text(
                origin: CGPoint(x: 70, y: 85),
                content: "OK",
                color: .yellow,
                width: .thin
            ),
        ]

        let rendered = try #require(AnnotationCompositor.render(
            annotations: annotations,
            onto: cropped,
            selectionInView: selectionInView,
            viewSize: viewSize
        ))
        #expect(rendered.width == 200)
        #expect(rendered.height == 200)

        // 中心点 (100, 100) 被红色画笔覆盖：R 远高于 G/B
        let centerPx = Self.samplePixel(in: rendered, x: 100, yFromTop: 100)
        #expect(centerPx.r > 220)
        #expect(centerPx.g < 90)
        #expect(centerPx.b < 80)

        // 上半区 yFromTop = 50（对应视图 y = 125）马赛克刷过处，相邻两像素趋近均匀灰而非 240/20 棋盘跳变
        let m1 = Self.samplePixel(in: rendered, x: 96, yFromTop: 50)
        let m2 = Self.samplePixel(in: rendered, x: 97, yFromTop: 50)
        #expect(abs(Int(m1.r) - Int(m2.r)) <= 10)
        #expect(m1.r > 80 && m1.r < 190)

        // 叠圆角裁剪后，外角 (1, 1) 必须保持完全透明
        let rounded = try #require(CoordinateConverter.applyRoundedCornerMask(to: rendered, pixelCornerRadius: 40))
        let outerCorner = Self.samplePixel(in: rounded, x: 1, yFromTop: 1)
        #expect(outerCorner.a == 0)
    }

    @Test("画笔粗细支持滚轮连续自定义（1–24px）、预设循环与 10 色预设 + 自定义 RGB/HSB 往返")
    func continuousStrokeWidthScrollingAndCustomColors() {
        var session = AnnotationSession()
        session.selectTool(.brush)
        #expect(session.strokeWidth.strokePoints == 4.0)

        // 鼠标滚轮向上 +1px，触控板高精度滚轮累积防抖
        #expect(session.adjustStrokeWidth(delta: 1, isPrecise: false) == true)
        #expect(session.strokeWidth.strokePoints == 5.0)
        #expect(session.adjustStrokeWidth(delta: 2, isPrecise: true) == false) // 0.17 未满 1px
        #expect(session.adjustStrokeWidth(delta: 12, isPrecise: true) == true) // 累计 >= 1px
        #expect(session.strokeWidth.strokePoints == 6.0)

        // 上下界严格钳制 1...24
        for _ in 0..<40 { _ = session.adjustStrokeWidth(delta: 1, isPrecise: false) }
        #expect(session.strokeWidth.strokePoints == AnnotationStrokeWidth.maxPoints)
        for _ in 0..<40 { _ = session.adjustStrokeWidth(delta: -1, isPrecise: false) }
        #expect(session.strokeWidth.strokePoints == AnnotationStrokeWidth.minPoints)

        // 单击循环预设
        session.cycleStrokeWidthPreset()
        #expect(session.strokeWidth.strokePoints == 2.0)
        session.cycleStrokeWidthPreset()
        #expect(session.strokeWidth.strokePoints == 4.0)

        // 10 个内置预设 + 任意自定义 HSB 颜色往返
        #expect(AnnotationColor.presets.count == 10)
        let custom = AnnotationColor(hue: 0.42, saturation: 0.75, brightness: 0.90)
        #expect(!custom.isPreset)
        let roundTrip = AnnotationColor(hue: custom.hsb.hue, saturation: custom.hsb.saturation, brightness: custom.hsb.brightness)
        #expect(custom.isApproximatelyEqual(to: roundTrip, tolerance: 0.01))
    }

    @Test("AnnotationToolbarView、StrokeWidthDialView、调色盘与增量图层及文本垂直居中正常")
    @MainActor
    func toolbarLayerControllerAndTextEditorLifecycle() {
        _ = NSApplication.shared

        let toolbar = AnnotationToolbarView(callbacks: .init(
            onSelectTool: { _ in },
            onSelectColor: { _ in },
            onToggleColorPicker: {},
            onScrollStrokeWidth: { _, _ in },
            onCycleStrokeWidth: {},
            onUndo: {},
            onRedo: {}
        ))
        let customColor = AnnotationColor(r: 0.25, g: 0.88, b: 0.62)
        toolbar.apply(state: AnnotationToolbarState(
            isEnabled: true,
            activeTool: .arrow,
            color: customColor,
            strokeWidth: AnnotationStrokeWidth(points: 11),
            canUndo: true,
            canRedo: false,
            isColorPickerOpen: true
        ))
        #expect(toolbar.preferredSize.width > 300)
        #expect(toolbar.preferredSize.height == AnnotationToolbarView.pillHeight)

        let picker = AnnotationColorPickerView()
        picker.applyColor(customColor)
        #expect(picker.frame.size == AnnotationColorPickerView.preferredPanelSize)

        let img = Self.makeCheckerboardImage(width: 120, height: 120)
        let layerCtrl = AnnotationLayerController(snapshotImage: img, scaleFactor: 2.0)
        layerCtrl.updateBounds(CGRect(x: 0, y: 0, width: 200, height: 200))

        let item1 = AnnotationItem.brush(
            samples: [
                AnnotationBrushSample(point: CGPoint(x: 10, y: 10), timestamp: 0.0),
                AnnotationBrushSample(point: CGPoint(x: 40, y: 40), timestamp: 0.05),
            ],
            color: .red,
            width: .medium
        )
        let item2 = AnnotationItem.text(
            origin: CGPoint(x: 20, y: 80),
            content: "Hi",
            color: .white,
            width: .medium
        )
        layerCtrl.syncCommitted(items: [item1])
        layerCtrl.syncCommitted(items: [item1, item2])
        layerCtrl.updateSelectionOverlay(selectedItem: item2)
        // 文字纯平移走原地 frame 挪动路径
        let movedItem2 = item2.translated(dx: 18, dy: -12)
        layerCtrl.syncCommitted(items: [item1, movedItem2])
        layerCtrl.updateSelectionOverlay(selectedItem: movedItem2)
        layerCtrl.hiddenEditingID = movedItem2.id
        layerCtrl.hiddenEditingID = nil
        layerCtrl.syncCommitted(items: [item1])
        layerCtrl.updateSelectionOverlay(selectedItem: nil)
        layerCtrl.updateDraft(.ellipse(rect: CGRect(x: 15, y: 15, width: 50, height: 30), color: .green, width: .thin))
        layerCtrl.releaseTransientResources()

        var committedText: String?
        let editor = AnnotationTextEditor(
            anchorTopLeft: CGPoint(x: 40, y: 90),
            within: CGRect(x: 0, y: 0, width: 320, height: 200),
            color: .red,
            strokeWidth: .medium,
            outlineColor: .white,
            outlineWidth: AnnotationOutlineWidth(points: 4.0),
            initialText: "Init",
            onCommit: { text, _ in committedText = text },
            onCancel: {}
        )
        editor.updateStyle(color: .blue, strokeWidth: .thick)
        if let textSub = editor.subviews.first as? NSTextView {
            let topGap = editor.bounds.height - textSub.frame.maxY
            let bottomGap = textSub.frame.minY
            #expect(abs(topGap - bottomGap) <= 1.0)
            // 编辑态 typingAttributes 绝不设置 .strokeWidth（避免单层描边吃掉中文主色）
            #expect(textSub.typingAttributes[.strokeWidth] == nil)
            // 模拟输入法未上屏拼音（setMarkedText），外框必须实时加宽不裁切拼音字母
            let widthBeforeIME = editor.frame.width
            textSub.setMarkedText("ceshipinyin", selectedRange: NSRange(location: 11, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(editor.frame.width > widthBeforeIME + 40)
            textSub.unmarkText()
        } else {
            Issue.record("Expected inner text view")
        }
        editor.commitNow()
        #expect(committedText?.hasPrefix("Init") == true)
    }

    @Test("AnnotationHitTester 精准命中空心边框、箭头、文字、画笔与端点/四角控制手柄")
    func hitTestingShapesTextBrushAndHandles() {
        let rectItem = AnnotationItem.rectangle(
            rect: CGRect(x: 40, y: 40, width: 100, height: 80),
            color: .red,
            width: .medium
        )
        let arrowItem = AnnotationItem.arrow(
            start: CGPoint(x: 200, y: 50),
            end: CGPoint(x: 300, y: 150),
            color: .blue,
            width: .medium
        )
        let brushItem = AnnotationItem.brush(
            samples: [
                AnnotationBrushSample(point: CGPoint(x: 20, y: 200), timestamp: 0),
                AnnotationBrushSample(point: CGPoint(x: 120, y: 200), timestamp: 0.1),
            ],
            color: .green,
            width: .medium
        )
        let textItem = AnnotationItem.text(
            origin: CGPoint(x: 220, y: 260),
            content: "Hello",
            color: .white,
            width: .medium
        )
        let items = [rectItem, arrowItem, brushItem, textItem]

        // 矩形边线命中，但未选中时其空心正中央不误命中
        #expect(AnnotationHitTester.hitTest(items: items, at: CGPoint(x: 40, y: 80)) == rectItem.id)
        #expect(AnnotationHitTester.hitTest(items: items, at: CGPoint(x: 90, y: 80)) == nil)
        // 矩形选中后，点其内部也可直接拖动
        #expect(AnnotationHitTester.hitTest(items: items, at: CGPoint(x: 90, y: 80), selectedID: rectItem.id) == rectItem.id)

        // 箭头杆与双端点手柄命中
        #expect(AnnotationHitTester.hitTest(items: items, at: CGPoint(x: 250, y: 100)) == arrowItem.id)
        #expect(AnnotationHitTester.hitTestHandle(for: arrowItem, at: CGPoint(x: 201, y: 51)) == .arrowStart)
        #expect(AnnotationHitTester.hitTestHandle(for: arrowItem, at: CGPoint(x: 299, y: 149)) == .arrowEnd)
        #expect(AnnotationHitTester.hitTestHandle(for: rectItem, at: CGPoint(x: 40, y: 120)) == .topLeft)
        #expect(AnnotationHitTester.hitTestHandle(for: rectItem, at: CGPoint(x: 140, y: 40)) == .bottomRight)

        // 画笔在 includeBrushAndMosaic=true 时命中，在 false 时忽略（防止绘制图形时误抓底层笔迹）
        #expect(AnnotationHitTester.hitTest(items: items, at: CGPoint(x: 70, y: 200), includeBrushAndMosaic: true) == brushItem.id)
        #expect(AnnotationHitTester.hitTest(items: items, at: CGPoint(x: 70, y: 200), includeBrushAndMosaic: false) == nil)

        // 文字包围盒命中
        let textBox = AnnotationHitTester.boundingBox(of: textItem)
        #expect(AnnotationHitTester.hitTest(items: items, at: CGPoint(x: textBox.midX, y: textBox.midY)) == textItem.id)
    }

    @Test("已提交批注支持再次选中、拖动平移、手柄缩放、改色/粗细、文字原位编辑、删除与完整撤销重做")
    func selectMoveResizeRestyleEditTextDeleteAndSnapshotUndoRedo() throws {
        let canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        var session = AnnotationSession()
        session.selectTool(.rectangle)
        session.color = .red
        session.strokeWidth = .medium

        // 1. 画一个矩形，提交后自动选中
        session.beginStroke(at: CGPoint(x: 40, y: 40))
        session.updateStroke(to: CGPoint(x: 120, y: 100))
        #expect(session.endStroke() == true)
        let rectID = try #require(session.selectedID)
        #expect(session.items.count == 1)

        // 2. 拖动平移矩形 +50, +30
        #expect(session.beginMoveSelected(at: CGPoint(x: 80, y: 70)) == true)
        #expect(session.updateMoveSelected(to: CGPoint(x: 130, y: 100), within: canvasBounds) == true)
        #expect(session.endTransformSelected() == true)
        if case .rectangle(let movedRect, _, _, _, _, _) = session.items[0].kind {
            #expect(abs(movedRect.minX - 90) < 0.01)
            #expect(abs(movedRect.minY - 70) < 0.01)
        } else {
            Issue.record("Expected moved rectangle")
        }

        // 撤销拖动恢复原位，重做回到新位
        #expect(session.undo() == true)
        if case .rectangle(let restoredRect, _, _, _, _, _) = session.items[0].kind {
            #expect(abs(restoredRect.minX - 40) < 0.01)
        }
        #expect(session.redo() == true)
        if case .rectangle(let redoneRect, _, _, _, _, _) = session.items[0].kind {
            #expect(abs(redoneRect.minX - 90) < 0.01)
        }

        // 3. 拖拽右上角手柄（按住 Shift 约束 1:1 正方形）
        #expect(session.beginResizeSelected(handle: .topRight, at: CGPoint(x: 170, y: 130)) == true)
        #expect(session.updateResizeSelected(to: CGPoint(x: 210, y: 150), constrain: true, within: canvasBounds) == true)
        #expect(session.endTransformSelected() == true)
        if case .rectangle(let resizedRect, _, _, _, _, _) = session.items[0].kind {
            #expect(abs(resizedRect.width - resizedRect.height) < 0.01)
            #expect(abs(resizedRect.width - 120) < 0.01)
        }

        // 4. 选中态改色与滚轮改粗细（合并撤销）
        #expect(session.applyColor(.blue) == true)
        #expect(session.selectedItem?.color == .blue)
        #expect(session.toolbarState.color == .blue)
        #expect(session.adjustStrokeWidth(delta: 1, isPrecise: false) == true)
        #expect(session.adjustStrokeWidth(delta: 1, isPrecise: false) == true)
        #expect(session.selectedItem?.strokeWidth.strokePoints == 6.0)
        // 连续滚轮粗细一次撤销直接回退至 4.0
        #expect(session.undo() == true)
        #expect(session.selectedItem?.strokeWidth.strokePoints == 4.0)

        // 5. 箭头端点手柄拖拽（Shift 45° 对齐）
        session.selectTool(.arrow)
        session.beginStroke(at: CGPoint(x: 50, y: 50))
        session.updateStroke(to: CGPoint(x: 150, y: 50))
        #expect(session.endStroke() == true)
        #expect(session.beginResizeSelected(handle: .arrowEnd, at: CGPoint(x: 150, y: 50)) == true)
        #expect(session.updateResizeSelected(to: CGPoint(x: 140, y: 145), constrain: true, within: canvasBounds) == true)
        #expect(session.endTransformSelected() == true)
        if case .arrow(let start, let end, _, _, _, _) = session.selectedItem?.kind {
            #expect(abs((end.x - start.x) - (end.y - start.y)) < 0.01)
        }

        // 6. 文字原位双击重编辑 & 清空即删除 & 撤销恢复
        session.selectTool(.text)
        #expect(session.commitText("初稿", at: CGPoint(x: 60, y: 240)) == true)
        let textID = try #require(session.selectedID)
        #expect(session.commitEditedText(id: textID, rawText: "终稿", origin: CGPoint(x: 60, y: 240), color: .yellow) == true)
        if case .text(_, let content, let c, _, _, _) = session.selectedItem?.kind {
            #expect(content == "终稿")
            #expect(c == .yellow)
        } else {
            Issue.record("Expected updated text")
        }
        // 原位清空文字自动删除该项
        #expect(session.commitEditedText(id: textID, rawText: "   ", origin: CGPoint(x: 60, y: 240)) == true)
        #expect(session.items.contains(where: { $0.id == textID }) == false)
        // 撤销清空恢复"终稿"
        #expect(session.undo() == true)
        #expect(session.items.contains(where: { $0.id == textID }) == true)

        // 7. 切到选择工具选中原矩形并用 Delete 删除 + 撤销找回
        session.selectTool(.select)
        session.selectItem(id: rectID)
        #expect(session.toolbarState.colorControlsEnabled == true)
        #expect(session.deleteSelected() == true)
        #expect(session.items.contains(where: { $0.id == rectID }) == false)
        #expect(session.undo() == true)
        #expect(session.items.contains(where: { $0.id == rectID }) == true)
    }

    @Test("ScrollWheelStepper 与工具栏胶囊支持悬停滚轮逐格切换工具/颜色并屏蔽触控板惯性余滑")
    @MainActor
    func hoverScrollWheelSteppingForToolsAndColors() {
        _ = NSApplication.shared

        var stepper = ScrollWheelStepper(preciseThreshold: 20)
        // 离散鼠标滚轮：向下(-3)进 1 格，向上(+3)退 1 格
        #expect(stepper.consume(deltaX: 0, deltaY: -3, isPrecise: false) == 1)
        #expect(stepper.consume(deltaX: 0, deltaY: 3, isPrecise: false) == -1)

        // 触控板累积达阈值才切 1 格，并完全忽略抬手惯性余滑
        #expect(stepper.consume(deltaX: 0, deltaY: -10, isPrecise: true) == 0)
        #expect(stepper.consume(deltaX: 0, deltaY: -12, isPrecise: true) == 1)
        #expect(stepper.consume(deltaX: 0, deltaY: -40, isPrecise: true, isMomentum: true) == 0)

        // 水平双指滑同样生效
        #expect(stepper.consume(deltaX: -25, deltaY: 0, isPrecise: true, shouldResetPhase: true) == 1)
        #expect(ScrollWheelStepper.steppedIndex(current: 6, delta: 1, count: 7) == 0)
        #expect(ScrollWheelStepper.steppedIndex(current: 0, delta: -1, count: 7) == 6)

        // 端到端验证 AnnotationToolbarView 滚轮切换工具（首尾循环）与 10 色切换（马赛克禁用态不误触发）
        var pickedTools: [AnnotationTool] = []
        var scrolledColors: [AnnotationColor] = []
        let toolbar = AnnotationToolbarView(callbacks: .init(
            onSelectTool: { pickedTools.append($0) },
            onSelectColor: { _ in },
            onScrollSelectColor: { scrolledColors.append($0) },
            onToggleColorPicker: {},
            onScrollStrokeWidth: { _, _ in },
            onCycleStrokeWidth: {},
            onUndo: {},
            onRedo: {}
        ))
        toolbar.apply(state: AnnotationToolbarState(
            isEnabled: true,
            activeTool: .magnifier,
            color: .black,
            strokeWidth: .medium,
            colorControlsEnabled: true
        ))
        // 最后一个工具(magnifier) +1 循环到首个工具(select)；最后一个颜色(black) +1 循环到首个颜色(red)
        toolbar.stepTool(by: 1)
        toolbar.stepColor(by: 1)
        #expect(pickedTools == [.select])
        #expect(scrolledColors == [.red])

        // 切到马赛克禁用调色板时，滚动颜色胶囊不触发改色
        toolbar.apply(state: AnnotationToolbarState(
            isEnabled: true,
            activeTool: .mosaic,
            color: .red,
            strokeWidth: .medium,
            colorControlsEnabled: false
        ))
        toolbar.stepColor(by: 1)
        #expect(scrolledColors.count == 1)
    }

    @Test("自然钢笔路径支持单点墨点、顿笔圆润收尾、快甩自然出锋、凸圆弧封口与 180° 急折角零 NaN")
    func fountainPenPathProducesTaperedVariableWidthOutline() {
        // 1. 单点墨点
        let dotPath = AnnotationPathBuilder.fountainPenPath(
            samples: [AnnotationBrushSample(point: CGPoint(x: 50, y: 50), timestamp: 0)],
            baseWidth: 6.0
        )
        #expect(!dotPath.boundingBox.isNull)
        #expect(dotPath.boundingBox.width > 5.5)

        // 2. 匀速慢写/顿笔收尾：尾端保持自然圆润，不再强行捏成极细针尖
        let calmStopSamples: [AnnotationBrushSample] = [
            AnnotationBrushSample(point: CGPoint(x: 0, y: 50), timestamp: 0.00),
            AnnotationBrushSample(point: CGPoint(x: 30, y: 50), timestamp: 0.16),
            AnnotationBrushSample(point: CGPoint(x: 60, y: 50), timestamp: 0.34),
            AnnotationBrushSample(point: CGPoint(x: 85, y: 50), timestamp: 0.52),
            AnnotationBrushSample(point: CGPoint(x: 85, y: 50), timestamp: 0.60), // 停顿 80ms 再抬笔
        ]
        let calmPath = AnnotationPathBuilder.fountainPenPath(samples: calmStopSamples, baseWidth: 8.0)
        // 尾端 y ± 3.2pt 仍饱满位于笔画内部（不出现尖刺），且圆弧尾帽向外凸出覆盖 x = 87.2
        #expect(calmPath.contains(CGPoint(x: 84, y: 53.2)))
        #expect(calmPath.contains(CGPoint(x: 84, y: 46.8)))
        #expect(calmPath.contains(CGPoint(x: 87.2, y: 50)))
        // 起笔圆弧同样向外凸出
        #expect(calmPath.contains(CGPoint(x: -2.0, y: 50)))

        // 3. 慢起快甩水平长笔画：仅在真正高速扫出时自然收细出锋
        let slowFastSamples: [AnnotationBrushSample] = [
            AnnotationBrushSample(point: CGPoint(x: 0, y: 50), timestamp: 0.00),
            AnnotationBrushSample(point: CGPoint(x: 20, y: 50), timestamp: 0.10),
            AnnotationBrushSample(point: CGPoint(x: 50, y: 50), timestamp: 0.18),
            AnnotationBrushSample(point: CGPoint(x: 100, y: 50), timestamp: 0.22),
            AnnotationBrushSample(point: CGPoint(x: 160, y: 50), timestamp: 0.25),
        ]
        let strokePath = AnnotationPathBuilder.fountainPenPath(samples: slowFastSamples, baseWidth: 8.0)
        // 中段上方 3pt 仍在笔画填充内，高速甩出的尾端已自然收锋
        #expect(strokePath.contains(CGPoint(x: 40, y: 53)))
        #expect(!strokePath.contains(CGPoint(x: 158, y: 53)))
        #expect(strokePath.contains(CGPoint(x: 158, y: 50)))

        // 4. 180° 急折角不出现 NaN / 无穷大包围盒
        let hairpinSamples: [AnnotationBrushSample] = [
            AnnotationBrushSample(point: CGPoint(x: 20, y: 20), timestamp: 0.0),
            AnnotationBrushSample(point: CGPoint(x: 60, y: 20), timestamp: 0.05),
            AnnotationBrushSample(point: CGPoint(x: 20, y: 20), timestamp: 0.10),
        ]
        let hairpin = AnnotationPathBuilder.fountainPenPath(samples: hairpinSamples, baseWidth: 6.0)
        #expect(hairpin.boundingBox.minX.isFinite && hairpin.boundingBox.maxX.isFinite)
        #expect(hairpin.boundingBox.minY.isFinite && hairpin.boundingBox.maxY.isFinite)
    }

    @Test("外描边支持画前设置、选中后随时切换/撤销、双层合成（黑笔配白边）与文字零偏移提交")
    @MainActor
    func outlineColorRenderingSessionPopoverAndZeroVerticalTextShift() throws {
        _ = NSApplication.shared

        // 1. 黑笔 + 白描边在深灰底色上双层合成：中心像素保留纯黑笔迹，紧邻外沿浮现纯白外描边
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var darkPixels = [UInt8](repeating: 30, count: 200 * 200 * 4)
        for i in stride(from: 3, to: darkPixels.count, by: 4) { darkPixels[i] = 255 }
        let darkCtx = CGContext(
            data: &darkPixels,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 200 * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let darkImage = darkCtx.makeImage()!

        let strokeWithWhiteOutline = AnnotationItem.brush(
            samples: [
                AnnotationBrushSample(point: CGPoint(x: 30, y: 100), timestamp: 0.0),
                AnnotationBrushSample(point: CGPoint(x: 100, y: 100), timestamp: 0.2),
                AnnotationBrushSample(point: CGPoint(x: 170, y: 100), timestamp: 0.4),
            ],
            color: .black,
            width: .thick, // 8pt 粗 -> 半宽 ~4.3pt，白描边 ~3.5pt 外扩至 ~7.8pt
            outlineColor: .white
        )
        let renderedOutline = try #require(AnnotationCompositor.render(
            annotations: [strokeWithWhiteOutline],
            onto: darkImage,
            selectionInView: CGRect(x: 0, y: 0, width: 200, height: 200),
            viewSize: CGSize(width: 200, height: 200)
        ))

        let corePx = Self.samplePixel(in: renderedOutline, x: 100, yFromTop: 100)
        #expect(corePx.r < 45 && corePx.g < 45 && corePx.b < 45)
        // 距离中心线 6px（位于黑笔主干外侧、白描边内侧）应为高亮白色
        let rimPx = Self.samplePixel(in: renderedOutline, x: 100, yFromTop: 94)
        #expect(rimPx.r > 230 && rimPx.g > 230 && rimPx.b > 230)

        // 2. 文字顶部对齐零上移断言：origin.y = 100（1x 图中对应 yFromTop = 100）上方绝不再出现 +4pt 溢出像素
        let textItem = AnnotationItem.text(
            origin: CGPoint(x: 40, y: 100),
            content: "HHH",
            color: .white,
            width: AnnotationStrokeWidth(points: 8),
            outlineColor: nil
        )
        let renderedText = try #require(AnnotationCompositor.render(
            annotations: [textItem],
            onto: darkImage,
            selectionInView: CGRect(x: 0, y: 0, width: 200, height: 200),
            viewSize: CGSize(width: 200, height: 200)
        ))
        var maxAboveBrightness: UInt8 = 0
        for y in 90..<99 {
            for x in 40..<120 {
                maxAboveBrightness = max(maxAboveBrightness, Self.samplePixel(in: renderedText, x: x, yFromTop: y).r)
            }
        }
        var maxInsideBrightness: UInt8 = 0
        for y in 102..<126 {
            for x in 40..<120 {
                maxInsideBrightness = max(maxInsideBrightness, Self.samplePixel(in: renderedText, x: x, yFromTop: y).r)
            }
        }
        #expect(maxAboveBrightness < 60)  // 顶边之上无上飘字形
        #expect(maxInsideBrightness > 210) // 顶边下方正常绘出亮白字形

        // 3. 会话外描边切换、合并撤销与工具栏滚轮循环切描边色
        var session = AnnotationSession()
        session.selectTool(.brush)
        session.color = .black
        session.outlineColor = .white
        session.beginStroke(at: CGPoint(x: 10, y: 10))
        session.updateStroke(to: CGPoint(x: 80, y: 10))
        #expect(session.endStroke() == true)
        #expect(session.items[0].outlineColor == .white)

        session.selectTool(.select)
        session.selectItem(id: session.items[0].id)
        #expect(session.toolbarState.outlineColor == .white)
        // 连续滚轮/拖拽改描边色与描边粗细均合并为单步撤销
        #expect(session.applyOutlineColor(.yellow, coalesceUndo: true) == true)
        #expect(session.applyOutlineColor(.blue, coalesceUndo: true) == true)
        #expect(session.selectedItem?.outlineColor == .blue)
        #expect(session.undo() == true)
        #expect(session.selectedItem?.outlineColor == .white)

        #expect(AnnotationOutlineWidth(points: 0.1).points == 0.5)
        #expect(AnnotationOutlineWidth(points: 99).points == 10.0)
        #expect(AnnotationOutlineWidth(points: 3.0).displayText == "3px")
        #expect(AnnotationOutlineWidth(points: 3.5).displayText == "3.5px")
        #expect(session.applyOutlineWidth(AnnotationOutlineWidth(points: 5.0), coalesceUndo: true) == true)
        #expect(session.applyOutlineWidth(AnnotationOutlineWidth(points: 7.5), coalesceUndo: true) == true)
        #expect(session.selectedItem?.outlineWidth.points == 7.5)
        #expect(session.toolbarState.outlineWidth.points == 7.5)
        #expect(session.undo() == true)
        #expect(session.selectedItem?.outlineWidth == .default)

        // 工具栏滚轮外描边循环：无 -> 白 -> 黑；子面板尺寸与状态同步正常
        var scrolledOutlines: [AnnotationColor?] = []
        let toolbar = AnnotationToolbarView(callbacks: .init(
            onSelectTool: { _ in },
            onSelectColor: { _ in },
            onToggleColorPicker: {},
            onScrollSelectOutline: { scrolledOutlines.append($0) },
            onScrollStrokeWidth: { _, _ in },
            onCycleStrokeWidth: {},
            onUndo: {},
            onRedo: {}
        ))
        toolbar.apply(state: AnnotationToolbarState(isEnabled: true, activeTool: .brush, color: .black, outlineColor: nil))
        toolbar.stepOutlineColor(by: 1)
        #expect(scrolledOutlines.last == .white)

        let popover = AnnotationOutlinePopoverView()
        popover.applyOutlineColor(.white)
        popover.layoutSubtreeIfNeeded()
        #expect(popover.frame.size == AnnotationOutlinePopoverView.preferredPanelSize)
        // 验证 9 个外描边预设按钮严格不重叠且全部位于子面板边界内
        func collectButtons(in view: NSView) -> [NSButton] {
            var result: [NSButton] = []
            for sub in view.subviews {
                if let btn = sub as? NSButton { result.append(btn) }
                result.append(contentsOf: collectButtons(in: sub))
            }
            return result
        }
        let outlineBtns = collectButtons(in: popover)
            .map { popover.convert($0.bounds, from: $0) }
            .sorted { $0.minX < $1.minX }
        #expect(outlineBtns.count == 9)
        for i in 0..<(outlineBtns.count - 1) {
            #expect(outlineBtns[i].maxX + 1.0 < outlineBtns[i + 1].minX)
        }
        if let first = outlineBtns.first, let last = outlineBtns.last {
            #expect(first.minX >= 8)
            #expect(last.maxX <= popover.bounds.maxX - 8)
        }
    }

    @Test("批注支持 360° 自由旋转（含 Shift 15° 吸附、90° 磁吸、旋转态精准命中与缩放、Retina 导出与主操作栏滚轮选块）")
    @MainActor
    func annotationRotationAndMainToolbarWheelSelection() throws {
        _ = NSApplication.shared

        // 1. 矩形 360° 旋转、Shift 15° 步进吸附、双击归零与旋转态精准逆变换命中
        let canvasBounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        var session = AnnotationSession()
        session.selectTool(.rectangle)
        session.color = .red
        session.strokeWidth = .medium
        session.beginStroke(at: CGPoint(x: 100, y: 100))
        session.updateStroke(to: CGPoint(x: 200, y: 140)) // 中心 (150, 120), 宽 100 高 40
        #expect(session.endStroke() == true)

        let rectItem = try #require(session.selectedItem)
        let stem = try #require(AnnotationHitTester.rotateStemEndpoints(for: rectItem))
        #expect(AnnotationHitTester.hitTestHandle(for: rectItem, at: stem.handle) == .rotate)

        // 从顶部旋转柄 (150, 162) 拖到正右方 (200, 120) -> 顺时针 -90° (-π/2)
        #expect(session.beginResizeSelected(handle: .rotate, at: stem.handle) == true)
        #expect(session.isRotatingSelection == true)
        #expect(session.updateRotateSelected(to: CGPoint(x: 200, y: 120), constrain: false) == true)
        #expect(session.activeRotationDegrees == -90)
        #expect(session.endTransformSelected() == true)

        let rotated = try #require(session.selectedItem)
        #expect(abs(rotated.rotation - (-.pi * 0.5)) < 0.01)
        // 旋转 -90° 后矩形变成竖直（宽 40 高 100，中心 (150, 120)），顶部中点移至 (150, 170) 而非 (150, 140)
        #expect(AnnotationHitTester.containsPoint(in: rotated, point: CGPoint(x: 150, y: 170), preferBoundingBox: false) == true)
        #expect(AnnotationHitTester.containsPoint(in: rotated, point: CGPoint(x: 100, y: 120), preferBoundingBox: false) == false)

        // 旋转态拖拽左下角手柄，对角右上角锚点在世界坐标中保持纹丝不动
        let handlesBefore = AnnotationHitTester.controlHandles(for: rotated)
        let topRightBefore = try #require(handlesBefore.first(where: { $0.handle == .topRight })?.point)
        let bottomLeftBefore = try #require(handlesBefore.first(where: { $0.handle == .bottomLeft })?.point)
        #expect(session.beginResizeSelected(handle: .bottomLeft, at: bottomLeftBefore) == true)
        #expect(session.updateResizeSelected(
            to: CGPoint(x: bottomLeftBefore.x - 15, y: bottomLeftBefore.y - 20),
            constrain: false,
            within: canvasBounds
        ) == true)
        #expect(session.endTransformSelected() == true)
        let handlesAfter = AnnotationHitTester.controlHandles(for: try #require(session.selectedItem))
        let topRightAfter = try #require(handlesAfter.first(where: { $0.handle == .topRight })?.point)
        #expect(hypot(topRightAfter.x - topRightBefore.x, topRightAfter.y - topRightBefore.y) < 0.5)

        // 双击旋转柄一键归零 + 撤销还原
        #expect(session.resetRotationSelected() == true)
        #expect(abs(try #require(session.selectedItem).rotation) < 1e-5)
        #expect(session.undo() == true)
        #expect(abs(try #require(session.selectedItem).rotation - (-.pi * 0.5)) < 0.01)

        // 1.5 悬停顶部旋转锚点滚轮旋转：默认 5° 对齐步进、Shift 15°、Option 1°、触控板平滑连续旋转且多格合并为单步撤销
        #expect(session.resetRotationSelected() == true)
        #expect(session.rotateSelectedByWheel(delta: 1, isPrecise: false) == true)
        #expect(session.selectedRotationDegrees == 5)
        #expect(session.rotateSelectedByWheel(delta: 1, isPrecise: false) == true)
        #expect(session.selectedRotationDegrees == 10)
        // Shift 15° 整档步进（10° 向上对齐至 15°）
        #expect(session.rotateSelectedByWheel(delta: 1, isPrecise: false, constrain: true) == true)
        #expect(session.selectedRotationDegrees == 15)
        // Option 1° 微调（15° 向下微调至 14°），再普通向下滚直接整档对齐回 10°
        #expect(session.rotateSelectedByWheel(delta: -1, isPrecise: false, fine: true) == true)
        #expect(session.selectedRotationDegrees == 14)
        #expect(session.rotateSelectedByWheel(delta: -1, isPrecise: false) == true)
        #expect(session.selectedRotationDegrees == 10)
        // 连续多次滚轮合并为单条撤销记录，一次 ⌘Z 直接回到 0°
        #expect(session.undo() == true)
        #expect(session.selectedRotationDegrees == 0)
        // 触控板连续精确滚动
        #expect(session.rotateSelectedByWheel(delta: 10, isPrecise: true) == true)
        #expect((session.selectedRotationDegrees ?? 0) > 0)

        // 2. 旋转 90° 的实心画笔横线在 Retina 导出中变成竖线
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var darkPixels = [UInt8](repeating: 20, count: 200 * 200 * 4)
        for i in stride(from: 3, to: darkPixels.count, by: 4) { darkPixels[i] = 255 }
        let darkCtx = CGContext(
            data: &darkPixels,
            width: 200,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 200 * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let rotatedBrush = AnnotationItem.brush(
            samples: [
                AnnotationBrushSample(point: CGPoint(x: 60, y: 100), timestamp: 0),
                AnnotationBrushSample(point: CGPoint(x: 140, y: 100), timestamp: 0.2),
            ],
            color: .red,
            width: .thick,
            rotation: .pi * 0.5
        )
        let exported = try #require(AnnotationCompositor.render(
            annotations: [rotatedBrush],
            onto: darkCtx.makeImage()!,
            selectionInView: CGRect(x: 0, y: 0, width: 200, height: 200),
            viewSize: CGSize(width: 200, height: 200)
        ))
        // 旋转 90° 后竖直覆盖 (100, 70)，原水平位置 (70, 100) 不再有红色
        let verticalPx = Self.samplePixel(in: exported, x: 100, yFromTop: 70)
        let oldHorizontalPx = Self.samplePixel(in: exported, x: 70, yFromTop: 100)
        #expect(verticalPx.r > 200)
        #expect(oldHorizontalPx.r < 45)

        // 3. 主操作栏（贴图/长截屏/录屏/识字/批注/复制）悬停滚轮逐格高亮与原地触发
        var triggeredActions: [String] = []
        let mainBar = SelectionToolbarView(callbacks: .init(
            onToggleAnnotation: { triggeredActions.append("annotate") },
            onScrollCapture: { triggeredActions.append("scroll") },
            onRecordScreen: { triggeredActions.append("record") },
            onRecognizeText: { triggeredActions.append("ocr") },
            onCopy: { triggeredActions.append("copy") },
            onPin: { triggeredActions.append("pin") },
            onCancel: {},
            onCornerScroll: { _, _ in },
            onCornerCycle: {}
        ))
        mainBar.stepHighlightedAction(by: 1) // 第 0 项：贴图
        mainBar.stepHighlightedAction(by: 1) // 第 1 项：长截屏
        mainBar.stepHighlightedAction(by: 1) // 第 2 项：录屏
        #expect(mainBar.triggerWheelHighlightedAction() == true)
        #expect(triggeredActions == ["record"])
    }

    @Test("AnnotationSettings 持久化记忆上次工具、自定义颜色、粗细与外描边，并向后兼容旧版 config.json")
    func annotationSettingsPersistenceAndRestore() throws {
        let customFill = AnnotationColor(r: 0.20, g: 0.80, b: 0.60)
        let customOutline = AnnotationColor(r: 1.00, g: 1.00, b: 1.00)

        var session = AnnotationSession()
        session.selectTool(.text)
        _ = session.applyColor(customFill)
        session.strokeWidth = AnnotationStrokeWidth(points: 9.5)
        _ = session.applyOutlineColor(customOutline)
        _ = session.applyOutlineWidth(AnnotationOutlineWidth(points: 4.5))

        let saved = session.persistedSettings
        let data = try JSONEncoder().encode(saved)
        let decoded = try JSONDecoder().decode(AnnotationSettings.self, from: data)
        #expect(decoded == saved)

        // 下一次截图重新构造 AnnotationSession 时完整恢复上次所有配置
        let restored = AnnotationSession(settings: decoded)
        #expect(restored.activeTool == .text)
        #expect(restored.color.isApproximatelyEqual(to: customFill, tolerance: 0.01))
        #expect(restored.strokeWidth.strokePoints == 9.5)
        #expect(restored.outlineColor?.isApproximatelyEqual(to: customOutline, tolerance: 0.01) == true)
        #expect(restored.outlineWidth.points == 4.5)

        // 旧版无 annotation 字段的 config.json 解码自动回退默认值
        let legacyJSON = Data("{\"schemaVersion\":1}".utf8)
        let legacySettings = try JSONDecoder().decode(TeiSettings.self, from: legacyJSON)
        #expect(legacySettings.annotation == .default)
    }

    @MainActor
    @Test("行内大号中文实时外描边与主色严格对齐（双 NSLayoutManager 零偏移），且文字缩放居中不漂移")
    func liveTextOutlinePixelAlignmentAndCenterPinnedScaling() throws {
        // 1. 像素级实测：24px 大号中文「突然饿」+ 黄色主色 + 红色 5px 外描边，上下左右描边边距严格对称（消除 5px 错位）
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 220)
        let editor = AnnotationTextEditor(
            anchorTopLeft: CGPoint(x: 40, y: 170),
            within: bounds,
            color: .yellow,
            strokeWidth: AnnotationStrokeWidth(points: 24.0),
            outlineColor: .red,
            outlineWidth: AnnotationOutlineWidth(points: 5.0),
            initialText: "突然饿",
            onCommit: { _, _ in },
            onCancel: {}
        )
        let hostWindow = NSWindow(
            contentRect: bounds,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        hostWindow.contentView?.addSubview(editor)
        editor.layoutSubtreeIfNeeded()

        let tv = try #require(editor.subviews.compactMap { $0 as? NSTextView }.first)
        let w = max(1, Int(ceil(tv.bounds.width)))
        let h = max(1, Int(ceil(tv.bounds.height)))
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        let gctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.current = gctx
        tv.displayIgnoringOpacity(tv.bounds, in: gctx)
        NSGraphicsContext.restoreGraphicsState()

        var yMinX = Int.max, yMinY = Int.max, yMaxX = -1, yMaxY = -1
        var rMinX = Int.max, rMinY = Int.max, rMaxX = -1, rMaxY = -1
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.5 else { continue }
                if c.redComponent > 0.75 && c.greenComponent > 0.65 && c.blueComponent < 0.25 {
                    yMinX = min(yMinX, x); yMinY = min(yMinY, y); yMaxX = max(yMaxX, x); yMaxY = max(yMaxY, y)
                } else if c.redComponent > 0.65 && c.greenComponent < 0.35 && c.blueComponent < 0.35 {
                    rMinX = min(rMinX, x); rMinY = min(rMinY, y); rMaxX = max(rMaxX, x); rMaxY = max(rMaxY, y)
                }
            }
        }
        #expect(yMaxX > yMinX && rMaxX > rMinX)
        let marginLeft = yMinX - rMinX
        let marginRight = rMaxX - yMaxX
        let marginTop = yMinY - rMinY
        let marginBottom = rMaxY - yMaxY
        #expect(marginTop >= 3 && marginBottom >= 3)
        #expect(abs(marginTop - marginBottom) <= 1)
        #expect(abs(marginLeft - marginRight) <= 1)

        // 2. 文字缩放严格锚定几何中心（即使处于旋转 35° 状态也围绕中心对称呼吸，不向右下漂移）
        var session = AnnotationSession()
        session.selectTool(.text)
        session.strokeWidth = AnnotationStrokeWidth(points: 8.0)
        #expect(session.commitText("突然饿", at: CGPoint(x: 120, y: 140)) == true)
        #expect(session.rotateSelectedByWheel(delta: 1, isPrecise: false, constrain: true) == true) // 15°
        let itemBefore = try #require(session.selectedItem)
        let pivotBefore = AnnotationHitTester.rotationPivot(of: itemBefore)

        // 触控板支持 0.5pt 更细腻步进，Option + 鼠标滚轮也支持 0.5pt 微调
        #expect(session.adjustStrokeWidth(delta: 7, isPrecise: true) == true) // 7 * 0.085 = 0.595 -> +0.5pt
        #expect(session.strokeWidth.strokePoints == 8.5)
        #expect(session.adjustStrokeWidth(delta: 1, isPrecise: false, fine: true) == true) // +0.5pt
        #expect(session.strokeWidth.strokePoints == 9.0)
        for _ in 0..<6 {
            _ = session.adjustStrokeWidth(delta: 1, isPrecise: false)
        }
        let itemAfter = try #require(session.selectedItem)
        let pivotAfter = AnnotationHitTester.rotationPivot(of: itemAfter)
        #expect(hypot(pivotAfter.x - pivotBefore.x, pivotAfter.y - pivotBefore.y) < 0.6)

        // 3. 缩放带外描边的文字时，外描边厚度随字号严格等比缩放（缩小不堵死字内空隙，再放大回原字号精准无损还原）
        var outlineSession = AnnotationSession()
        outlineSession.selectTool(.text)
        outlineSession.strokeWidth = AnnotationStrokeWidth(points: 24.0) // fontSize = 55.2pt
        _ = outlineSession.applyOutlineColor(.red)
        _ = outlineSession.applyOutlineWidth(AnnotationOutlineWidth(points: 8.0))
        #expect(outlineSession.commitText("突然饿", at: CGPoint(x: 100, y: 160)) == true)
        let bigItem = try #require(outlineSession.selectedItem)
        let initialRatio = bigItem.outlineWidth.points / bigItem.strokeWidth.fontSizePoints

        // 连续向下滚 20 格缩到 4px（fontSize = 19.2pt）
        for _ in 0..<20 {
            _ = outlineSession.adjustStrokeWidth(delta: -1, isPrecise: false)
        }
        let smallItem = try #require(outlineSession.selectedItem)
        #expect(smallItem.strokeWidth.strokePoints == 4.0)
        let shrunkRatio = smallItem.outlineWidth.points / smallItem.strokeWidth.fontSizePoints
        #expect(abs(shrunkRatio - initialRatio) < 0.005)
        #expect(smallItem.outlineWidth.points < 3.0) // 绝不卡死在 8px 糊死文字间隙

        // 再滚 20 格放回 24px，外描边精准无损回到 8.0pt，且一次 ⌘Z 同步恢复原字号与原描边
        for _ in 0..<20 {
            _ = outlineSession.adjustStrokeWidth(delta: 1, isPrecise: false)
        }
        let restoredBig = try #require(outlineSession.selectedItem)
        #expect(restoredBig.strokeWidth.strokePoints == 24.0)
        #expect(abs(restoredBig.outlineWidth.points - 8.0) < 0.08)

        #expect(outlineSession.undo() == true)
        let undone = try #require(outlineSession.selectedItem)
        #expect(undone.strokeWidth.strokePoints == 24.0)
        #expect(undone.outlineWidth.points == 8.0)
    }

    @MainActor
    @Test("荧光笔支持 Shift 直线与深浅背景通透导出，序号标号支持递增/撤销续号、水滴指向拖拽、改号、反差字色与 Retina 导出")
    func highlighterAndCounterBadgeFullPipeline() throws {
        let canvasBounds = CGRect(x: 0, y: 0, width: 320, height: 220)

        // 1. 荧光笔：外描边禁用而颜色盘与不透明度可用；支持 Shift 360° 任意角度笔直直线（±4° 水平/竖直轻磁吸）
        var session = AnnotationSession()
        session.selectTool(.highlighter)
        #expect(session.toolbarState.colorControlsEnabled == true)
        #expect(session.toolbarState.outlineControlsEnabled == false)
        #expect(session.toolbarState.opacityControlsEnabled == true)
        _ = session.applyColor(.yellow)

        // 1a. 接近水平（2.4° < 4°）轻度磁吸为严格水平直线
        session.beginStroke(at: CGPoint(x: 40, y: 150))
        session.updateStroke(to: CGPoint(x: 180, y: 156), constrain: true)
        #expect(session.endStroke() == true)
        #expect(session.items.count == 1)
        if case .highlighter(let pts, let c, _, let op) = session.items[0].kind {
            #expect(pts.count == 2)
            #expect(abs(pts[0].y - pts[1].y) < 0.01)
            #expect(c == .yellow)
            #expect(op == .default)
        } else {
            Issue.record("预期荧光笔图元")
        }
        #expect(AnnotationHitTester.containsPoint(in: session.items[0], point: CGPoint(x: 110, y: 150), preferBoundingBox: false) == true)

        // 1b. 任意斜角（~25°）按住 Shift 直接拉出精确斜向直线，不再被生硬卡死到 0° / 45°
        let slantStart = CGPoint(x: 30, y: 100)
        let slantEnd = CGPoint(x: 150, y: 156) // atan2(56, 120) ≈ 25.0°
        session.beginStroke(at: slantStart)
        session.updateStroke(to: slantEnd, constrain: true)
        #expect(session.endStroke() == true)
        if case .highlighter(let slantPts, _, _, _) = session.items[1].kind {
            #expect(slantPts.count == 2)
            #expect(hypot(slantPts[1].x - slantEnd.x, slantPts[1].y - slantEnd.y) < 0.01)
        } else {
            Issue.record("预期 25° 任意斜角直线荧光笔")
        }

        // 1c. 荧光笔不透明度可调（10%–90%）、选中后实时改透明度合并单步撤销，且配置持久化
        let hlID = session.items[1].id
        session.selectItem(id: hlID)
        #expect(session.applyHighlighterOpacity(AnnotationHighlighterOpacity(alpha: 0.70), coalesceUndo: true) == true)
        #expect(session.applyHighlighterOpacity(AnnotationHighlighterOpacity(alpha: 0.80), coalesceUndo: true) == true)
        #expect(session.selectedItem?.highlighterOpacity?.displayPercent == 80)
        #expect(session.undo() == true)
        #expect(session.selectedItem?.highlighterOpacity?.displayPercent == 38)
        #expect(session.adjustHighlighterOpacity(delta: 1, isPrecise: false) == true)
        #expect(session.selectedItem?.highlighterOpacity?.displayPercent == 45)
        let savedHL = session.persistedSettings
        let decodedHL = try JSONDecoder().decode(AnnotationSettings.self, from: try JSONEncoder().encode(savedHL))
        #expect(decodedHL.resolvedHighlighterOpacity.displayPercent == 45)

        // 1d. 液态玻璃不透明度子面板零布局歧义
        let opacityPopover = AnnotationOpacityPopoverView(
            frame: CGRect(origin: .zero, size: AnnotationOpacityPopoverView.preferredPanelSize)
        )
        opacityPopover.apply(opacity: AnnotationHighlighterOpacity(alpha: 0.65), tintColor: .yellow)
        opacityPopover.layoutSubtreeIfNeeded()
        #expect(opacityPopover.hasAmbiguousLayout == false)

        // 2. 序号标号：连续单击自动 1 -> 2 -> 3，撤销 3 后自动续接 3；按住拖拽拉出水滴指向尖角
        session.selectTool(.counter)
        #expect(session.toolbarState.outlineControlsEnabled == true)
        #expect(session.nextCounterNumber == 1)

        // 单击盖 1（纯正圆，无尖角）
        session.beginStroke(at: CGPoint(x: 60, y: 80))
        #expect(session.endStroke() == true)
        #expect(session.selectedItem?.counterNumber == 1)
        #expect(session.nextCounterNumber == 2)

        // 按住拖拽拉出水滴指向尖角盖 2
        session.beginStroke(at: CGPoint(x: 150, y: 80))
        session.updateStroke(to: CGPoint(x: 210, y: 84), constrain: true) // Shift 锁定水平指向
        #expect(session.endStroke() == true)
        let badge2 = try #require(session.selectedItem)
        #expect(badge2.counterNumber == 2)
        if case .counter(let c2, _, let tail2, _, _, _, _) = badge2.kind {
            let t = try #require(tail2)
            #expect(abs(t.y - c2.y) < 0.01)
            #expect(t.x > c2.x + 40)
        } else {
            Issue.record("预期带指向尖角的序号标号")
        }

        // 撤销 2 后下一次自动续接 2（不跳号）
        #expect(session.undo() == true)
        #expect(session.nextCounterNumber == 2)
        #expect(session.redo() == true)
        #expect(session.nextCounterNumber == 3)
        session.selectItem(id: badge2.id)

        // 拖拽尖角控制手柄二次改指向 & 拖回圆心收起尖角
        let handles2 = AnnotationHitTester.controlHandles(for: try #require(session.selectedItem))
        let tailHandlePt = try #require(handles2.first(where: { $0.handle == .counterTail })?.point)
        #expect(session.beginResizeSelected(handle: .counterTail, at: tailHandlePt) == true)
        #expect(session.updateResizeSelected(to: CGPoint(x: 150, y: 145), constrain: true, within: canvasBounds) == true)
        #expect(session.endTransformSelected() == true)
        if case .counter(_, _, let movedTail, _, _, _, _) = session.selectedItem?.kind {
            let mt = try #require(movedTail)
            #expect(abs(mt.x - 150) < 0.5 && mt.y > 135)
        }

        // 修改标号数字（1–99）合并单步撤销，且支持外描边同比缩放
        #expect(session.adjustSelectedCounterNumber(delta: 5) == true)
        #expect(session.adjustSelectedCounterNumber(delta: 3) == true)
        #expect(session.selectedItem?.counterNumber == 10)
        #expect(session.undo() == true)
        #expect(session.selectedItem?.counterNumber == 2)

        _ = session.applyOutlineColor(.white)
        _ = session.applyOutlineWidth(AnnotationOutlineWidth(points: 4.0))
        let outlineBefore = try #require(session.selectedItem?.outlineWidth.points)
        for _ in 0..<6 { _ = session.adjustStrokeWidth(delta: 1, isPrecise: false) }
        let outlineAfter = try #require(session.selectedItem?.outlineWidth.points)
        #expect(outlineAfter > outlineBefore)

        // 浅黄/白底自动配深炭黑字色，红/黑底自动配纯白字色
        #expect(AnnotationColor.yellow.preferredContrastingTextColor == .black)
        #expect(AnnotationColor.white.preferredContrastingTextColor == .black)
        #expect(AnnotationColor.red.preferredContrastingTextColor == .white)
        #expect(AnnotationColor.black.preferredContrastingTextColor == .white)

        // 3. 2x Retina 导出像素级验证（深灰背景上黄色荧光笔半透明高亮 + 红色标号实心覆盖 + 居中白字）
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var darkPixels = [UInt8](repeating: 32, count: 320 * 220 * 4)
        for i in stride(from: 3, to: darkPixels.count, by: 4) { darkPixels[i] = 255 }
        let darkImage = CGContext(
            data: &darkPixels,
            width: 320,
            height: 220,
            bitsPerComponent: 8,
            bytesPerRow: 320 * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!.makeImage()!

        let hlLow = AnnotationItem.highlighter(
            points: [CGPoint(x: 40, y: 160), CGPoint(x: 160, y: 160)],
            color: .yellow,
            width: .thick,
            opacity: AnnotationHighlighterOpacity(alpha: 0.25)
        )
        let hlHigh = AnnotationItem.highlighter(
            points: [CGPoint(x: 40, y: 110), CGPoint(x: 160, y: 110)],
            color: .yellow,
            width: .thick,
            opacity: AnnotationHighlighterOpacity(alpha: 0.80)
        )
        let counterItem = AnnotationItem.counter(
            center: CGPoint(x: 220, y: 110),
            number: 1,
            tailPoint: CGPoint(x: 270, y: 110),
            color: .red,
            width: AnnotationStrokeWidth(points: 10.0)
        )
        let exported = try #require(AnnotationCompositor.render(
            annotations: [hlLow, hlHigh, counterItem],
            onto: darkImage,
            selectionInView: canvasBounds,
            viewSize: canvasBounds.size
        ))

        // 深灰底(32,32,32) 上叠 25% vs 80% 黄色荧光笔 -> 高不透明度明显更亮，且二者均保留底图半透明层次
        let hlLowPx = Self.samplePixel(in: exported, x: 100, yFromTop: 60)
        let hlHighPx = Self.samplePixel(in: exported, x: 100, yFromTop: 110)
        #expect(hlLowPx.r > 65 && hlLowPx.r < 120)
        #expect(hlHighPx.r > 185 && hlHighPx.r > hlLowPx.r + 80)

        // 红色标号圆身、细直引线与目标锚点圆点（`● ──── ①`）均精准着色，且引线上下两侧保持清爽不肥大
        let badgeEdgePx = Self.samplePixel(in: exported, x: 208, yFromTop: 110)
        let badgeStemPx = Self.samplePixel(in: exported, x: 252, yFromTop: 110)
        let badgeDotPx = Self.samplePixel(in: exported, x: 270, yFromTop: 110)
        let aboveStemPx = Self.samplePixel(in: exported, x: 252, yFromTop: 100)
        #expect(badgeEdgePx.r > 200 && badgeEdgePx.g < 90)
        #expect(badgeStemPx.r > 200 && badgeStemPx.g < 90)
        #expect(badgeDotPx.r > 200 && badgeDotPx.g < 90)
        #expect(aboveStemPx.r < 60 && aboveStemPx.g < 60)

        // GPU 增量图层控制器与 10 工具栏均可正常初始化、渲染草稿与提交态
        let layerCtrl = AnnotationLayerController(snapshotImage: darkImage, scaleFactor: 2.0)
        layerCtrl.updateBounds(canvasBounds)
        layerCtrl.updateDraft(hlLow)
        layerCtrl.updateDraft(counterItem)
        layerCtrl.syncCommitted(items: [hlLow, hlHigh, counterItem])
        layerCtrl.updateSelectionOverlay(selectedItem: counterItem)
        #expect(AnnotationTool.allCases.count == 10)
    }

    @MainActor
    @Test("可选区域放大镜支持框选放大、取景框与放大窗独立拖缩、滚轮变倍、2x 导出验证及紧凑一级栏")
    func magnifierLoupeInteractionsExportAndCompactToolbar() throws {
        let canvasBounds = CGRect(x: 0, y: 0, width: 460, height: 320)
        var session = AnnotationSession()
        session.selectTool(.magnifier)
        _ = session.applyColor(.blue)
        _ = session.applyOutlineColor(.white)
        #expect(AnnotationTool.magnifier.symbolName == "magnifyingglass")

        // 1. 框选 (40, 50) -> (120, 90) 作为取景区域，自动在不遮挡处生成放大特写卡并选中
        session.beginStroke(at: CGPoint(x: 40, y: 50), within: canvasBounds)
        session.updateStroke(to: CGPoint(x: 120, y: 90), within: canvasBounds)
        #expect(session.endStroke(at: CGPoint(x: 120, y: 90), within: canvasBounds) == true)
        guard let item1 = session.selectedItem,
              case .magnifier(let src1, let lens1, let zoom1, let ratio1, _, _, _, _) = item1.kind else {
            Issue.record("预期生成并选中可选区域放大镜图元")
            return
        }
        #expect(abs(ratio1 - AnnotationItem.defaultMagnifierCornerRatio) < 0.01)
        #expect(abs(src1.minX - 40) < 0.5 && abs(src1.minY - 50) < 0.5)
        #expect(abs(src1.width - 80) < 0.5 && abs(src1.height - 40) < 0.5)
        #expect(zoom1 >= AnnotationItem.minMagnifierZoom && zoom1 <= AnnotationItem.defaultMagnifierZoom)
        let layout1 = AnnotationPathBuilder.magnifierLayout(sourceRect: src1, lensCenter: lens1, zoom: zoom1)
        #expect(!layout1.lensRect.intersects(src1))
        #expect(layout1.connectorStart != nil && layout1.connectorEnd != nil)

        // 控制柄包含 4 个取景框角柄 + 4 个特写窗角柄，不含旋转天线
        let handles = AnnotationHitTester.controlHandles(for: item1)
        #expect(handles.filter { [.magnifierSourceTopLeft, .magnifierSourceTopRight, .magnifierSourceBottomRight, .magnifierSourceBottomLeft].contains($0.handle) }.count == 4)
        #expect(handles.filter { [.topLeft, .topRight, .bottomRight, .bottomLeft].contains($0.handle) }.count == 4)
        #expect(AnnotationHitTester.rotateStemEndpoints(for: item1) == nil)

        // 2. 拖动特写窗只移放大卡，取景框纹丝不动；拖动取景框只漫游取景源，放大卡不动；按住 Option 整体平移
        #expect(session.beginMoveSelected(at: lens1) == true)
        #expect(session.updateMoveSelected(to: CGPoint(x: lens1.x + 30, y: lens1.y + 10), within: canvasBounds, moveWholeMagnifier: false) == true)
        #expect(session.endTransformSelected() == true)
        guard case .magnifier(let afterLensMoveSrc, let afterLensMoveCenter, _, _, _, _, _, _) = session.selectedItem?.kind else {
            Issue.record("拖拽特写窗后应保持放大镜类型")
            return
        }
        #expect(afterLensMoveSrc == src1)
        #expect(abs(afterLensMoveCenter.x - (lens1.x + 30)) < 1.0)

        let srcMid = CGPoint(x: afterLensMoveSrc.midX, y: afterLensMoveSrc.midY)
        #expect(session.beginMoveSelected(at: srcMid) == true)
        #expect(session.updateMoveSelected(to: CGPoint(x: srcMid.x + 20, y: srcMid.y + 15), within: canvasBounds, moveWholeMagnifier: false) == true)
        #expect(session.endTransformSelected() == true)
        guard case .magnifier(let pannedSrc, let stayedLens, _, _, _, _, _, _) = session.selectedItem?.kind else {
            Issue.record("拖拽取景框后应保持放大镜类型")
            return
        }
        #expect(abs(pannedSrc.minX - (src1.minX + 20)) < 0.5)
        #expect(stayedLens == afterLensMoveCenter)

        #expect(session.beginMoveSelected(at: stayedLens) == true)
        #expect(session.updateMoveSelected(to: CGPoint(x: stayedLens.x + 10, y: stayedLens.y - 10), within: canvasBounds, moveWholeMagnifier: true) == true)
        #expect(session.endTransformSelected() == true)
        if case .magnifier(let wholeSrc, let wholeLens, _, _, _, _, _, _) = session.selectedItem?.kind {
            #expect(abs(wholeSrc.minX - (pannedSrc.minX + 10)) < 0.5)
            #expect(abs(wholeLens.x - (stayedLens.x + 10)) < 0.5)
        }

        // 3. 拖拽取景框右上角缩放取景区域；拖拽特写窗右上角实时调节放大倍率（且同步暴露 activeMagnifierZoom HUD）
        if case .magnifier(let curSrc, _, _, _, _, _, _, _) = session.selectedItem?.kind {
            #expect(session.beginResizeSelected(handle: .magnifierSourceTopRight, at: CGPoint(x: curSrc.maxX, y: curSrc.maxY)) == true)
            #expect(session.updateResizeSelected(to: CGPoint(x: curSrc.minX + 100, y: curSrc.minY + 50), within: canvasBounds) == true)
            #expect(session.endTransformSelected() == true)
            if case .magnifier(let resizedSrc, _, _, _, _, _, _, _) = session.selectedItem?.kind {
                #expect(abs(resizedSrc.width - 100) < 0.5 && abs(resizedSrc.height - 50) < 0.5)
            }
        }

        if case .magnifier(let curSrc, let curLens, let curZoom, let curRatio, _, _, _, _) = session.selectedItem?.kind {
            let arcInsetFactor: CGFloat = 1.0 - 0.70710678
            let startInset = min(curSrc.width, curSrc.height) * curZoom * 0.5 * curRatio * arcInsetFactor
            let targetInset = min(curSrc.width, curSrc.height) * 3.0 * 0.5 * curRatio * arcInsetFactor
            #expect(session.beginResizeSelected(
                handle: .topRight,
                at: CGPoint(x: curLens.x + curSrc.width * curZoom * 0.5 - startInset, y: curLens.y + curSrc.height * curZoom * 0.5 - startInset)
            ) == true)
            #expect(session.updateResizeSelected(
                to: CGPoint(x: curLens.x + curSrc.width * 1.5 - targetInset, y: curLens.y + curSrc.height * 1.5 - targetInset),
                within: canvasBounds
            ) == true)
            #expect(session.activeMagnifierZoom != nil)
            #expect(session.endTransformSelected() == true)
            #expect(abs((session.selectedItem?.magnifierZoom ?? 0) - 3.0) < 0.05)
        }

        // 3.5 双区滚轮调节放大镜圆角率（取景框滚轮：0.0 直角 ↔ 0.28 圆角 ↔ 1.0 满圆），支持合并单步 ⌘Z 撤销、45° 弧边手柄与持久化配置
        #expect(abs((session.selectedItem?.magnifierCornerRatio ?? 0) - AnnotationItem.defaultMagnifierCornerRatio) < 0.01)
        // 连续滚轮调满至 1.0（满圆），并验证合并单步撤销
        for _ in 0..<10 {
            _ = session.adjustSelectedMagnifierCornerRatio(delta: 1, isPrecise: false)
        }
        #expect(abs((session.selectedItem?.magnifierCornerRatio ?? 0) - 1.0) < 0.01)
        #expect(abs(session.persistedSettings.magnifierCornerRatio - 1.0) < 0.01)
        if let circleItem = session.selectedItem,
           case .magnifier(let cSrc, let cLens, let cZoom, let cRatio, _, _, _, _) = circleItem.kind {
            let circleLayout = AnnotationPathBuilder.magnifierLayout(
                sourceRect: cSrc,
                lensCenter: cLens,
                zoom: cZoom,
                cornerRatio: cRatio
            )
            #expect(circleLayout.isFullRound)
            let circleHandles = AnnotationHitTester.controlHandles(for: circleItem)
            let topRightLensHandle = try #require(circleHandles.first(where: { $0.handle == .topRight })?.point)
            let expectedX = circleLayout.lensRect.maxX - circleLayout.lensCornerRadius * (1.0 - 0.70710678)
            #expect(abs(topRightLensHandle.x - expectedX) < 0.5)
        }
        #expect(session.undo() == true)
        #expect(abs((session.selectedItem?.magnifierCornerRatio ?? 0) - AnnotationItem.defaultMagnifierCornerRatio) < 0.01)

        // 也可滚到底变成 0.0 纯直角矩形，或用双击/Tab 快捷切满圆
        for _ in 0..<5 {
            _ = session.adjustSelectedMagnifierCornerRatio(delta: -1, isPrecise: false)
        }
        #expect(abs((session.selectedItem?.magnifierCornerRatio ?? 1) - 0.0) < 0.01)
        #expect(session.toggleMagnifierRoundness() == true)
        #expect(abs((session.selectedItem?.magnifierCornerRatio ?? 0) - 1.0) < 0.01)
        #expect(session.undo() == true)
        #expect(session.undo() == true)
        #expect(abs((session.selectedItem?.magnifierCornerRatio ?? 0) - AnnotationItem.defaultMagnifierCornerRatio) < 0.01)

        // 4. 滚轮调节放大倍率（1.2× – 6.0×），连续滚动合并为单步撤销
        let zoomBefore = try #require(session.selectedItem?.magnifierZoom)
        #expect(session.adjustSelectedMagnifierZoom(delta: 1, isPrecise: false) == true)
        #expect(session.adjustSelectedMagnifierZoom(delta: 1, isPrecise: false) == true)
        let zoomAfter = try #require(session.selectedItem?.magnifierZoom)
        #expect(abs(zoomAfter - (zoomBefore + 0.4)) < 0.01)
        #expect(session.undo() == true)
        #expect(abs((session.selectedItem?.magnifierZoom ?? 0) - zoomBefore) < 0.01)

        // 5. 原地单击未拖框时自动生成 64×64 默认取景框并弹出特写卡片（保留所选圆形样式）
        session.beginStroke(at: CGPoint(x: 160, y: 120), within: canvasBounds)
        #expect(session.endStroke(at: CGPoint(x: 160, y: 120), within: canvasBounds) == true)
        if case .magnifier(let clickSrc, _, _, _, _, _, _, _) = session.selectedItem?.kind {
            #expect(abs(clickSrc.width - AnnotationItem.defaultMagnifierSourceSize) < 0.5)
            #expect(abs(clickSrc.height - AnnotationItem.defaultMagnifierSourceSize) < 0.5)
        } else {
            Issue.record("单击应生成默认 64×64 取景框的放大镜")
        }

        // 6. 像素级 2x Retina 导出验证：在 (60, 140) 处画亮绿方块，框选 (40, 120, 40, 40) 在 (280, 140) 放大 3.0×（120×120 卡片），
        // 确认放大卡中心与偏心处精准填满亮绿、边框呈蓝色
        let pixelW = Int(canvasBounds.width * 2)
        let pixelH = Int(canvasBounds.height * 2)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = try #require(CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        ctx.setFillColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        // 在视图 Y-up (60, 140) -> 像素坐标 (120, 280) 处画 16×16 亮绿方块
        ctx.setFillColor(red: 0.15, green: 0.92, blue: 0.25, alpha: 1.0)
        ctx.fill(CGRect(x: 112, y: 272, width: 16, height: 16))
        let baseImg = try #require(ctx.makeImage())

        let exportLoupe = AnnotationItem.magnifier(
            sourceRect: CGRect(x: 40, y: 120, width: 40, height: 40),
            lensCenter: CGPoint(x: 280, y: 140),
            zoom: 3.0,
            color: .blue,
            width: .medium,
            outlineColor: .white,
            outlineWidth: .default
        )
        let exported = try #require(AnnotationCompositor.render(
            annotations: [exportLoupe],
            onto: baseImg,
            selectionInView: canvasBounds,
            viewSize: canvasBounds.size
        ))
        // 视图 (280, 140) -> 2x top-down yFromTop = (320 - 140) * 2 = 360，x = 560
        let lensCenterPx = Self.samplePixel(in: exported, x: 560, yFromTop: 360)
        let lensExpandedPx = Self.samplePixel(in: exported, x: 576, yFromTop: 360)
        #expect(lensCenterPx.g > 190 && lensCenterPx.r < 90)
        #expect(lensExpandedPx.g > 190 && lensExpandedPx.r < 90)
        // 放大卡右缘 (280 + 60 = 340 -> x=680) 呈现蓝色边框
        let rimPx = Self.samplePixel(in: exported, x: 680, yFromTop: 360)
        #expect(rimPx.b > 170)

        // 圆形放大镜（cornerRatio = 1.0）2x Retina 导出验证：中心填满亮绿，但外接矩形四角外侧保持深灰底色不被裁成方形
        let circleLoupe = AnnotationItem.magnifier(
            sourceRect: CGRect(x: 40, y: 120, width: 40, height: 40),
            lensCenter: CGPoint(x: 280, y: 140),
            zoom: 3.0,
            cornerRatio: 1.0,
            color: .blue,
            width: .medium,
            outlineColor: nil,
            outlineWidth: .default
        )
        let exportedCircle = try #require(AnnotationCompositor.render(
            annotations: [circleLoupe],
            onto: baseImg,
            selectionInView: canvasBounds,
            viewSize: canvasBounds.size
        ))
        let circleCenterPx = Self.samplePixel(in: exportedCircle, x: 560, yFromTop: 360)
        // 外接正方形右上角 (280+56, 140+56) -> 距圆心 79pt > 半径 60pt，必须仍是深灰背景
        let outsideCircleCornerPx = Self.samplePixel(in: exportedCircle, x: 672, yFromTop: 248)
        #expect(circleCenterPx.g > 190 && circleCenterPx.r < 90)
        #expect(outsideCircleCornerPx.b < 70 && outsideCircleCornerPx.g < 70)

        // GPU 增量图层控制器支持圆角矩形与圆形放大镜的草稿、提交态、原地切换与选框手柄
        let layerCtrl = AnnotationLayerController(snapshotImage: baseImg, scaleFactor: 2.0)
        layerCtrl.updateBounds(canvasBounds)
        layerCtrl.updateDraft(exportLoupe)
        layerCtrl.updateDraft(circleLoupe)
        layerCtrl.updateDraft(nil)
        layerCtrl.syncCommitted(items: [exportLoupe])
        layerCtrl.syncCommitted(items: [circleLoupe])
        layerCtrl.updateSelectionOverlay(selectedItem: circleLoupe)

        // 7. 紧凑一级栏 + 精简二级样式栏尺寸与工具滚轮首尾循环验证
        var pickedTools: [AnnotationTool] = []
        let row1 = SelectionToolbarView(callbacks: .init(
            onSelectAnnotationTool: { pickedTools.append($0) },
            onScrollCapture: {},
            onRecordScreen: {},
            onRecognizeText: {},
            onCopy: {},
            onPin: {},
            onCancel: {},
            onCornerScroll: { _, _ in },
            onCornerCycle: {}
        ))
        let row2 = AnnotationToolbarView(callbacks: .init(
            onSelectColor: { _ in },
            onToggleColorPicker: {},
            onScrollStrokeWidth: { _, _ in },
            onCycleStrokeWidth: {},
            onUndo: {},
            onRedo: {}
        ))
        #expect(row1.preferredSize.height == 34)
        #expect(row1.preferredSize.width > 420 && row1.preferredSize.width < 680)
        #expect(row2.preferredSize.height == 34)
        #expect(row2.preferredSize.width > 280 && row2.preferredSize.width < 480)

        row1.updateAnnotationState(isEnabled: true, activeTool: .magnifier)
        row1.stepAnnotationTool(by: 1)
        #expect(pickedTools == [.select])

        // 8. 验证放大镜按钮图标在 @1x 外接屏与 @2x Retina 屏上均为严格 1:1 正圆（免疫 macOS 27 CoreGlyphs 1x 压扁 bug）
        let magBtn = LiquidGlassButton(
            symbolName: AnnotationTool.magnifier.symbolName,
            title: nil,
            toolTip: "Magnifier",
            height: 26,
            target: nil,
            action: #selector(NSObject.description)
        )
        let magImg = try #require(magBtn.image)
        for scale in [1, 2] {
            let pw = Int(magImg.size.width) * scale
            let ph = Int(magImg.size.height) * scale
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pw,
                pixelsHigh: ph,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            rep.size = magImg.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            magImg.draw(in: NSRect(origin: .zero, size: magImg.size))
            NSGraphicsContext.restoreGraphicsState()
            var minX = pw, maxX = -1, minY = ph, maxY = -1
            for y in 0..<ph {
                for x in 0..<pw {
                    if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.25 {
                        minX = min(minX, x); maxX = max(maxX, x)
                        minY = min(minY, y); maxY = max(maxY, y)
                    }
                }
            }
            let ratio = Double(maxX - minX + 1) / Double(max(1, maxY - minY + 1))
            #expect(abs(ratio - 1.0) <= 0.08)
        }
    }

    @MainActor
    @Test("中文输入法拼写拼音（markedText）与纯中文之间基线严格 0px 零跳动（不跳舞）")
    func chineseIMETypingHasZeroVerticalBounce() throws {
        let bounds = CGRect(x: 0, y: 0, width: 420, height: 220)
        let editor = AnnotationTextEditor(
            anchorTopLeft: CGPoint(x: 60, y: 160),
            within: bounds,
            color: .red,
            strokeWidth: AnnotationStrokeWidth(points: 12),
            outlineColor: .white,
            outlineWidth: AnnotationOutlineWidth(points: 4),
            initialText: "我的",
            onCommit: { _, _ in },
            onCancel: {}
        )
        let textView = try #require(editor.subviews.compactMap { $0 as? NSTextView }.first)
        let lm = try #require(textView.layoutManager)
        let tc = try #require(textView.textContainer)

        lm.ensureLayout(for: tc)
        let pureCJKFrame = editor.frame
        let pureCJKBaselineY = lm.location(forGlyphAt: 0).y
        let pureCJKLineHeight = lm.usedRect(for: tc).height

        // 模拟中文输入法输入未上屏拼音字母 "d"
        textView.setMarkedText("d", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 2, length: 0))
        lm.ensureLayout(for: tc)
        let markedFrame = editor.frame
        let markedBaselineY = lm.location(forGlyphAt: 0).y
        let markedLineHeight = lm.usedRect(for: tc).height

        // 模拟按空格确认上屏为纯中文 "我的的"
        textView.insertText("的", replacementRange: NSRange(location: 2, length: 1))
        lm.ensureLayout(for: tc)
        let committedEditFrame = editor.frame
        let committedEditBaselineY = lm.location(forGlyphAt: 0).y
        let committedEditLineHeight = lm.usedRect(for: tc).height

        // 无论纯中文还是混排拼音，输入框顶边、高度、行高与首字基线均严格 0.0pt 零抖动
        #expect(abs(pureCJKFrame.maxY - markedFrame.maxY) < 0.01)
        #expect(abs(pureCJKFrame.height - markedFrame.height) < 0.01)
        #expect(abs(pureCJKFrame.height - committedEditFrame.height) < 0.01)
        #expect(abs(pureCJKLineHeight - markedLineHeight) < 0.01)
        #expect(abs(pureCJKLineHeight - committedEditLineHeight) < 0.01)
        #expect(abs(pureCJKBaselineY - markedBaselineY) < 0.01)
        #expect(abs(pureCJKBaselineY - committedEditBaselineY) < 0.01)
    }

    @MainActor
    @Test("全屏幕无限制编辑：打字/绘图可自由突破选框，导出按白框裁剪且跨边界放大镜精确采样全屏原图")
    func fullScreenUnconstrainedEditingAndCrossBoundaryExport() throws {
        let displayBounds = CGRect(x: 0, y: 0, width: 1000, height: 400)
        let cropSelection = CGRect(x: 200, y: 100, width: 200, height: 200)

        // 1. 行内文字编辑器在白框右缘起写时，传入全屏 displayBounds 后自由向右突破白框而不被挤回框内
        let editor = AnnotationTextEditor(
            anchorTopLeft: CGPoint(x: 360, y: 240),
            within: displayBounds,
            color: .red,
            strokeWidth: AnnotationStrokeWidth(points: 10),
            initialText: "突破选区边界自由书写",
            onCommit: { _, _ in },
            onCancel: {}
        )
        #expect(editor.frame.maxX > cropSelection.maxX)
        #expect(editor.frame.minX >= 340)

        // 2. 在白框左侧外（x=50, y=200）放置亮绿像素块，并从白框外部框选放大，把特写窗拖入白框中心 (300, 200)
        let scale = 2
        let fullW = Int(displayBounds.width) * scale
        let fullH = Int(displayBounds.height) * scale
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let fullCtx = try #require(CGContext(
            data: nil,
            width: fullW,
            height: fullH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        fullCtx.setFillColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1.0)
        fullCtx.fill(CGRect(x: 0, y: 0, width: fullW, height: fullH))
        // 在白框之外的视图坐标 (50, 200) -> 像素 (100, 400) 绘制 20×20 亮绿目标
        fullCtx.setFillColor(red: 0.12, green: 0.94, blue: 0.24, alpha: 1.0)
        fullCtx.fill(CGRect(x: 90, y: 390, width: 20, height: 20))
        let fullImg = try #require(fullCtx.makeImage())

        // 裁剪出仅含深灰底色的选区局部图（400×400 px）
        let cropPxRect = CGRect(
            x: cropSelection.minX * CGFloat(scale),
            y: (displayBounds.height - cropSelection.maxY) * CGFloat(scale),
            width: cropSelection.width * CGFloat(scale),
            height: cropSelection.height * CGFloat(scale)
        )
        let croppedImg = try #require(fullImg.cropping(to: cropPxRect))

        let crossBoundaryLoupe = AnnotationItem.magnifier(
            sourceRect: CGRect(x: 30, y: 180, width: 40, height: 40),
            lensCenter: CGPoint(x: 300, y: 200),
            zoom: 2.5,
            cornerRatio: 1.0,
            color: .blue,
            width: .medium
        )
        let exported = try #require(AnnotationCompositor.render(
            annotations: [crossBoundaryLoupe],
            onto: croppedImg,
            selectionInView: cropSelection,
            viewSize: displayBounds.size,
            fullSnapshotImage: fullImg
        ))

        // 导出图尺寸严格等于白框裁剪尺寸（400×400 px），且正中心 (200, 200) 清晰呈现来自白框外部的亮绿放大像素
        #expect(exported.width == 400 && exported.height == 400)
        let centerPx = Self.samplePixel(in: exported, x: 200, yFromTop: 200)
        #expect(centerPx.g > 190 && centerPx.r < 90)
    }

    @MainActor
    @Test("选中模式拉框框选、Shift 加选/减选、⌘A 全选、成组拖动/微调、批量改色改粗细与一键删除撤销")
    func marqueeMultiSelectionGroupMoveStyleAndUndo() throws {
        let canvasBounds = CGRect(x: 0, y: 0, width: 600, height: 400)
        var session = AnnotationSession()
        session.toggleEnabled()

        // 1. 放置 3 个图元：左侧矩形 (40..100, 60..120)、中间对角箭头 (160,60)->(240,140)、右侧文字 (380, 260)
        session.selectTool(.rectangle)
        _ = session.applyColor(.red)
        session.beginStroke(at: CGPoint(x: 40, y: 60), within: canvasBounds)
        session.updateStroke(to: CGPoint(x: 100, y: 120), within: canvasBounds)
        #expect(session.endStroke() == true)
        let rectID = try #require(session.items.last?.id)

        session.selectTool(.arrow)
        _ = session.applyColor(.blue)
        session.beginStroke(at: CGPoint(x: 160, y: 60), within: canvasBounds)
        session.updateStroke(to: CGPoint(x: 240, y: 140), within: canvasBounds)
        #expect(session.endStroke() == true)
        let arrowID = try #require(session.items.last?.id)

        session.selectTool(.text)
        #expect(session.commitText("标签", at: CGPoint(x: 380, y: 260)) == true)
        let textID = try #require(session.items.last?.id)

        // 2. 切回选中模式，拉框仅覆盖左侧矩形与中间箭头（不含右侧文字）
        session.selectTool(.select)
        session.beginMarqueeSelection(at: CGPoint(x: 20, y: 40))
        session.updateMarqueeSelection(to: CGPoint(x: 220, y: 130))
        #expect(session.isMarqueeSelecting)
        #expect(session.selectedIDs == [rectID, arrowID])
        #expect(session.isMultiSelected)
        #expect(session.selectedID == nil) // 多选时不误暴露单选控制柄 ID
        session.endMarqueeSelection()
        #expect(!session.isMarqueeSelecting)
        #expect(session.selectedIDs == [rectID, arrowID])

        // 精确相交验证：拉框落在斜箭头包围盒的空白左上角 (160..180, 120..140) 不应误选斜箭头
        let arrowItem = try #require(session.items.first(where: { $0.id == arrowID }))
        #expect(!AnnotationHitTester.intersectsMarquee(CGRect(x: 160, y: 122, width: 16, height: 16), item: arrowItem))
        #expect(AnnotationHitTester.intersectsMarquee(CGRect(x: 195, y: 95, width: 12, height: 12), item: arrowItem))

        // 3. 成组拖动：整组平移 (+30, +20)，相对位置严格保持、右侧未选文字纹丝不动，单步 ⌘Z 一键回退
        #expect(session.beginMoveSelected(at: CGPoint(x: 70, y: 90)) == true)
        #expect(session.updateMoveSelected(to: CGPoint(x: 100, y: 110), within: canvasBounds) == true)
        #expect(session.endTransformSelected() == true)
        if case .rectangle(let movedRect, _, _, _, _, _) = session.items.first(where: { $0.id == rectID })?.kind,
           case .arrow(let movedStart, let movedEnd, _, _, _, _) = session.items.first(where: { $0.id == arrowID })?.kind,
           case .text(let stayedOrigin, _, _, _, _, _) = session.items.first(where: { $0.id == textID })?.kind {
            #expect(abs(movedRect.minX - 70) < 0.5 && abs(movedRect.minY - 80) < 0.5)
            #expect(abs(movedStart.x - 190) < 0.5 && abs(movedEnd.y - 160) < 0.5)
            #expect(abs(stayedOrigin.x - 380) < 0.5 && abs(stayedOrigin.y - 260) < 0.5)
        } else {
            Issue.record("成组拖动后图元类型应保持一致")
        }
        #expect(session.undo() == true)
        if case .rectangle(let restoredRect, _, _, _, _, _) = session.items.first(where: { $0.id == rectID })?.kind {
            #expect(abs(restoredRect.minX - 40) < 0.5 && abs(restoredRect.minY - 60) < 0.5)
        }

        // 4. 批量改色与方向键成组微调（各占单步撤销）
        #expect(session.applyColor(.green) == true)
        #expect(session.items.first(where: { $0.id == rectID })?.color == .green)
        #expect(session.items.first(where: { $0.id == arrowID })?.color == .green)
        #expect(session.nudgeSelected(dx: 5, dy: 0, within: canvasBounds) == true)
        #expect(session.nudgeSelected(dx: 5, dy: 0, within: canvasBounds) == true)
        if case .rectangle(let nudgedRect, _, _, _, _, _) = session.items.first(where: { $0.id == rectID })?.kind {
            #expect(abs(nudgedRect.minX - 50) < 0.5)
        }
        // 连续两次 nudge 合并为单步撤销
        #expect(session.undo() == true)
        if case .rectangle(let backRect, _, _, _, _, _) = session.items.first(where: { $0.id == rectID })?.kind {
            #expect(abs(backRect.minX - 40) < 0.5)
        }

        // 5. Shift 加选/减选、⌘A 全选与一键批量删除 + 单步恢复
        session.toggleSelectItem(id: textID)
        #expect(session.selectedIDs == [rectID, arrowID, textID])
        session.toggleSelectItem(id: arrowID)
        #expect(session.selectedIDs == [rectID, textID])
        #expect(session.selectAll() == true)
        #expect(session.selectedIDs == [rectID, arrowID, textID])

        // GPU 叠加层多选与拉框态渲染无异常
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let dummyCtx = try #require(CGContext(
            data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo
        ))
        let dummyImg = try #require(dummyCtx.makeImage())
        let layerCtrl = AnnotationLayerController(snapshotImage: dummyImg, scaleFactor: 2.0)
        layerCtrl.updateBounds(canvasBounds)
        layerCtrl.syncCommitted(items: session.items)
        layerCtrl.updateSelectionOverlay(
            selectedItems: session.selectedItems,
            marqueeRect: CGRect(x: 20, y: 40, width: 200, height: 100)
        )
        layerCtrl.updateSelectionOverlay(selectedItems: session.selectedItems, marqueeRect: nil)

        #expect(session.deleteSelected() == true)
        #expect(session.items.isEmpty)
        #expect(session.selectedIDs.isEmpty)
        #expect(session.undo() == true)
        #expect(session.items.count == 3)
    }

    @Test("矩形与椭圆双击一键切换同色实心填充与取消填充：支持中心命中、改色/缩放保留、撤销重做及 2x 导出像素校验")
    @MainActor
    func doubleClickSolidFillToggleForRectAndEllipse() throws {
        var session = AnnotationSession()
        session.selectTool(.rectangle)
        session.applyColor(.white)
        session.beginStroke(at: CGPoint(x: 40, y: 40))
        session.updateStroke(to: CGPoint(x: 140, y: 120))
        #expect(session.endStroke() == true)

        let rectID = try #require(session.selectedID)
        let centerPt = CGPoint(x: 90, y: 80)

        // 默认空心，未选中时单击中心不命中，但双击内部命中辅助可精准定位
        #expect(session.items[0].isFilledShape == false)
        #expect(AnnotationHitTester.containsPoint(in: session.items[0], point: centerPt, preferBoundingBox: false) == false)
        #expect(AnnotationHitTester.hitTestFillableShapeInterior(items: session.items, at: centerPt) == rectID)

        // 第一次双击 -> 同色实心填充，实心后单击中心也可直接命中拖移
        #expect(session.toggleFillSelected() == true)
        #expect(session.items[0].isFilledShape == true)
        #expect(AnnotationHitTester.containsPoint(in: session.items[0], point: centerPt, preferBoundingBox: false) == true)

        // 实心状态下改色/缩放均保留实心状态
        #expect(session.applyColor(.blue) == true)
        #expect(session.items[0].color == .blue && session.items[0].isFilledShape == true)

        // 像素校验：在纯黑画布上导出，实心矩形中心应为实心蓝色，取消填充后中心恢复纯黑
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let bgCtx = try #require(CGContext(
            data: nil, width: 400, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo
        ))
        bgCtx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        bgCtx.fill(CGRect(x: 0, y: 0, width: 400, height: 320))
        let bgImg = try #require(bgCtx.makeImage())
        let viewRect = CGRect(x: 0, y: 0, width: 200, height: 160)

        let filledExport = try #require(AnnotationCompositor.render(
            annotations: session.items,
            onto: bgImg,
            selectionInView: viewRect,
            viewSize: viewRect.size
        ))
        let filledCenter = Self.samplePixel(in: filledExport, x: 180, yFromTop: 160)
        #expect(filledCenter.b > 180 && filledCenter.r < 90)

        // 第二次双击 -> 取消填充恢复空心，导出中心回归纯黑
        #expect(session.toggleFillSelected() == true)
        #expect(session.items[0].isFilledShape == false)
        let hollowExport = try #require(AnnotationCompositor.render(
            annotations: session.items,
            onto: bgImg,
            selectionInView: viewRect,
            viewSize: viewRect.size
        ))
        let hollowCenter = Self.samplePixel(in: hollowExport, x: 180, yFromTop: 160)
        #expect(hollowCenter.r < 10 && hollowCenter.g < 10 && hollowCenter.b < 10)

        // 撤销恢复实心，重做再次取消填充
        #expect(session.undo() == true)
        #expect(session.items[0].isFilledShape == true)
        #expect(session.redo() == true)
        #expect(session.items[0].isFilledShape == false)

        // 椭圆同样支持实心切换与 GPU 图层原地刷新
        session.selectTool(.ellipse)
        session.applyColor(.green)
        session.beginStroke(at: CGPoint(x: 20, y: 20))
        session.updateStroke(to: CGPoint(x: 100, y: 100))
        #expect(session.endStroke() == true)
        #expect(session.toggleFillSelected() == true)
        #expect(session.selectedItem?.isFilledShape == true)

        let layerCtrl = AnnotationLayerController(snapshotImage: bgImg, scaleFactor: 2.0)
        layerCtrl.updateBounds(viewRect)
        layerCtrl.syncCommitted(items: session.items)
        #expect(session.toggleFillSelected() == true)
        layerCtrl.syncCommitted(items: session.items)
        #expect(session.selectedItem?.isFilledShape == false)
    }
}
