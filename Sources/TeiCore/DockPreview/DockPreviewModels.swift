import CoreGraphics
import Foundation

/// 系统 Dock 所在屏幕边缘方向。
public enum DockEdge: String, Sendable, Equatable, CaseIterable {
    case bottom
    case left
    case right

    public static func fromDefaultsOrientation(_ raw: String?) -> DockEdge {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "left":  return .left
        case "right": return .right
        default:      return .bottom
        }
    }
}

/// 鼠标悬停命中的 Dock 正在运行应用信息（纯值类型，可跨线程安全传递）。
public struct DockHoveredApp: Sendable, Equatable {
    public let pid: pid_t
    public let bundleIdentifier: String?
    public let localizedName: String
    /// 该 Dock 图标在 AppKit 全局坐标系中的边界（左下原点）
    public let iconFrameInScreen: CGRect
    public let dockEdge: DockEdge
    /// 图标所在显示器的完整 frame（AppKit 全局坐标）
    public let screenFrame: CGRect

    public init(
        pid: pid_t,
        bundleIdentifier: String?,
        localizedName: String,
        iconFrameInScreen: CGRect,
        dockEdge: DockEdge,
        screenFrame: CGRect
    ) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.iconFrameInScreen = iconFrameInScreen.standardized
        self.dockEdge = dockEdge
        self.screenFrame = screenFrame.standardized
    }
}

/// 预览条中单个应用窗口的数据快照。
public struct DockWindowItem: Sendable {
    public let windowID: CGWindowID
    public let ownerPID: pid_t
    public let title: String
    public let appName: String
    /// 窗口在 AppKit 全局坐标系中的边界（左下原点）
    public let frameInScreen: CGRect
    public let isMinimized: Bool
    public let thumbnail: CGImage?

    public init(
        windowID: CGWindowID,
        ownerPID: pid_t,
        title: String,
        appName: String,
        frameInScreen: CGRect,
        isMinimized: Bool,
        thumbnail: CGImage? = nil
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.title = title
        self.appName = appName
        self.frameInScreen = frameInScreen.standardized
        self.isMinimized = isMinimized
        self.thumbnail = thumbnail
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    public func withThumbnail(_ image: CGImage?) -> DockWindowItem {
        DockWindowItem(
            windowID: windowID,
            ownerPID: ownerPID,
            title: title,
            appName: appName,
            frameInScreen: frameInScreen,
            isMinimized: isMinimized,
            thumbnail: image
        )
    }
}

/// 液态玻璃窗口预览浮窗的纯数学几何布局结果（无 AppKit 依赖，可直接单元测试）。
public struct DockPreviewLayout: Sendable, Equatable {
    /// 浮窗可见液态玻璃主体在 AppKit 全局坐标系中的 frame（不含外扩阴影留白）
    public let visibleFrame: CGRect
    /// 图标与浮窗之间的安全鼠标过渡桥矩形（鼠标沿此区域从 Dock 图标移入浮窗时绝不触发误隐藏）
    public let hoverBridgeRect: CGRect
    /// 卡片列表是否需要水平滚轮滚动
    public let requiresHorizontalScroll: Bool
    /// 卡片总内容宽度
    public let contentTrackWidth: CGFloat

    public init(
        visibleFrame: CGRect,
        hoverBridgeRect: CGRect,
        requiresHorizontalScroll: Bool,
        contentTrackWidth: CGFloat
    ) {
        self.visibleFrame = visibleFrame
        self.hoverBridgeRect = hoverBridgeRect
        self.requiresHorizontalScroll = requiresHorizontalScroll
        self.contentTrackWidth = contentTrackWidth
    }
}

/// Dock 悬停浮窗纯数学定位器：
/// - 完美适配右侧 / 左侧 / 底部 Dock（含自动隐藏 Dock 与多显示器）；
/// - 保证浮窗永远紧贴 Dock 图标内侧弹出、严格钳制在屏幕安全边距内不越界；
/// - 同步生成「图标 ↔ 浮窗」安全鼠标过渡桥，防止用户斜着移入卡片时中途闪退。
public enum DockPreviewLayoutCalculator {
    public static let cardWidth: CGFloat = 224
    public static let cardHeight: CGFloat = 160
    public static let cardSpacing: CGFloat = 12
    public static let outerHorizontalPadding: CGFloat = 0
    public static let topPadding: CGFloat = 0
    public static let bottomPadding: CGFloat = 0
    public static let gapFromDockIcon: CGFloat = 12
    public static let screenEdgeMargin: CGFloat = 12
    public static let maxVisibleCardsBeforeScroll: Int = 4

