import CoreGraphics
import Testing
@testable import TeiCore

@Suite("SelectionInteractionEngine Tests")
struct SelectionInteractionEngineTests {
    private let screenBounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test("空白处拖拽可创建归一化选区")
    func dragInEmptySpaceCreatesSelection() {
        var engine = SelectionInteractionEngine()

        engine.beginDrag(at: CGPoint(x: 300, y: 400), in: screenBounds)
        engine.updateDrag(to: CGPoint(x: 100, y: 200), in: screenBounds)
        engine.endDrag()

        #expect(engine.selectionRect == CGRect(x: 100, y: 200, width: 200, height: 200))
        #expect(!engine.isInteracting)
    }

    @Test("命中测试优先识别四角，再识别边与选区内部")
    func hitTestPriorityForCornersEdgesAndInterior() {
        let engine = SelectionInteractionEngine(
            initialRect: CGRect(x: 100, y: 100, width: 200, height: 150)
        )

        #expect(engine.hitTest(point: CGPoint(x: 100, y: 250)) == .topLeft)
        #expect(engine.hitTest(point: CGPoint(x: 300, y: 250)) == .topRight)
        #expect(engine.hitTest(point: CGPoint(x: 100, y: 100)) == .bottomLeft)
        #expect(engine.hitTest(point: CGPoint(x: 300, y: 100)) == .bottomRight)
        #expect(engine.hitTest(point: CGPoint(x: 200, y: 250)) == .top)
        #expect(engine.hitTest(point: CGPoint(x: 200, y: 100)) == .bottom)
        #expect(engine.hitTest(point: CGPoint(x: 100, y: 175)) == .left)
        #expect(engine.hitTest(point: CGPoint(x: 300, y: 175)) == .right)
        #expect(engine.hitTest(point: CGPoint(x: 200, y: 175)) == .inside)
        #expect(engine.hitTest(point: CGPoint(x: 40, y: 40)) == .none)
    }

    @Test("拉完框后在选区内拖动可整体平移且撞边不变形")
    func movingSelectionPreservesSizeAtScreenEdges() {
        var engine = SelectionInteractionEngine(
            initialRect: CGRect(x: 100, y: 100, width: 200, height: 150)
        )

        engine.beginDrag(at: CGPoint(x: 150, y: 150), in: screenBounds)
        engine.updateDrag(to: CGPoint(x: 250, y: 220), in: screenBounds)
        #expect(engine.selectionRect == CGRect(x: 200, y: 170, width: 200, height: 150))

        // 拖出右上角边界：宽高保持 200x150，不发生挤压变形
        engine.updateDrag(to: CGPoint(x: 999, y: 799), in: screenBounds)
        engine.endDrag()
        #expect(engine.selectionRect == CGRect(x: 800, y: 650, width: 200, height: 150))
    }

    @Test("拖动边角手柄可缩放并在越过对边时自然翻转")
    func resizingFromCornerSupportsFlipping() {
        var engine = SelectionInteractionEngine(
            initialRect: CGRect(x: 200, y: 200, width: 100, height: 100)
        )

        // 拖动右上角扩大
        engine.beginDrag(at: CGPoint(x: 300, y: 300), in: screenBounds)
        engine.updateDrag(to: CGPoint(x: 420, y: 380), in: screenBounds)
        #expect(engine.selectionRect == CGRect(x: 200, y: 200, width: 220, height: 180))

        // 反向拖过原左下角 (200, 200) -> 自然翻转
        engine.updateDrag(to: CGPoint(x: 120, y: 150), in: screenBounds)
        engine.endDrag()
        #expect(engine.selectionRect == CGRect(x: 120, y: 150, width: 80, height: 50))
    }

    @Test("方向键微调遵循屏幕边界约束")
    func keyboardNudgeClampsToBounds() {
        var engine = SelectionInteractionEngine(
            initialRect: CGRect(x: 2, y: 700, width: 100, height: 100)
        )

        engine.nudge(dx: -10, dy: 20, in: screenBounds)
        #expect(engine.selectionRect == CGRect(x: 0, y: 700, width: 100, height: 100))

        engine.nudge(dx: 5, dy: -15, in: screenBounds)
        #expect(engine.selectionRect == CGRect(x: 5, y: 685, width: 100, height: 100))
    }

