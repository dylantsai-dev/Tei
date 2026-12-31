import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import TeiCore

@Suite("DockPreview Tests")
struct DockPreviewTests {
    private static func makeDummyCGImage(width: Int = 64, height: Int = 40) throws -> CGImage {
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0.15, green: 0.45, blue: 0.9, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(ctx.makeImage())
    }

    @Test("多方向 Dock 几何布局：右/左/下紧贴内侧弹出、屏幕边缘严密防越界、超过 4 窗开启横向滚动且安全过渡桥无缝连通")
    func multiEdgeDockLayoutAndHoverBridge() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

        // 1. 右侧 Dock（贴屏幕右边，靠近顶部时 Y 轴自动下压不越界）
        let rightIcon = CGRect(x: 1445, y: 900, width: 58, height: 58)
        let rightLayout = DockPreviewLayoutCalculator.computeLayout(
            iconFrameInScreen: rightIcon,
            dockEdge: .right,
            screenFrame: screen,
            windowCount: 2
        )
        #expect(rightLayout.visibleFrame.maxX <= rightIcon.minX)
        #expect(rightLayout.visibleFrame.maxY <= screen.maxY - DockPreviewLayoutCalculator.screenEdgeMargin + 0.5)
        #expect(rightLayout.visibleFrame.minX >= screen.minX + DockPreviewLayoutCalculator.screenEdgeMargin - 0.5)
        #expect(rightLayout.requiresHorizontalScroll == false)
        // 安全过渡桥同时覆盖图标左侧到浮窗右侧之间的缝隙
        let midBridgePoint = CGPoint(x: (rightLayout.visibleFrame.maxX + rightIcon.minX) / 2, y: rightIcon.midY)
        #expect(rightLayout.hoverBridgeRect.contains(midBridgePoint))

        // 2. 左侧 Dock（贴图标右侧弹出）
        let leftIcon = CGRect(x: 8, y: 400, width: 58, height: 58)
        let leftLayout = DockPreviewLayoutCalculator.computeLayout(
            iconFrameInScreen: leftIcon,
            dockEdge: .left,
            screenFrame: screen,
            windowCount: 3
        )
        #expect(leftLayout.visibleFrame.minX >= leftIcon.maxX)
        #expect(leftLayout.requiresHorizontalScroll == false)

        // 3. 底部 Dock + 6 个窗口（触发横向滚轮滚动且绝不超出屏幕左右边界）
        let bottomIcon = CGRect(x: 720, y: 6, width: 58, height: 58)
        let bottomLayout = DockPreviewLayoutCalculator.computeLayout(
            iconFrameInScreen: bottomIcon,
            dockEdge: .bottom,
            screenFrame: screen,
            windowCount: 6
        )
        #expect(bottomLayout.visibleFrame.minY >= bottomIcon.maxY)
        #expect(bottomLayout.requiresHorizontalScroll == true)
        #expect(bottomLayout.visibleFrame.minX >= screen.minX + DockPreviewLayoutCalculator.screenEdgeMargin - 0.5)
        #expect(bottomLayout.visibleFrame.maxX <= screen.maxX - DockPreviewLayoutCalculator.screenEdgeMargin + 0.5)

