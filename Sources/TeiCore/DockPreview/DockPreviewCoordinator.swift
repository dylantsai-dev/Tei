import AppKit
import CoreGraphics
import Foundation

/// Dock 悬停液态玻璃窗口预览总控协调器：
/// - 串联低开销 `DockHoverMonitor`、双阶段窗口发现与缩略图缓存 `AppWindowInventoryService`、
///   精准切窗 `WindowActivationService` 与液态玻璃浮窗 `DockPreviewPanel`；
/// - 当 Tei 正在截屏、长截屏或录屏时自动静默挂起，零视觉/交互干扰；
/// - 一旦用户在系统设置中开启「辅助功能」权限，无需重启 Tei 即可立即自动生效。
@MainActor
public final class DockPreviewCoordinator {
    private let inventoryService: AppWindowInventoryService
    private let activationService: WindowActivationService
    private let permissionChecker: AccessibilityPermissionChecker
    private let isSuppressedProvider: () -> Bool

    private var settings: DockPreviewSettings = .default
    private var hoverMonitor: DockHoverMonitor?
    private var previewPanel: DockPreviewPanel?

    private var displayGeneration: UInt64 = 0
    private var loadTask: Task<Void, Never>?
    private var loadingPID: pid_t?
    private var currentHoveredApp: DockHoveredApp?
    private var currentAppIcon: NSImage?
    private var currentWindows: [DockWindowItem] = []

    public var isEnabled: Bool { settings.enabled }
    public var isPreviewVisible: Bool { previewPanel?.isCurrentlyShown ?? false }

    public init(
        inventoryService: AppWindowInventoryService = AppWindowInventoryService(),
        activationService: WindowActivationService = WindowActivationService(),
        permissionChecker: AccessibilityPermissionChecker = AccessibilityPermissionChecker(),
        isSuppressedProvider: @escaping () -> Bool = { false }
    ) {
        self.inventoryService = inventoryService
        self.activationService = activationService
        self.permissionChecker = permissionChecker
        self.isSuppressedProvider = isSuppressedProvider
    }

    /// 应用最新配置并按需启动或停止全局 Dock 悬停监听。
    public func apply(settings: DockPreviewSettings) {
        self.settings = settings
        if settings.enabled {
            ensureMonitorStarted()
            hoverMonitor?.updateHoverDelayMs(settings.hoverDelayMs)
        } else {
            stop()
        }
    }

    public func stop() {
        loadTask?.cancel()
        loadTask = nil
        loadingPID = nil
        displayGeneration &+= 1
        currentHoveredApp = nil
        currentAppIcon = nil
        currentWindows.removeAll()
        hoverMonitor?.stop()
        hoverMonitor = nil
        previewPanel?.dismiss(animated: false)
        previewPanel?.close()
        previewPanel = nil
    }

    /// 截屏 / 长截屏 / 录屏开始前调用，立即无延迟隐藏预览条避免干扰。
    public func hideImmediately() {
        loadTask?.cancel()
        loadTask = nil
        loadingPID = nil
        displayGeneration &+= 1
        currentHoveredApp = nil
        currentAppIcon = nil
        currentWindows.removeAll()
        previewPanel?.dismiss(animated: false)
        hoverMonitor?.notifyPreviewHidden()
    }

    public func hasAccessibilityPermission() -> Bool {
        permissionChecker.isTrusted()
    }

    private func ensureMonitorStarted() {
        if hoverMonitor == nil {
            let monitor = DockHoverMonitor(
                hoverDelayMs: settings.hoverDelayMs,
                callbacks: DockHoverMonitor.Callbacks(
                    onHoverApp: { [weak self] app in
                        self?.handleHoverApp(app)
                    },
                    onRequestHide: { [weak self] in
                        self?.handleRequestHide()
                    },
                    isSuppressed: { [weak self] in
                        self?.isSuppressedProvider() ?? false
                    },
                    activePreviewHitRegion: { [weak self] in
                        guard let panel = self?.previewPanel, panel.isCurrentlyShown else { return nil }
                        return (panel.visiblePanelFrameInScreen, panel.activeHoverBridgeRectInScreen)
                    },
                    isLoadingApp: { [weak self] pid in
                        self?.loadingPID == pid
                    }
                )
            )
            monitor.start()
            hoverMonitor = monitor
        }
    }

