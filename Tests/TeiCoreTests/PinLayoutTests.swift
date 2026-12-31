import CoreGraphics
import Testing
@testable import TeiCore

@Suite("PinLayout Tests")
struct PinLayoutTests {
    private let screenVisible = CGRect(x: 0, y: 0, width: 1920, height: 1050)

    @Test("常规位置贴图工具栏挂在图片外部下方，图片屏幕坐标保持原位不变")
    func standardPinPlacesExternalToolbarBelowImage() {
        let imageScreen = CGRect(x: 400, y: 300, width: 300, height: 200)
        let layout = PinLayout.compute(
            imageScreenFrame: imageScreen,
            minPanelWidth: 128,
            screenVisibleFrame: screenVisible
        )

        #expect(layout.toolbarEdge == .bottom)
        #expect(layout.panelFrame.height == 200 + PinLayout.dockThickness)

        let reconstructed = PinLayout.imageScreenFrame(
            from: layout.panelFrame,
            imageSize: imageScreen.size,
            toolbarEdge: layout.toolbarEdge
        )
        #expect(reconstructed == imageScreen)
    }

    @Test("贴图紧贴屏幕底部时外部工具栏自动翻到图片上方")
    func nearBottomPinFlipsToolbarAboveImage() {
        let imageScreen = CGRect(x: 400, y: 12, width: 200, height: 150)
        let layout = PinLayout.compute(
            imageScreenFrame: imageScreen,
            minPanelWidth: 128,
            screenVisibleFrame: screenVisible
        )

        #expect(layout.toolbarEdge == .top)
        let reconstructed = PinLayout.imageScreenFrame(
            from: layout.panelFrame,
            imageSize: imageScreen.size,
            toolbarEdge: layout.toolbarEdge
        )
        #expect(reconstructed == imageScreen)
    }

    @Test("极窄小图自动居中在最小工具栏宽度内且缩放围绕图片中心不偏移")
    func narrowPinCentersImageAndScalesAroundImageCenter() {
        let tinyImage = CGRect(x: 500, y: 400, width: 50, height: 50)
        let layout = PinLayout.compute(
            imageScreenFrame: tinyImage,
            minPanelWidth: 128,
            screenVisibleFrame: screenVisible
        )

        #expect(layout.panelFrame.width == 128)
        #expect(layout.imageFrameInPanel.minX == 39)

        let scaled = PinLayout.scaledImageScreenFrame(
            currentImageScreenFrame: tinyImage,
            newImageSize: CGSize(width: 100, height: 100)
        )
        #expect(scaled == CGRect(x: 475, y: 375, width: 100, height: 100))
    }
}