        // 4. Dock 边缘热区与物理边沿闭区间/条带命中：屏幕中央不命中，屏幕最右物理边沿与小圆点区域稳定命中
        let rightHot = DockPreviewLayoutCalculator.dockHotZone(for: .right, in: screen)
        #expect(DockPreviewLayoutCalculator.containsPointInclusive(rightHot, point: CGPoint(x: 756, y: 491)) == false)
        #expect(DockPreviewLayoutCalculator.containsPointInclusive(rightHot, point: CGPoint(x: 1480, y: 491)) == true)
        #expect(DockPreviewLayoutCalculator.containsPointInclusive(rightHot, point: CGPoint(x: screen.maxX, y: 491)) == true)
        // 右侧 Dock 图标右边的运行小圆点与屏幕最右沿（x == screen.maxX）仍命中该图标条带
        #expect(DockPreviewLayoutCalculator.matchesDockIconStrip(
            point: CGPoint(x: screen.maxX, y: rightIcon.midY),
            iconFrame: rightIcon,
            dockEdge: .right,
            screenFrame: screen
        ) == true)
        #expect(DockPreviewLayoutCalculator.matchesDockIconStrip(
            point: CGPoint(x: screen.maxX, y: rightIcon.minY - 30),
            iconFrame: rightIcon,
            dockEdge: .right,
            screenFrame: screen
        ) == false)
        // 极简紧凑高度（去头栏后 < 170pt）
        #expect(DockPreviewLayoutCalculator.popoverHeight < 170)
        #expect(DockEdge.fromDefaultsOrientation("right") == .right)
        #expect(DockEdge.fromDefaultsOrientation("left") == .left)
        #expect(DockEdge.fromDefaultsOrientation(nil) == .bottom)
    }

    @Test("DockThumbnailLRUCache 严格按最近访问顺序淘汰超限缓存，防止常驻内存增长")
    func thumbnailLRUCacheEvictionAndPromotion() throws {
        let cache = DockThumbnailLRUCache(capacity: 2)
        let img1 = try Self.makeDummyCGImage(width: 40, height: 30)
        let img2 = try Self.makeDummyCGImage(width: 42, height: 30)
        let img3 = try Self.makeDummyCGImage(width: 44, height: 30)

        cache.insert(img1, for: 101)
        cache.insert(img2, for: 102)
        #expect(cache.count == 2)

        // 读取 101 提升为最近使用，再插入 103 应淘汰 102 而保留 101 与 103
        #expect(cache.image(for: 101)?.width == 40)
        cache.insert(img3, for: 103)
        #expect(cache.count == 2)
        #expect(cache.image(for: 102) == nil)
        #expect(cache.image(for: 101)?.width == 40)
        #expect(cache.image(for: 103)?.width == 44)

        cache.remove(windowID: 101)
        #expect(cache.count == 1)
        cache.clear()
        #expect(cache.count == 0)
    }

    @Test("窗口排序过滤辅助小窗并令活跃窗口排在最小化窗之前，缩略图尺寸严格等比偶对齐")
    func windowOrderingAndThumbnailSizing() {
        let items = [
            DockWindowItem(windowID: 1, ownerPID: 500, title: "Min Win", appName: "App", frameInScreen: .zero, isMinimized: true),
            DockWindowItem(windowID: 2, ownerPID: 500, title: "Tiny Tooltip", appName: "App", frameInScreen: CGRect(x: 0, y: 0, width: 60, height: 30), isMinimized: false),
            DockWindowItem(windowID: 3, ownerPID: 500, title: "Main Workspace", appName: "Antigravity", frameInScreen: CGRect(x: 10, y: 10, width: 1200, height: 800), isMinimized: false),
            DockWindowItem(windowID: 4, ownerPID: 500, title: "", appName: "Antigravity", frameInScreen: CGRect(x: 50, y: 50, width: 1000, height: 700), isMinimized: false),
        ]
        let ordered = AppWindowInventoryService.orderWindows(items)
        #expect(ordered.map(\.windowID) == [3, 4, 1])
        #expect(ordered[1].displayTitle == "Antigravity")

        let wideThumb = AppWindowInventoryService.computeThumbnailPixelSize(for: CGSize(width: 1920, height: 1080))
        #expect(wideThumb.width <= 520 && wideThumb.height <= 360)
        #expect(wideThumb.width % 2 == 0 && wideThumb.height % 2 == 0)

        let tallThumb = AppWindowInventoryService.computeThumbnailPixelSize(for: CGSize(width: 600, height: 1400))
        #expect(tallThumb.width <= 520 && tallThumb.height <= 360)
        #expect(tallThumb.width % 2 == 0 && tallThumb.height % 2 == 0)
    }

    @Test("DockPreviewPanel 满足液态玻璃防黑边与非激活高于 Dock 规范，并支持增量更新缩略图与旧版配置向后兼容")
    @MainActor
    func panelComplianceLiveUpdateAndLegacySettingsCompatibility() throws {
        // 1. 旧版缺少 dockPreview 字段的 config.json 自动回退到默认值（默认 0ms 即时响应）
        let legacyJSON = #"{"schemaVersion":1,"general":{"language":"zh-Hans"}}"#
        let decoded = try JSONDecoder().decode(TeiSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.dockPreview.enabled == true)
        #expect(decoded.dockPreview.hoverDelayMs == 0)
        #expect(decoded.dockPreview.showWhenSingleWindow == true)

        let clampedLow = DockPreviewSettings(enabled: true, hoverDelayMs: -15, showWhenSingleWindow: false)
        #expect(clampedLow.hoverDelayMs == 0)
        let clampedHigh = DockPreviewSettings(enabled: true, hoverDelayMs: 2500, showWhenSingleWindow: true)
        #expect(clampedHigh.hoverDelayMs == 800)

        // 2. 液态玻璃面板防黑边与层级验证
        let panel = DockPreviewPanel()
        #expect(panel.hasShadow == false)
        #expect(panel.isOpaque == false)
        #expect(panel.canBecomeKey == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.level.rawValue > Int(CGWindowLevelForKey(.dockWindow)))
        #expect(panel.contentView is GlassPanelContainerView)

        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let app = DockHoveredApp(
            pid: 9999,
            bundleIdentifier: "com.example.demo",
            localizedName: "Antigravity",
            iconFrameInScreen: CGRect(x: 1445, y: 500, width: 58, height: 58),
            dockEdge: .right,
            screenFrame: screen
        )
        let windows = [
            DockWindowItem(windowID: 801, ownerPID: 9999, title: "Tei - Workspace", appName: "Antigravity", frameInScreen: CGRect(x: 50, y: 50, width: 1200, height: 800), isMinimized: false),
            DockWindowItem(windowID: 802, ownerPID: 9999, title: "Terminal - Local", appName: "Antigravity", frameInScreen: CGRect(x: 80, y: 80, width: 1200, height: 800), isMinimized: true),
        ]
        let layout = DockPreviewLayoutCalculator.computeLayout(
            iconFrameInScreen: app.iconFrameInScreen,
            dockEdge: .right,
            screenFrame: screen,
            windowCount: windows.count
        )
        panel.present(app: app, appIcon: nil, windows: windows, layout: layout)
        #expect(panel.isCurrentlyShown == true)
        #expect(panel.visiblePanelFrameInScreen == layout.visibleFrame)

        let freshImg = try Self.makeDummyCGImage(width: 240, height: 150)
        panel.updateThumbnail(freshImg, for: 801)

        // 3. 验证关闭窗口回调接线与关闭后原地平滑缩窄至剩余窗口
        var closedID: CGWindowID?
        panel.onCloseWindow = { closedID = $0.windowID }
        panel.onCloseWindow?(windows[0])
        #expect(closedID == 801)
        let shrunkLayout = DockPreviewLayoutCalculator.computeLayout(
            iconFrameInScreen: app.iconFrameInScreen,
            dockEdge: .right,
            screenFrame: screen,
            windowCount: 1
        )
        panel.present(app: app, appIcon: nil, windows: [windows[1]], layout: shrunkLayout)
        #expect(panel.visiblePanelFrameInScreen.width < layout.visibleFrame.width)

        panel.dismiss(animated: false)
        #expect(panel.isCurrentlyShown == false)
        panel.close()
    }

    @Test("幽灵窗口严格过滤：剔除 Chrome 隐藏地址栏/工具条与微信/Typora 离屏空白缓存窗，同时保留真实在屏、最小化及 ⌘H 隐藏应用窗口")
    func phantomOffscreenWindowFiltering() {
        // Chrome 隐藏地址栏下拉框 (1488x178, isOnScreen=false) 与工具条 (1920x80, isOnScreen=false) -> 必须过滤
        #expect(AppWindowInventoryService.shouldIncludeFallbackSCWindow(
            isOnScreen: false, onScreenCGList: false, title: "", frameSize: CGSize(width: 1488, height: 178)
        ) == false)
        #expect(AppWindowInventoryService.shouldIncludeFallbackSCWindow(
            isOnScreen: false, onScreenCGList: false, title: "", frameSize: CGSize(width: 1920, height: 80)
        ) == false)
        // 即使某无标题细长工具条在屏，也因细长无标题被拦截
        #expect(AppWindowInventoryService.shouldIncludeFallbackSCWindow(
            isOnScreen: true, onScreenCGList: true, title: "", frameSize: CGSize(width: 1920, height: 110)
        ) == false)
        // Chrome 真实主窗口 (1920x1050, isOnScreen=true) -> 放行
        #expect(AppWindowInventoryService.shouldIncludeFallbackSCWindow(
            isOnScreen: true, onScreenCGList: true, title: "DAMN 工作台", frameSize: CGSize(width: 1920, height: 1050)
        ) == true)

        // 微信离屏空白预分配窗（isMinimized=false, isOnScreen=false, isAppHidden=false）-> 必须过滤
        #expect(AppWindowInventoryService.shouldIncludeAXWindow(
            windowID: 246741, isMinimized: false, isAppHidden: false, isOnScreen: false, frameSize: CGSize(width: 1163, height: 849)
        ) == false)
        // 真实最小化窗 -> 保留
        #expect(AppWindowInventoryService.shouldIncludeAXWindow(
            windowID: 227101, isMinimized: true, isAppHidden: false, isOnScreen: false, frameSize: .zero
        ) == true)
        // ⌘H 整体隐藏的应用主窗 -> 保留
        #expect(AppWindowInventoryService.shouldIncludeAXWindow(
            windowID: 227101, isMinimized: false, isAppHidden: true, isOnScreen: false, frameSize: CGSize(width: 1072, height: 640)
        ) == true)
        // 正常在屏窗 -> 保留
        #expect(AppWindowInventoryService.shouldIncludeAXWindow(
            windowID: 245460, isMinimized: false, isAppHidden: false, isOnScreen: true, frameSize: CGSize(width: 1920, height: 1050)
        ) == true)
    }
}