    public static var popoverHeight: CGFloat {
        topPadding + cardHeight + bottomPadding
    }

    /// 闭区间点包含判定（修复 `CGRect.contains` 半开区间导致鼠标贴紧屏幕最右/最顶边沿 `x == maxX` 时误判落出热区的问题）。
    public static func containsPointInclusive(
        _ rect: CGRect,
        point: CGPoint,
        tolerance: CGFloat = 0
    ) -> Bool {
        point.x >= rect.minX - tolerance &&
        point.x <= rect.maxX + tolerance &&
        point.y >= rect.minY - tolerance &&
        point.y <= rect.maxY + tolerance
    }

    /// 沿 Dock 垂轴延伸至屏幕物理边沿的图标条带命中判定：
    /// 即使鼠标停在 32px 小图标外侧的运行小圆点、玻璃边缘留白或屏幕最右/最左/最底物理边沿，也能 100% 命中对应图标。
    public static func matchesDockIconStrip(
        point: CGPoint,
        iconFrame: CGRect,
        dockEdge: DockEdge,
        screenFrame: CGRect,
        axisPadding: CGFloat = 5
    ) -> Bool {
        switch dockEdge {
        case .right:
            let inY = point.y >= iconFrame.minY - axisPadding && point.y <= iconFrame.maxY + axisPadding
            let inX = point.x >= iconFrame.minX - 10 && point.x <= max(iconFrame.maxX + 10, screenFrame.maxX + 2)
            return inX && inY
        case .left:
            let inY = point.y >= iconFrame.minY - axisPadding && point.y <= iconFrame.maxY + axisPadding
            let inX = point.x >= min(iconFrame.minX - 10, screenFrame.minX - 2) && point.x <= iconFrame.maxX + 10
            return inX && inY
        case .bottom:
            let inX = point.x >= iconFrame.minX - axisPadding && point.x <= iconFrame.maxX + axisPadding
            let inY = point.y >= min(iconFrame.minY - 10, screenFrame.minY - 2) && point.y <= iconFrame.maxY + 10
            return inX && inY
        }
    }

    /// 计算 Dock 悬停热区矩形（鼠标不在此带内且浮窗未显示时零 AX IPC 开销）。
    public static func dockHotZone(
        for edge: DockEdge,
        in screenFrame: CGRect,
        bandDepth: CGFloat = 155
    ) -> CGRect {
        let depth = min(bandDepth, min(screenFrame.width, screenFrame.height) * 0.4)
        switch edge {
        case .right:
            return CGRect(
                x: screenFrame.maxX - depth,
                y: screenFrame.minY,
                width: depth + 2,
                height: screenFrame.height
            )
        case .left:
            return CGRect(
                x: screenFrame.minX - 2,
                y: screenFrame.minY,
                width: depth + 2,
                height: screenFrame.height
            )
        case .bottom:
            return CGRect(
                x: screenFrame.minX,
                y: screenFrame.minY - 2,
                width: screenFrame.width,
                height: depth + 2
            )
        }
    }

