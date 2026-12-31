import CoreGraphics
import Testing
@testable import TeiCore

@Suite("CaptureModels Tests")
struct CaptureModelsTests {
    @Test("选区自动归一化负宽高矩形")
    func selectionStandardizesNegativeRect() {
        let selection = CaptureSelection(
            rectInView: CGRect(x: 200, y: 200, width: -50, height: -40),
            rectInScreen: CGRect(x: 200, y: 200, width: -50, height: -40),
            viewSize: CGSize(width: 1000, height: 800)
        )

        #expect(selection.rectInView == CGRect(x: 150, y: 160, width: 50, height: 40))
        #expect(selection.isValid())
    }

    @Test("过小选区被判定为无效")
    func tinySelectionIsInvalid() {
        let selection = CaptureSelection(
            rectInView: CGRect(x: 10, y: 10, width: 2, height: 20),
            rectInScreen: CGRect(x: 10, y: 10, width: 2, height: 20),
            viewSize: CGSize(width: 1000, height: 800)
        )

        #expect(!selection.isValid())
    }
}
