import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import os
@preconcurrency import ScreenCaptureKit

/// 轻量级线程安全窗口缩略图 LRU 缓存（严格限制容量防内存增长，既供热悬停 `<5ms` 秒显，也为最小化窗保留最近真实画面）。
public final class DockThumbnailLRUCache: Sendable {
    private struct State {
        var images: [CGWindowID: CGImage] = [:]
        var order: [CGWindowID] = []
    }

    public let capacity: Int
    private let lock = OSAllocatedUnfairLock<State>(initialState: State())

    public init(capacity: Int = 36) {
        self.capacity = max(1, capacity)
    }

    public func image(for windowID: CGWindowID) -> CGImage? {
        guard windowID != kCGNullWindowID else { return nil }
        return lock.withLock { s in
            guard let img = s.images[windowID] else { return nil }
            if let idx = s.order.firstIndex(of: windowID) {
                s.order.remove(at: idx)
                s.order.append(windowID)
            }
            return img
        }
    }

    public func insert(_ image: CGImage, for windowID: CGWindowID) {
        guard windowID != kCGNullWindowID else { return }
        lock.withLock { s in
            s.images[windowID] = image
            if let idx = s.order.firstIndex(of: windowID) {
                s.order.remove(at: idx)
            }
            s.order.append(windowID)
            while s.order.count > capacity {
                let evicted = s.order.removeFirst()
                s.images.removeValue(forKey: evicted)
            }
        }
    }

    public func remove(windowID: CGWindowID) {
        lock.withLock { s in
            s.images.removeValue(forKey: windowID)
            if let idx = s.order.firstIndex(of: windowID) {
                s.order.remove(at: idx)
            }
        }
    }

    public func clear() {
        lock.withLock { s in
            s.images.removeAll()
            s.order.removeAll()
        }
    }

    public var count: Int {
        lock.withLock { $0.images.count }
    }
}

/// 目标应用窗口发现与并发高清缩略图抓取服务：
/// - 融合 `AXWindows`（完整覆盖最小化窗与精准标题）与 `SCShareableContent`（覆盖当前与后台遮挡窗）；
/// - 使用 `SCScreenshotManager.captureImage` 并发抓取 `520px` 紧凑高清缩略图（单窗 ~10-20ms，透明底色保原窗圆角）；
/// - 内置 36 槽 `DockThumbnailLRUCache` 实现冷热两阶段极速出图。
public final class AppWindowInventoryService: Sendable {
    public struct DiscoveryResult: Sendable {
        public let items: [DockWindowItem]
        internal let capturableSCWindows: [CGWindowID: SCWindow]
    }

    private struct AXWindowDescriptor: Sendable {
        let windowID: CGWindowID
        let title: String
        let frameInScreen: CGRect
        let isMinimized: Bool
    }

    private static let axQueue = DispatchQueue(label: "com.tei.dock-window-inventory", qos: .userInteractive)
    /// 静态强持有透明 CGColor，供 `SCStreamConfiguration.backgroundColor`（`assign` 弱属性）安全使用，避免悬空崩溃与黑角。
    private static let clearBackgroundColor: CGColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
    private static let minWindowWidth: CGFloat = 160
    private static let minWindowHeight: CGFloat = 100
    private static let maxConcurrentThumbnails: Int = 8
    private static let maxThumbnailWidth: CGFloat = 520
    private static let maxThumbnailHeight: CGFloat = 360

    public let thumbnailCache: DockThumbnailLRUCache

    public init(thumbnailCache: DockThumbnailLRUCache = DockThumbnailLRUCache(capacity: 36)) {
        self.thumbnailCache = thumbnailCache
    }