    @Test("滚轮以中心等比缩放选区，并受最小尺寸与屏幕边界约束")
    func wheelScalingPreservesCenterAspectAndClamps() {
        var engine = SelectionInteractionEngine(
            initialRect: CGRect(x: 400, y: 300, width: 200, height: 100)
        )

        // 放大 1.5 倍：中心保持 (500, 350)，宽高变为 300x150
        engine.scale(by: 1.5, in: screenBounds)
        #expect(engine.selectionRect == CGRect(x: 350, y: 275, width: 300, height: 150))

        // 极致缩小：高不低于 16，同时严格保持 2:1 宽高比（宽 32）
        engine.scale(by: 0.01, minimumDimension: 16, in: screenBounds)
        #expect(abs(engine.selectionRect.height - 16) < 0.001)
        #expect(abs(engine.selectionRect.width - 32) < 0.001)

        // 极致放大：不超过屏幕宽 1000，高 500，保持 2:1 宽高比且不越界
        engine.scale(by: 100, minimumDimension: 16, in: screenBounds)
        #expect(abs(engine.selectionRect.width - 1000) < 0.001)
        #expect(abs(engine.selectionRect.height - 500) < 0.001)
        #expect(engine.selectionRect.minX >= 0 && engine.selectionRect.maxX <= 1000)
        #expect(engine.selectionRect.minY >= 0 && engine.selectionRect.maxY <= 800)
    }

    @Test("按住 Shift 拉框锁定 1:1 正方形并在撞边时保持等比不越界")
    func shiftConstrainsCreationAndCornerResizeToSquare() {
        var engine = SelectionInteractionEngine()

        // 左下方反向拖拽 + Shift -> 取最大边长 200 生成正方形
        engine.beginDrag(at: CGPoint(x: 300, y: 400), in: screenBounds)
        engine.updateDrag(to: CGPoint(x: 100, y: 310), in: screenBounds, constrainSquare: true)
        #expect(engine.selectionRect == CGRect(x: 100, y: 200, width: 200, height: 200))

        // 继续往左下拖越界：origin=(300,400)，距左边 300、距底边 400 -> 最大正方形边长 300
        engine.updateDrag(to: CGPoint(x: -50, y: -50), in: screenBounds, constrainSquare: true)
        engine.endDrag()
        #expect(engine.selectionRect == CGRect(x: 0, y: 100, width: 300, height: 300))

        // 按住 Shift 拖动右上角缩放也保持严格 1:1 正方形
        engine.beginDrag(at: CGPoint(x: 300, y: 400), in: screenBounds)
        engine.updateDrag(to: CGPoint(x: 450, y: 260), in: screenBounds, constrainSquare: true)
        engine.endDrag()
        #expect(engine.selectionRect == CGRect(x: 0, y: 100, width: 450, height: 450))
    }