    private func ensurePanel() -> DockPreviewPanel {
        if let existing = previewPanel {
            return existing
        }
        let panel = DockPreviewPanel()
        panel.onSelectWindow = { [weak self] item in
            self?.handleSelectWindow(item)
        }
        panel.onCloseWindow = { [weak self] item in
            self?.handleCloseWindow(item)
        }
        previewPanel = panel
        return panel
    }

    private func handleHoverApp(_ app: DockHoveredApp) {
        guard settings.enabled, !isSuppressedProvider() else { return }
        // 若正在加载同一应用或已展示同一应用预览，直接保留在途任务，绝不自我取消重来
        if loadingPID == app.pid {
            return
        }
        if isPreviewVisible, currentHoveredApp?.pid == app.pid {
            return
        }

        displayGeneration &+= 1
        let gen = displayGeneration
        loadTask?.cancel()
        loadingPID = app.pid

        let primaryHeight = NSScreen.screens.first?.frame.height ?? app.screenFrame.height
        let showSingle = settings.showWhenSingleWindow
        let isAppHidden = NSRunningApplication(processIdentifier: app.pid)?.isHidden ?? false
        let inventory = inventoryService

        loadTask = Task { [weak self] in
            let discovery = await inventory.discoverWindows(
                for: app,
                primaryDisplayHeight: primaryHeight,
                isAppHidden: isAppHidden
            )
            guard !Task.isCancelled, let self, self.displayGeneration == gen else { return }
            self.loadingPID = nil
            guard !self.isSuppressedProvider() else { return }

            let windows = discovery.items
            let minRequired = showSingle ? 1 : 2
            guard windows.count >= minRequired else {
                self.handleRequestHide()
                return
            }

            let appIcon = NSRunningApplication(processIdentifier: app.pid)?.icon
            self.currentHoveredApp = app
            self.currentAppIcon = appIcon
            self.currentWindows = windows

            let layout = DockPreviewLayoutCalculator.computeLayout(
                iconFrameInScreen: app.iconFrameInScreen,
                dockEdge: app.dockEdge,
                screenFrame: app.screenFrame,
                windowCount: windows.count
            )
            let panel = self.ensurePanel()
            panel.present(app: app, appIcon: appIcon, windows: windows, layout: layout)

            // 第二阶段：后台并发刷新最新窗口高清缩略图并增量更新可见卡片
            await inventory.captureLiveThumbnails(from: discovery) { [weak self] windowID, cgImage in
                Task { @MainActor [weak self] in
                    guard let self, self.displayGeneration == gen else { return }
                    if let idx = self.currentWindows.firstIndex(where: { $0.windowID == windowID }) {
                        self.currentWindows[idx] = self.currentWindows[idx].withThumbnail(cgImage)
                    }
                    self.previewPanel?.updateThumbnail(cgImage, for: windowID)
                }
            }
        }
    }

    private func handleRequestHide() {
        loadTask?.cancel()
        loadTask = nil
        loadingPID = nil
        displayGeneration &+= 1
        currentHoveredApp = nil
        currentAppIcon = nil
        currentWindows.removeAll()
        previewPanel?.dismiss(animated: true)
        hoverMonitor?.notifyPreviewHidden()
    }

    private func handleSelectWindow(_ item: DockWindowItem) {
        hideImmediately()
        activationService.activate(item)
    }

    private func handleCloseWindow(_ item: DockWindowItem) {
        let gen = displayGeneration
        inventoryService.thumbnailCache.remove(windowID: item.windowID)
        activationService.close(item) { [weak self] closed in
            guard let self, closed, self.displayGeneration == gen else { return }
            self.currentWindows.removeAll { candidate in
                if item.windowID != kCGNullWindowID && candidate.windowID != kCGNullWindowID {
                    return candidate.windowID == item.windowID
                }
                return candidate.title == item.title && candidate.frameInScreen == item.frameInScreen
            }

            guard let app = self.currentHoveredApp, !self.currentWindows.isEmpty else {
                self.handleRequestHide()
                return
            }

            let nextLayout = DockPreviewLayoutCalculator.computeLayout(
                iconFrameInScreen: app.iconFrameInScreen,
                dockEdge: app.dockEdge,
                screenFrame: app.screenFrame,
                windowCount: self.currentWindows.count
            )
            self.previewPanel?.present(
                app: app,
                appIcon: self.currentAppIcon,
                windows: self.currentWindows,
                layout: nextLayout
            )
        }
    }
}
