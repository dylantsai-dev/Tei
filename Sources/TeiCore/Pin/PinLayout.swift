import CoreGraphics

/// 贴图窗口外部控制栏与图片本体的纯几何布局计算器：
/// 确保图片本体精准落在原始选区坐标，外部液态玻璃控制条自动贴于图片下方（靠底边时自动翻到上方），
/// 且滚轮缩放始终围绕「图片自身中心」展开不偏移。
public struct PinLayout: Sendable, Equatable {
    public enum ToolbarEdge: Sendable, Equatable {
        case bottom
        case top
    }

    public static let toolbarGap: CGFloat = 10
    public static let toolbarHeight: CGFloat = 34
    public static let outerMargin: CGFloat = 4
    public static var dockThickness: CGFloat { toolbarGap + toolbarHeight + outerMargin }

    public let panelFrame: CGRect
    public let imageFrameInPanel: CGRect
    public let toolbarCenterX: CGFloat
    public let toolbarEdge: ToolbarEdge

    public static func compute(
        imageScreenFrame: CGRect,
        minPanelWidth: CGFloat,
        screenVisibleFrame: CGRect?,
        preferredEdge: ToolbarEdge? = nil
    ) -> PinLayout {
        let edge: ToolbarEdge
        if let preferredEdge {
            edge = preferredEdge
        } else if let visible = screenVisibleFrame,
                  imageScreenFrame.minY - dockThickness < visible.minY + 4 {
            edge = .top
        } else {
            edge = .bottom
        }

        let panelWidth = max(imageScreenFrame.width, minPanelWidth)
        let panelHeight = imageScreenFrame.height + dockThickness
        let horizontalPad = (panelWidth - imageScreenFrame.width) / 2.0

        let panelOriginX = imageScreenFrame.minX - horizontalPad
        let panelOriginY: CGFloat = (edge == .bottom)
            ? (imageScreenFrame.minY - dockThickness)
            : imageScreenFrame.minY

        let imageYInPanel: CGFloat = (edge == .bottom) ? dockThickness : 0

        return PinLayout(
            panelFrame: CGRect(x: panelOriginX, y: panelOriginY, width: panelWidth, height: panelHeight),
            imageFrameInPanel: CGRect(
                x: horizontalPad,
                y: imageYInPanel,
                width: imageScreenFrame.width,
                height: imageScreenFrame.height
            ),
            toolbarCenterX: panelWidth / 2.0,
            toolbarEdge: edge
        )
    }

    /// 根据当前 panelFrame 反推出图片本体在屏幕中的精确矩形
    public static func imageScreenFrame(
        from panelFrame: CGRect,
        imageSize: CGSize,
        toolbarEdge: ToolbarEdge
    ) -> CGRect {
        let horizontalPad = max(0, (panelFrame.width - imageSize.width) / 2.0)
        let imageY = (toolbarEdge == .bottom)
            ? (panelFrame.minY + dockThickness)
            : panelFrame.minY
        return CGRect(
            x: panelFrame.minX + horizontalPad,
            y: imageY,
            width: imageSize.width,
            height: imageSize.height
        )
    }

    /// 围绕图片自身中心缩放后的新图片屏幕矩形
    public static func scaledImageScreenFrame(
        currentImageScreenFrame: CGRect,
        newImageSize: CGSize
    ) -> CGRect {
        CGRect(
            x: currentImageScreenFrame.midX - newImageSize.width / 2.0,
            y: currentImageScreenFrame.midY - newImageSize.height / 2.0,
            width: newImageSize.width,
            height: newImageSize.height
        )
    }
}
