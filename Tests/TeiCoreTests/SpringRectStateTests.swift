import CoreGraphics
import Testing
@testable import TeiCore

@Suite("SpringRectState Tests")
struct SpringRectStateTests {
    @Test("阻尼弹簧能够在有限帧内收敛到目标矩形")
    func springConvergesToTargetRect() {
        let initial = CGRect(x: 100, y: 20, width: 70, height: 34)
        let target = CGRect(x: 140, y: 24, width: 84, height: 38)
        var spring = SpringRectState(initial: initial, target: target)

        var settled = false
        for _ in 0..<240 {
            if spring.step(dt: 1.0 / 120.0) {
                settled = true
                break
            }
        }

        #expect(settled)
        #expect(spring.current == target)
        #expect(spring.vx == 0 && spring.vy == 0)
    }

    @Test("静止状态下首帧立即收敛")
    func alreadyAtTargetSettlesImmediately() {
        let rect = CGRect(x: 10, y: 20, width: 80, height: 38)
        var spring = SpringRectState(initial: rect, target: rect)

        let settled = spring.step(dt: 1.0 / 120.0)
        #expect(settled)
        #expect(spring.current == rect)
    }

    @Test("橡皮筋边缘缓冲单调递增且严格受最大上限约束")
    func rubberBandOffsetIsBoundedAndSymmetric() {
        let limit: CGFloat = 16
        let small = SelectionDragMotionController.rubberBandOffset(10, limit: limit)
        let huge = SelectionDragMotionController.rubberBandOffset(500, limit: limit)
        let negative = SelectionDragMotionController.rubberBandOffset(-10, limit: limit)

        #expect(small > 0 && small < limit)
        #expect(huge > small && huge < limit)
        #expect(abs(negative + small) < 0.0001)
    }
}