    /// 第一阶段（极速 `< 15ms`）：枚举目标应用全部真实用户窗口（自动过滤 Chrome/微信/Typora 的隐藏离屏幽灵窗），并附带 LRU 缓存缩略图以供立即渲染。
    public func discoverWindows(
        for app: DockHoveredApp,
        primaryDisplayHeight: CGFloat,
        isAppHidden: Bool = false
    ) async -> DiscoveryResult {
        let pid = app.pid
        let appName = app.localizedName

        async let axTask: [AXWindowDescriptor] = queryAXWindows(
            pid: pid,
            primaryDisplayHeight: primaryDisplayHeight
        )
        async let scTask: [SCWindow] = querySCWindows(pid: pid)
        let onScreenCGIDs = Self.queryOnScreenCGWindowIDs(pid: pid)

        let axWindows = await axTask
        let scWindows = await scTask

        let scByID: [CGWindowID: SCWindow] = Dictionary(
            scWindows.map { ($0.windowID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var merged: [DockWindowItem] = []
        var seenIDs = Set<CGWindowID>()

        // 1. 以 AXWindows 为权威真实用户窗口源（过滤应用隐藏缓存池里的离屏幽灵窗，保留当前桌面在屏窗、最小化窗与 ⌘H 隐藏应用窗）
        for axWin in axWindows {
            let wid = axWin.windowID
            if wid != kCGNullWindowID && seenIDs.contains(wid) {
                continue
            }
            let scMatch = (wid != kCGNullWindowID) ? scByID[wid] : nil
            let isOnScreen = (scMatch?.isOnScreen == true) || onScreenCGIDs.contains(wid)
            guard Self.shouldIncludeAXWindow(
                windowID: wid,
                isMinimized: axWin.isMinimized,
                isAppHidden: isAppHidden,
                isOnScreen: isOnScreen,
                frameSize: axWin.frameInScreen.size
            ) else {
                continue
            }

            if wid != kCGNullWindowID {
                seenIDs.insert(wid)
            }
            let scFallbackTitle = scMatch?.title ?? ""
            let resolvedTitle = axWin.title.isEmpty ? scFallbackTitle : axWin.title
            let cachedThumb = thumbnailCache.image(for: wid)
            merged.append(
                DockWindowItem(
                    windowID: wid,
                    ownerPID: pid,
                    title: resolvedTitle,
                    appName: appName,
                    frameInScreen: axWin.frameInScreen,
                    isMinimized: axWin.isMinimized,
                    thumbnail: cachedThumb
                )
            )
        }

        // 2. 仅补充确实在屏（isOnScreen == true）且为有效常规尺寸的 SCWindow，彻底杜绝 Chrome 地址栏下拉框/微信预分配离屏黑窗等幽灵项
        for scWin in scWindows {
            guard !seenIDs.contains(scWin.windowID) else { continue }
            guard Self.shouldIncludeFallbackSCWindow(
                isOnScreen: scWin.isOnScreen,
                onScreenCGList: onScreenCGIDs.contains(scWin.windowID),
                title: scWin.title,
                frameSize: scWin.frame.size
            ) else {
                continue
            }
            seenIDs.insert(scWin.windowID)
            let appKitFrame = CoordinateConverter.quartzToAppKit(
                rect: scWin.frame,
                primaryDisplayHeight: primaryDisplayHeight
            )
            let cachedThumb = thumbnailCache.image(for: scWin.windowID)
            merged.append(
                DockWindowItem(
                    windowID: scWin.windowID,
                    ownerPID: pid,
                    title: scWin.title ?? "",
                    appName: appName,
                    frameInScreen: appKitFrame,
                    isMinimized: false,
                    thumbnail: cachedThumb
                )
            )
        }

        // 活跃窗口排前，最小化窗口排后，内部保留相对顺序
        let ordered = Self.orderWindows(merged)
        return DiscoveryResult(items: ordered, capturableSCWindows: scByID)
    }

    /// 纯逻辑幽灵窗判定（AX 通道）：仅放行在屏窗、最小化窗、或所属应用整体被 `⌘H` 隐藏时的真实窗口。
    public static func shouldIncludeAXWindow(
        windowID: CGWindowID,
        isMinimized: Bool,
        isAppHidden: Bool,
        isOnScreen: Bool,
        frameSize: CGSize
    ) -> Bool {
        if isMinimized { return true }
        guard frameSize.width >= minWindowWidth && frameSize.height >= minWindowHeight else { return false }
        if isOnScreen || isAppHidden { return true }
        // 若无法解析 CGWindowID，作为极少数非标准应用容错放行
        return windowID == kCGNullWindowID
    }

    /// 纯逻辑幽灵窗判定（SCWindow 兜底通道）：严格要求真正在屏，过滤 Chrome 隐藏地址栏/工具条与微信/Typora 离屏复用池窗口。
    public static func shouldIncludeFallbackSCWindow(
        isOnScreen: Bool,
        onScreenCGList: Bool,
        title: String?,
        frameSize: CGSize
    ) -> Bool {
        guard isOnScreen && onScreenCGList else { return false }
        guard frameSize.width >= minWindowWidth && frameSize.height >= minWindowHeight else { return false }
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedTitle.isEmpty {
            // 无标题的细长条浮层（如 Chrome 1920×80 工具条 / 1488×178 下拉框）一律过滤
            let aspect = max(frameSize.width / max(1, frameSize.height), frameSize.height / max(1, frameSize.width))
            if frameSize.height < 180 || aspect > 4.5 {
                return false
            }
        }
        return true
    }

    private static func queryOnScreenCGWindowIDs(pid: pid_t) -> Set<CGWindowID> {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }
        var ids = Set<CGWindowID>()
        for dict in list {
            let ownerPID = pid_t((dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0)
            guard ownerPID == pid else { continue }
            let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }
            let alpha = (dict[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0.01 else { continue }
            if let num = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value, num != kCGNullWindowID {
                ids.insert(num)
            }
        }
        return ids
    }

    /// 第二阶段：并发抓取最新窗口高清缩略图（最多并发 8 个非最小化窗），写入缓存并通过回调增量推送。
    public func captureLiveThumbnails(
        from discovery: DiscoveryResult,
        onThumbnailCaptured: @escaping @Sendable (CGWindowID, CGImage) -> Void
    ) async {
        let targets: [SCWindow] = discovery.items
            .filter { !$0.isMinimized }
            .compactMap { discovery.capturableSCWindows[$0.windowID] }
            .prefix(Self.maxConcurrentThumbnails)
            .map { $0 }

        guard !targets.isEmpty else { return }

        await withTaskGroup(of: (CGWindowID, CGImage)?.self) { group in
            for scWin in targets {
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    guard let img = await Self.captureSingleThumbnail(for: scWin) else { return nil }
                    return (scWin.windowID, img)
                }
            }

            for await result in group {
                guard !Task.isCancelled else { break }
                if let (wid, img) = result {
                    thumbnailCache.insert(img, for: wid)
                    onThumbnailCaptured(wid, img)
                }
            }
        }
    }

    /// 纯逻辑过滤与排序（开放供单元测试验证）：过滤非法小窗并令正常窗口始终排在最小化窗口之前。
    public static func orderWindows(_ items: [DockWindowItem]) -> [DockWindowItem] {
        let valid = items.filter {
            $0.isMinimized || ($0.frameInScreen.width >= minWindowWidth && $0.frameInScreen.height >= minWindowHeight)
        }
        let active = valid.filter { !$0.isMinimized }
        let minimized = valid.filter { $0.isMinimized }
        return active + minimized
    }

    /// 根据原始窗口逻辑尺寸计算等比偶数像素缩略图分辨率。
    public static func computeThumbnailPixelSize(for windowSize: CGSize) -> (width: Int, height: Int) {
        let rawW = max(16.0, windowSize.width)
        let rawH = max(16.0, windowSize.height)
        let scale = min(maxThumbnailWidth / rawW, maxThumbnailHeight / rawH, 2.0)
        let w = max(64, (Int((rawW * scale).rounded()) / 2) * 2)
        let h = max(40, (Int((rawH * scale).rounded()) / 2) * 2)
        return (w, h)
    }

    // MARK: - 私有后台查询与单窗截图

    private func queryAXWindows(
        pid: pid_t,
        primaryDisplayHeight: CGFloat
    ) async -> [AXWindowDescriptor] {
        await withCheckedContinuation { continuation in
            Self.axQueue.async {
                let rawWindows = DockAXWindowBridge.copyWindows(of: pid, timeout: 0.15)
                var result: [AXWindowDescriptor] = []
                result.reserveCapacity(rawWindows.count)

                for win in rawWindows {
                    AXUIElementSetMessagingTimeout(win, 0.08)
                    let subrole = DockAXWindowBridge.copyString(kAXSubroleAttribute, from: win) ?? ""
                    let isMinimized = DockAXWindowBridge.copyBool(kAXMinimizedAttribute, from: win) ?? false
                    let title = (DockAXWindowBridge.copyString(kAXTitleAttribute, from: win) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)

                    // 保留标准应用窗口与有标题对话框，过滤悬浮工具提示/未知系统装饰窗
                    let isStandard = (subrole == (kAXStandardWindowSubrole as String)) || subrole.isEmpty
                    let isTitledDialog = (subrole == (kAXDialogSubrole as String)) && !title.isEmpty
                    guard isStandard || isTitledDialog || isMinimized else { continue }

                    let appKitFrame: CGRect
                    if let qRect = DockAXWindowBridge.copyQuartzFrame(from: win) {
                        appKitFrame = CoordinateConverter.quartzToAppKit(
                            rect: qRect,
                            primaryDisplayHeight: primaryDisplayHeight
                        )
                    } else {
                        appKitFrame = .zero
                    }

                    if !isMinimized {
                        guard appKitFrame.width >= Self.minWindowWidth,
                              appKitFrame.height >= Self.minWindowHeight else {
                            continue
                        }
                    }

                    let wid = DockAXWindowBridge.windowID(of: win) ?? kCGNullWindowID
                    result.append(
                        AXWindowDescriptor(
                            windowID: wid,
                            title: title,
                            frameInScreen: appKitFrame,
                            isMinimized: isMinimized
                        )
                    )
                }

                continuation.resume(returning: result)
            }
        }
    }

    private func querySCWindows(pid: pid_t) async -> [SCWindow] {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: false
            )
            return content.windows.filter { win in
                guard win.owningApplication?.processID == pid else { return false }
                guard win.windowLayer == 0 else { return false }
                return win.frame.width >= Self.minWindowWidth && win.frame.height >= Self.minWindowHeight
            }
        } catch {
            return []
        }
    }

    private static func captureSingleThumbnail(for scWindow: SCWindow) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        let size = computeThumbnailPixelSize(for: scWindow.frame.size)
        config.width = size.width
        config.height = size.height
        config.scalesToFit = true
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        config.backgroundColor = Self.clearBackgroundColor
        if #available(macOS 15.0, *) {
            config.captureDynamicRange = .SDR
        }
        return try? await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )
    }
}