    @Test("圆角与正圆选区的四角抓手贴合真实圆弧，角外遮罩不误命中，拖拽零跳变")
    func roundedAndCircularCornerHandlesTrackRealBorderWithZeroJump() {
        let rect = CGRect(x: 200, y: 200, width: 200, height: 200)
        var engine = SelectionInteractionEngine(initialRect: rect)

        // 1. 圆角 r = 40：真实左上角弧中点内缩 40 * (1 - √2 / 2) ≈ 11.716
        let r: CGFloat = 40
        let tlArc = SelectionHandle.topLeft.anchorPoint(in: rect, cornerRadius: r)
        let trArc = SelectionHandle.topRight.anchorPoint(in: rect, cornerRadius: r)
        let brArc = SelectionHandle.bottomRight.anchorPoint(in: rect, cornerRadius: r)
        let blArc = SelectionHandle.bottomLeft.anchorPoint(in: rect, cornerRadius: r)

        #expect(engine.hitTest(point: tlArc, cornerRadius: r) == .topLeft)
        #expect(engine.hitTest(point: trArc, cornerRadius: r) == .topRight)
        #expect(engine.hitTest(point: brArc, cornerRadius: r) == .bottomRight)
        #expect(engine.hitTest(point: blArc, cornerRadius: r) == .bottomLeft)

        // 原直角外顶点 (200, 400) 在圆角暗化遮罩区外，距离弧中点 ~16.57pt > 12pt，不能误命中角或内部
        #expect(engine.hitTest(point: CGPoint(x: 200, y: 400), cornerRadius: r) == .none)
        #expect(engine.hitTest(point: CGPoint(x: 398, y: 398), cornerRadius: r) == .none)

        // 2. 正圆 r = 100：45° 弧点命中四角，四极中点命中上下左右边，四角外遮罩返回 .none
        let circleR: CGFloat = 100
        let circleTR = SelectionHandle.topRight.anchorPoint(in: rect, cornerRadius: circleR)
        #expect(engine.hitTest(point: circleTR, cornerRadius: circleR) == .topRight)
        #expect(engine.hitTest(point: CGPoint(x: 300, y: 400), cornerRadius: circleR) == .top)
        #expect(engine.hitTest(point: CGPoint(x: 400, y: 300), cornerRadius: circleR) == .right)
        #expect(engine.hitTest(point: CGPoint(x: 205, y: 395), cornerRadius: circleR) == .none)

        // 3. 从圆角右上弧中点起拖：初始点不动时选区零跳变，向右上方拖动 (20, 15) 精确扩大 (20, 15)
        engine.beginDrag(at: trArc, in: screenBounds, cornerRadius: r)
        engine.updateDrag(to: trArc, in: screenBounds)
        #expect(abs(engine.selectionRect.width - 200) < 0.001)
        #expect(abs(engine.selectionRect.height - 200) < 0.001)

        engine.updateDrag(to: CGPoint(x: trArc.x + 20, y: trArc.y + 15), in: screenBounds)
        engine.endDrag()
        #expect(abs(engine.selectionRect.width - 220) < 0.001)
        #expect(abs(engine.selectionRect.height - 215) < 0.001)
    }

    @Test("SelectionRenderer 几何构建覆盖空选区、直角 L 标、小圆角切弧与正圆弧段")
    func selectionRendererBuildsGeometryForSharpRoundedAndCircularSelections() {
        let empty = SelectionRenderer.buildGeometry(
            bounds: screenBounds,
            selectionRect: .zero,
            showHandles: true
        )
        #expect(empty.alignedRect == nil)
        #expect(empty.borderPath == nil)
        #expect(empty.bracketsPath == nil)
        #expect(!empty.maskPath.isEmpty)

        let rect = CGRect(x: 200.4, y: 200.6, width: 200.2, height: 200.1)

        // 直角 r == 0
        let sharp = SelectionRenderer.buildGeometry(
            bounds: screenBounds,
            selectionRect: rect,
            showHandles: true,
            zoomGlow: 0,
            cornerRadius: 0
        )
        #expect(sharp.alignedRect == CGRect(x: 200, y: 201, width: 200, height: 200))
        #expect(sharp.clampedCornerRadius == 0)
        #expect(sharp.borderPath != nil && !(sharp.borderPath?.isEmpty ?? true))
        #expect(sharp.bracketsPath != nil && !(sharp.bracketsPath?.isEmpty ?? true))

        // 小圆角（直线切段 + 弧 + 直线切段）
        let smallRounded = SelectionRenderer.buildGeometry(
            bounds: screenBounds,
            selectionRect: rect,
            showHandles: true,
            zoomGlow: 0.5,
            cornerRadius: 8
        )
        #expect(smallRounded.clampedCornerRadius == 8)
        #expect(smallRounded.bracketsPath != nil && !(smallRounded.bracketsPath?.isEmpty ?? true))

        // 正圆（45°/135°/225°/315° 对称弧段，且超出半径自动钳制）
        let circle = SelectionRenderer.buildGeometry(
            bounds: screenBounds,
            selectionRect: rect,
            showHandles: true,
            zoomGlow: 1.0,
            cornerRadius: 150
        )
        #expect(circle.clampedCornerRadius == 100)
        #expect(circle.bracketsPath != nil && !(circle.bracketsPath?.isEmpty ?? true))

        // 交互拖拽中隐藏抓手
        let hiddenHandles = SelectionRenderer.buildGeometry(
            bounds: screenBounds,
            selectionRect: rect,
            showHandles: false,
            zoomGlow: 0.4,
            cornerRadius: 20
        )
        #expect(hiddenHandles.borderPath != nil)
        #expect(hiddenHandles.bracketsPath == nil)
    }
}