    public static func computeLayout(
        iconFrameInScreen: CGRect,
        dockEdge: DockEdge,
        screenFrame: CGRect,
        windowCount: Int
    ) -> DockPreviewLayout {
        let count = max(1, windowCount)
        let trackWidth = CGFloat(count) * cardWidth + CGFloat(max(0, count - 1)) * cardSpacing
        let visibleCards = min(count, maxVisibleCardsBeforeScroll)
        let idealCardsViewport = CGFloat(visibleCards) * cardWidth + CGFloat(max(0, visibleCards - 1)) * cardSpacing
        let idealWidth = idealCardsViewport + outerHorizontalPadding * 2

        let maxAllowedWidth: CGFloat
        switch dockEdge {
        case .right:
            let availableLeft = max(260, iconFrameInScreen.minX - gapFromDockIcon - (screenFrame.minX + screenEdgeMargin))
            maxAllowedWidth = min(screenFrame.width - screenEdgeMargin * 2, availableLeft)
        case .left:
            let availableRight = max(260, (screenFrame.maxX - screenEdgeMargin) - (iconFrameInScreen.maxX + gapFromDockIcon))
            maxAllowedWidth = min(screenFrame.width - screenEdgeMargin * 2, availableRight)
        case .bottom:
            maxAllowedWidth = max(260, screenFrame.width - screenEdgeMargin * 2)
        }

        let panelW = ceil(min(idealWidth, maxAllowedWidth))
        let panelH = ceil(min(popoverHeight, max(160, screenFrame.height - screenEdgeMargin * 2)))
        let innerViewportW = max(1, panelW - outerHorizontalPadding * 2)
        let requiresScroll = trackWidth > innerViewportW + 1.0

        let minX = screenFrame.minX + screenEdgeMargin
        let maxX = max(minX, screenFrame.maxX - panelW - screenEdgeMargin)
        let minY = screenFrame.minY + screenEdgeMargin
        let maxY = max(minY, screenFrame.maxY - panelH - screenEdgeMargin)

        let rawX: CGFloat
        let rawY: CGFloat
        switch dockEdge {
        case .right:
            rawX = iconFrameInScreen.minX - gapFromDockIcon - panelW
            rawY = iconFrameInScreen.midY - panelH / 2
        case .left:
            rawX = iconFrameInScreen.maxX + gapFromDockIcon
            rawY = iconFrameInScreen.midY - panelH / 2
        case .bottom:
            rawX = iconFrameInScreen.midX - panelW / 2
            rawY = iconFrameInScreen.maxY + gapFromDockIcon
        }

        let clampedX = round(min(max(rawX, minX), maxX))
        let clampedY = round(min(max(rawY, minY), maxY))
        let visibleFrame = CGRect(x: clampedX, y: clampedY, width: panelW, height: panelH)

        let bridge = computeHoverBridgeRect(
            iconFrame: iconFrameInScreen,
            panelFrame: visibleFrame,
            dockEdge: dockEdge
        )
        return DockPreviewLayout(
            visibleFrame: visibleFrame,
            hoverBridgeRect: bridge,
            requiresHorizontalScroll: requiresScroll,
            contentTrackWidth: ceil(trackWidth)
        )
    }

    private static func computeHoverBridgeRect(
        iconFrame: CGRect,
        panelFrame: CGRect,
        dockEdge: DockEdge
    ) -> CGRect {
        let padding: CGFloat = 14
        switch dockEdge {
        case .right:
            let leftX = min(panelFrame.maxX - 4, iconFrame.minX)
            let rightX = max(panelFrame.maxX, iconFrame.maxX)
            let botY = min(iconFrame.minY, panelFrame.minY) - padding
            let topY = max(iconFrame.maxY, panelFrame.maxY) + padding
            return CGRect(x: leftX, y: botY, width: max(1, rightX - leftX), height: max(1, topY - botY))
        case .left:
            let leftX = min(iconFrame.minX, panelFrame.minX)
            let rightX = max(iconFrame.maxX, panelFrame.minX + 4)
            let botY = min(iconFrame.minY, panelFrame.minY) - padding
            let topY = max(iconFrame.maxY, panelFrame.maxY) + padding
            return CGRect(x: leftX, y: botY, width: max(1, rightX - leftX), height: max(1, topY - botY))
        case .bottom:
            let leftX = min(iconFrame.minX, panelFrame.minX) - padding
            let rightX = max(iconFrame.maxX, panelFrame.maxX) + padding
            let botY = min(iconFrame.minY, panelFrame.minY)
            let topY = max(iconFrame.maxY, panelFrame.minY + 4)
            return CGRect(x: leftX, y: botY, width: max(1, rightX - leftX), height: max(1, topY - botY))
        }
    }
}
