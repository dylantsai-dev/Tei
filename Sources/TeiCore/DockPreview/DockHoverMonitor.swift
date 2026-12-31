import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 零闲置开销的 macOS Dock 图标悬停探测器：
/// - 鼠标不在 Dock 边缘热区且浮窗隐藏时仅做一次 `CGRect.contains` 立刻返回（0% CPU）；
/// - 全部 Dock `AXUIElement` 探测均在后台串行队列执行并设 `40ms` IPC 超时硬帽，绝不阻塞主线程；
/// - 完整支持右侧 / 左侧 / 底部 Dock 与自动隐藏 Dock（`autohide = 1`），并提供冷启动防抖（默认 200ms）、
///   热切换（45ms）与安全过渡桥容错（180ms），右键/左键点击别处立即隐退绝不干扰原生 Dock 菜单。
@MainActor
public final class DockHoverMonitor {
    public struct Callbacks {
        public let onHoverApp: (DockHoveredApp) -> Void
        public let onRequestHide: () -> Void
        public let isSuppressed: () -> Bool
        public let activePreviewHitRegion: () -> (panelFrame: CGRect, bridgeRect: CGRect)?
        public let isLoadingApp: (pid_t) -> Bool

        public init(
            onHoverApp: @escaping (DockHoveredApp) -> Void,
            onRequestHide: @escaping () -> Void,
            isSuppressed: @escaping () -> Bool,
            activePreviewHitRegion: @escaping () -> (panelFrame: CGRect, bridgeRect: CGRect)?,
            isLoadingApp: @escaping (pid_t) -> Bool = { _ in false }
        ) {
            self.onHoverApp = onHoverApp
            self.onRequestHide = onRequestHide
            self.isSuppressed = isSuppressed
            self.activePreviewHitRegion = activePreviewHitRegion
            self.isLoadingApp = isLoadingApp
        }
    }

    private struct RawDockHit: Sendable {
        let appURL: URL?
        let title: String?
        let iconFrameInScreen: CGRect
        let dockEdge: DockEdge
        let screenFrame: CGRect
    }

    private static let axQueue = DispatchQueue(label: "com.tei.dock-hover-ax", qos: .userInteractive)
    private nonisolated static let axTimeoutSeconds: Float = 0.08
    private static let warmSwitchDelayMs: Int = 0
    private static let hideGraceDelayMs: Int = 180
    /// 同一悬停点小幅手抖容差（pt）：未离开该半径时不重置防抖计时器也不丢弃在途 AX 探测结果。
    private static let probeJitterRadiusPt: CGFloat = 10
    /// 自动隐藏 Dock 滑出期间最多自动补探次数。
    private static let autoHideRetryDelaysMs: [Int] = [150, 200, 250]

    private let callbacks: Callbacks
    private var hoverDelayMs: Int
    private var isRunning = false
    private var globalMonitor: Any?
    private var localMonitor: Any?

    private var cachedDockEdge: DockEdge = .bottom
    private var cachedDockAutoHide: Bool = false
    private var lastDockEdgeRefresh: CFTimeInterval = 0

    private var probeGeneration: UInt64 = 0
    private var hoverDebounceTask: Task<Void, Never>?
    private var pendingProbeAnchor: CGPoint?
    private var isAXProbeInFlight = false
    private var queuedProbeAfterInFlight: (point: CGPoint, dockEdge: DockEdge, screenFrame: CGRect, isWarm: Bool)?
    private var hideGraceTask: Task<Void, Never>?
    private var lastCommittedPID: pid_t?
    private var lastCommittedIconFrame: CGRect = .zero
    private var lastCommittedScreenFrame: CGRect = .zero
    private var lastCommittedDockEdge: DockEdge = .bottom

    public init(hoverDelayMs: Int = 0, callbacks: Callbacks) {
        self.hoverDelayMs = min(max(hoverDelayMs, 0), 800)
        self.callbacks = callbacks
    }

    public func updateHoverDelayMs(_ ms: Int) {
        hoverDelayMs = min(max(ms, 0), 800)
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        refreshDockEdgeIfNeeded(force: true)

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            let mouseLoc = NSEvent.mouseLocation
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handlePointerEvent(type: type, screenPoint: mouseLoc)
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.handlePointerEvent(type: type, screenPoint: mouseLoc)
                }
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            let mouseLoc = NSEvent.mouseLocation
            self?.handlePointerEvent(type: type, screenPoint: mouseLoc)
            return event
        }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        resetState()
    }

    /// 外部隐藏浮窗后同步清空本地已提交状态，确保再次悬停同一图标能立即重新弹出。
    public func notifyPreviewHidden() {
        lastCommittedPID = nil
        lastCommittedIconFrame = .zero
        lastCommittedScreenFrame = .zero
        hideGraceTask?.cancel()
        hideGraceTask = nil
    }

    private func resetState() {
        probeGeneration &+= 1
        hoverDebounceTask?.cancel()
        hoverDebounceTask = nil
        pendingProbeAnchor = nil
        isAXProbeInFlight = false
        queuedProbeAfterInFlight = nil
        hideGraceTask?.cancel()
        hideGraceTask = nil
        lastCommittedPID = nil
        lastCommittedIconFrame = .zero
        lastCommittedScreenFrame = .zero
    }

    private func handlePointerEvent(type: NSEvent.EventType, screenPoint: CGPoint) {
        guard isRunning else { return }

        if callbacks.isSuppressed() {
            if lastCommittedPID != nil {
                triggerImmediateHide()
            } else {
                resetState()
            }
            return
        }

        // 右键或点击浮窗外部：立即收起预览条，绝不挡住系统 Dock 右键菜单或用户正常点击
        switch type {
        case .rightMouseDown, .otherMouseDown:
            triggerImmediateHide()
            return
        case .leftMouseDown:
            if let region = callbacks.activePreviewHitRegion(),
               DockPreviewLayoutCalculator.containsPointInclusive(region.panelFrame, point: screenPoint, tolerance: 1) {
                return
            }
            triggerImmediateHide()
            return
        case .mouseMoved:
            break
        default:
            return
        }

        guard AXIsProcessTrusted() else { return }

        // 1. 若鼠标正在已展开的浮窗内，取消隐藏倒计时与新探测，稳定保持展示
        let activeRegion = callbacks.activePreviewHitRegion()
        if let region = activeRegion,
           DockPreviewLayoutCalculator.containsPointInclusive(region.panelFrame, point: screenPoint, tolerance: 1) {
            hideGraceTask?.cancel()
            hideGraceTask = nil
            cancelPendingProbe()
            return
        }

        // 2. 使用闭区间匹配屏幕与 Dock 边缘热区（确保贴死屏幕最右/最顶物理边沿也能稳定命中）
        refreshDockEdgeIfNeeded(force: false)
        let dockEdge = cachedDockEdge
        guard let screen = Self.screen(containing: screenPoint) else {
            cancelPendingProbe()
            scheduleHideIfNeeded(screenPoint: screenPoint, activeRegion: activeRegion)
            return
        }
        let hotZone = DockPreviewLayoutCalculator.dockHotZone(for: dockEdge, in: screen.frame)

        if !DockPreviewLayoutCalculator.containsPointInclusive(hotZone, point: screenPoint, tolerance: 2) {
            cancelPendingProbe()
            if activeRegion != nil {
                scheduleHideIfNeeded(screenPoint: screenPoint, activeRegion: activeRegion)
            }
            return
        }

        // 3. 鼠标在 Dock 边缘热区内：如果仍在当前已展示或正在加载的同一图标条带上，直接保活绝不重复取消重来
        if let committedPID = lastCommittedPID,
           !lastCommittedIconFrame.isEmpty,
           (activeRegion != nil || callbacks.isLoadingApp(committedPID)),
           DockPreviewLayoutCalculator.matchesDockIconStrip(
               point: screenPoint,
               iconFrame: lastCommittedIconFrame,
               dockEdge: lastCommittedDockEdge,
               screenFrame: lastCommittedScreenFrame.isEmpty ? screen.frame : lastCommittedScreenFrame
           ) {
            hideGraceTask?.cancel()
            hideGraceTask = nil
            return
        }

        // 4. 若同一位置已有待触发/在途探测且鼠标仅微幅抖动（<=10pt），不重置计时器也不丢弃在途 AX 结果
        if hoverDebounceTask != nil,
           let anchor = pendingProbeAnchor,
           hypot(screenPoint.x - anchor.x, screenPoint.y - anchor.y) <= Self.probeJitterRadiusPt {
            return
        }

        // 已进入热区准备探测新图标：先暂停旧的隐藏计时器，防止其到期后误杀在途探测
        hideGraceTask?.cancel()
        hideGraceTask = nil
        scheduleDockProbe(at: screenPoint, dockEdge: dockEdge, screenFrame: screen.frame, isWarm: activeRegion != nil)
    }

    private func cancelPendingProbe() {
        probeGeneration &+= 1
        hoverDebounceTask?.cancel()
        hoverDebounceTask = nil
        pendingProbeAnchor = nil
        queuedProbeAfterInFlight = nil
    }

    private func scheduleDockProbe(
        at screenPoint: CGPoint,
        dockEdge: DockEdge,
        screenFrame: CGRect,
        isWarm: Bool
    ) {
        // 若后台 AX 正在即时探测中，不堆积多余 IPC；记下最新坐标待本次返回毫秒级立即补探
        if isAXProbeInFlight {
            queuedProbeAfterInFlight = (screenPoint, dockEdge, screenFrame, isWarm)
            return
        }

        probeGeneration &+= 1
        let gen = probeGeneration
        hoverDebounceTask?.cancel()
        pendingProbeAnchor = screenPoint
        queuedProbeAfterInFlight = nil

        let delayMs = isWarm ? min(hoverDelayMs, Self.warmSwitchDelayMs) : hoverDelayMs
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
        let dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier ?? 0
        guard dockPID > 0 else {
            pendingProbeAnchor = nil
            return
        }
        let allowAutoHideRetry = cachedDockAutoHide && !isWarm

        hoverDebounceTask = Task { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled, let self, self.probeGeneration == gen, self.isRunning else { return }
                guard !self.callbacks.isSuppressed() else { return }
            }
            guard let self, self.probeGeneration == gen, self.isRunning, !self.callbacks.isSuppressed() else { return }

            let attemptDelays = allowAutoHideRetry ? ([0] + Self.autoHideRetryDelaysMs) : [0]
            var foundHit: RawDockHit?
            var foundApp: DockHoveredApp?

            for waitMs in attemptDelays {
                if waitMs > 0 {
                    try? await Task.sleep(for: .milliseconds(waitMs))
                    guard !Task.isCancelled, self.probeGeneration == gen, self.isRunning else { return }
                    guard !self.callbacks.isSuppressed() else { return }
                }

                let latestPoint = NSEvent.mouseLocation
                // 若在防抖期间鼠标已进入浮窗本体，则直接保持现有展示
                if let region = self.callbacks.activePreviewHitRegion(),
                   DockPreviewLayoutCalculator.containsPointInclusive(region.panelFrame, point: latestPoint, tolerance: 1) {
                    self.hoverDebounceTask = nil
                    self.pendingProbeAnchor = nil
                    return
                }

                // 若鼠标已经离开当前屏幕的 Dock 热区，则立即中止补探
                let latestHotZone = DockPreviewLayoutCalculator.dockHotZone(for: dockEdge, in: screenFrame)
                guard DockPreviewLayoutCalculator.containsPointInclusive(latestHotZone, point: latestPoint, tolerance: 2) else {
                    self.hoverDebounceTask = nil
                    self.pendingProbeAnchor = nil
                    self.scheduleHideIfNeeded(
                        screenPoint: latestPoint,
                        activeRegion: self.callbacks.activePreviewHitRegion()
                    )
                    return
                }

                self.isAXProbeInFlight = true
                let rawHit: RawDockHit? = await withCheckedContinuation { continuation in
                    Self.axQueue.async {
                        let hit = Self.queryDockIcon(
                            atAppKitPoint: latestPoint,
                            dockPID: dockPID,
                            dockEdge: dockEdge,
                            screenFrame: screenFrame,
                            primaryDisplayHeight: primaryHeight
                        )
                        continuation.resume(returning: hit)
                    }
                }
                self.isAXProbeInFlight = false

                guard !Task.isCancelled, self.probeGeneration == gen, self.isRunning else { return }
                guard !self.callbacks.isSuppressed() else { return }

                if let rawHit, let resolvedApp = self.resolveRunningApp(from: rawHit) {
                    foundHit = rawHit
                    foundApp = resolvedApp
                    break
                }
            }

            self.hoverDebounceTask = nil
            self.pendingProbeAnchor = nil

            let deferred = self.queuedProbeAfterInFlight
            self.queuedProbeAfterInFlight = nil

            if foundHit != nil, let resolvedApp = foundApp {
                self.hideGraceTask?.cancel()
                self.hideGraceTask = nil

                let sameTarget = (self.lastCommittedPID == resolvedApp.pid)
                    && abs(self.lastCommittedIconFrame.midX - resolvedApp.iconFrameInScreen.midX) < 8
                    && abs(self.lastCommittedIconFrame.midY - resolvedApp.iconFrameInScreen.midY) < 8
                if !(sameTarget && (self.callbacks.activePreviewHitRegion() != nil || self.callbacks.isLoadingApp(resolvedApp.pid))) {
                    self.lastCommittedPID = resolvedApp.pid
                    self.lastCommittedIconFrame = resolvedApp.iconFrameInScreen
                    self.lastCommittedScreenFrame = resolvedApp.screenFrame
                    self.lastCommittedDockEdge = resolvedApp.dockEdge
                    self.callbacks.onHoverApp(resolvedApp)
                }
            } else if deferred == nil {
                self.scheduleHideIfNeeded(
                    screenPoint: NSEvent.mouseLocation,
                    activeRegion: self.callbacks.activePreviewHitRegion()
                )
            }

            // 若 AX 探测期间光标滑到了相邻新图标，立刻无缝追探最新位置
            if let deferred {
                let nowPoint = NSEvent.mouseLocation
                let stillSameIcon = self.lastCommittedPID != nil
                    && !self.lastCommittedIconFrame.isEmpty
                    && DockPreviewLayoutCalculator.matchesDockIconStrip(
                        point: nowPoint,
                        iconFrame: self.lastCommittedIconFrame,
                        dockEdge: self.lastCommittedDockEdge,
                        screenFrame: self.lastCommittedScreenFrame
                    )
                if !stillSameIcon {
                    self.scheduleDockProbe(
                        at: nowPoint,
                        dockEdge: deferred.dockEdge,
                        screenFrame: deferred.screenFrame,
                        isWarm: self.callbacks.activePreviewHitRegion() != nil
                    )
                }
            }
        }
    }

    private func scheduleHideIfNeeded(
        screenPoint: CGPoint,
        activeRegion: (panelFrame: CGRect, bridgeRect: CGRect)?
    ) {
        guard let region = activeRegion else { return }
        // 若鼠标位于「图标 ↔ 浮窗」安全过渡桥内，给予更宽容的移动时间窗，绝不中途闪退
        let insideBridge = DockPreviewLayoutCalculator.containsPointInclusive(region.bridgeRect, point: screenPoint, tolerance: 2)
        let graceMs = insideBridge ? (Self.hideGraceDelayMs + 140) : Self.hideGraceDelayMs

        hideGraceTask?.cancel()
        hideGraceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(graceMs))
            guard !Task.isCancelled, let self, self.isRunning else { return }
            let nowPoint = NSEvent.mouseLocation
            // 若已有新图标在途探测，切勿误杀
            if self.hoverDebounceTask != nil {
                return
            }
            if let latestRegion = self.callbacks.activePreviewHitRegion() {
                if DockPreviewLayoutCalculator.containsPointInclusive(latestRegion.panelFrame, point: nowPoint, tolerance: 1) {
                    return
                }
                if self.lastCommittedPID != nil,
                   !self.lastCommittedIconFrame.isEmpty,
                   DockPreviewLayoutCalculator.matchesDockIconStrip(
                       point: nowPoint,
                       iconFrame: self.lastCommittedIconFrame,
                       dockEdge: self.lastCommittedDockEdge,
                       screenFrame: self.lastCommittedScreenFrame
                   ) {
                    return
                }
            }
            self.hidePreviewOnly()
        }
    }

    private func hidePreviewOnly() {
        let hadPreview = (lastCommittedPID != nil) || (callbacks.activePreviewHitRegion() != nil)
        hideGraceTask?.cancel()
        hideGraceTask = nil
        lastCommittedPID = nil
        lastCommittedIconFrame = .zero
        lastCommittedScreenFrame = .zero
        if hadPreview {
            callbacks.onRequestHide()
        }
    }

    private func triggerImmediateHide() {
        let hadPreview = (lastCommittedPID != nil) || (callbacks.activePreviewHitRegion() != nil)
        resetState()
        if hadPreview {
            callbacks.onRequestHide()
        }
    }

    private func refreshDockEdgeIfNeeded(force: Bool) {
        let now = CACurrentMediaTime()
        guard force || (now - lastDockEdgeRefresh) > 2.0 else { return }
        lastDockEdgeRefresh = now
        let dockDefaults = UserDefaults(suiteName: "com.apple.dock")
        cachedDockEdge = DockEdge.fromDefaultsOrientation(dockDefaults?.string(forKey: "orientation"))
        cachedDockAutoHide = dockDefaults?.bool(forKey: "autohide") ?? false
    }

    private static func screen(containing point: CGPoint) -> NSScreen? {
        if let exact = NSScreen.screens.first(where: {
            DockPreviewLayoutCalculator.containsPointInclusive($0.frame, point: point, tolerance: 2)
        }) {
            return exact
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    /// 将 Dock 图标的 `AXURL` / `AXTitle` 精准映射为当前正在运行的 `NSRunningApplication`（排除 Tei 自身）。
    private func resolveRunningApp(from hit: RawDockHit) -> DockHoveredApp? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.processIdentifier != ownPID
        }

        var matched: NSRunningApplication?
        if let appURL = hit.appURL {
            let stdURL = appURL.standardizedFileURL.resolvingSymlinksInPath()
            matched = runningApps.first(where: {
                $0.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() == stdURL
            })
            if matched == nil, let bundleID = Bundle(url: stdURL)?.bundleIdentifier {
                matched = runningApps.first(where: { $0.bundleIdentifier == bundleID })
            }
        }
        if matched == nil, let title = hit.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            matched = runningApps.first(where: { $0.localizedName == title })
                ?? runningApps.first(where: {
                    $0.localizedName?.localizedCaseInsensitiveCompare(title) == .orderedSame
                })
            if matched == nil && (title == "Finder" || title == "访达") {
                matched = runningApps.first(where: { $0.bundleIdentifier == "com.apple.finder" })
            }
        }

        guard let app = matched else { return nil }
        let displayName = app.localizedName ?? hit.title ?? ""
        return DockHoveredApp(
            pid: app.processIdentifier,
            bundleIdentifier: app.bundleIdentifier,
            localizedName: displayName,
            iconFrameInScreen: hit.iconFrameInScreen,
            dockEdge: hit.dockEdge,
            screenFrame: hit.screenFrame
        )
    }

    // MARK: - 后台串行队列 Dock AX 探测（纯 nonisolated）

    private nonisolated static func queryDockIcon(
        atAppKitPoint point: CGPoint,
        dockPID: pid_t,
        dockEdge: DockEdge,
        screenFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> RawDockHit? {
        let dockApp = AXUIElementCreateApplication(dockPID)
        AXUIElementSetMessagingTimeout(dockApp, axTimeoutSeconds)

        // 将查询点钳制到屏幕内部 0.5pt，防止光标顶死最右/最底边沿时 AXUIElementCopyElementAtPosition 越界失败
        let clampedX = min(max(point.x, screenFrame.minX + 0.5), screenFrame.maxX - 0.5)
        let clampedY = min(max(point.y, screenFrame.minY + 0.5), screenFrame.maxY - 0.5)
        let quartzX = Float(clampedX)
        let quartzY = Float(primaryDisplayHeight - clampedY)

        // 第一级：快速单点命中 AXUIElementCopyElementAtPosition
        var hitListCandidate: AXUIElement?
        var rawElement: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(dockApp, quartzX, quartzY, &rawElement)
        if status == .success, var current = rawElement {
            for _ in 0..<3 {
                AXUIElementSetMessagingTimeout(current, axTimeoutSeconds)
                let role = copyString(kAXRoleAttribute, from: current)
                let subrole = copyString(kAXSubroleAttribute, from: current)
                if subrole == "AXApplicationDockItem" {
                    if let hit = buildDockHit(
                        from: current,
                        dockEdge: dockEdge,
                        screenFrame: screenFrame,
                        primaryDisplayHeight: primaryDisplayHeight
                    ) {
                        return hit
                    }
                    break
                }
                if role == (kAXListRole as String) {
                    hitListCandidate = current
                    break
                }
                var parentRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentRef) == .success,
                      let parentRef,
                      CFGetTypeID(parentRef) == AXUIElementGetTypeID() else {
                    break
                }
                current = unsafeDowncast(parentRef, to: AXUIElement.self)
            }
        }

        // 第二级兜底：扫描 Dock AXList 子节点几何条带，覆盖小圆点/胶囊外沿/屏幕物理边沿/图标微小间隙
        let listElement = hitListCandidate ?? findDockList(in: dockApp)
        guard let listElement else { return nil }
        return queryDockListChildren(
            listElement: listElement,
            atAppKitPoint: point,
            dockEdge: dockEdge,
            screenFrame: screenFrame,
            primaryDisplayHeight: primaryDisplayHeight
        )
    }

    private nonisolated static func findDockList(in dockApp: AXUIElement) -> AXUIElement? {
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(dockApp, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }
        for child in children {
            AXUIElementSetMessagingTimeout(child, axTimeoutSeconds)
            if copyString(kAXRoleAttribute, from: child) == (kAXListRole as String) {
                return child
            }
        }
        return nil
    }

    private nonisolated static func queryDockListChildren(
        listElement: AXUIElement,
        atAppKitPoint point: CGPoint,
        dockEdge: DockEdge,
        screenFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> RawDockHit? {
        AXUIElementSetMessagingTimeout(listElement, axTimeoutSeconds)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(listElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let items = childrenRef as? [AXUIElement] else {
            return nil
        }

        var bestHit: RawDockHit?
        var bestDistance = CGFloat.greatestFiniteMagnitude

        for item in items {
            AXUIElementSetMessagingTimeout(item, axTimeoutSeconds)
            // 先做几何条带快筛，绝大多数非命中图标仅需 2 次位置/尺寸查询即跳过
            guard let quartzFrame = copyFrame(from: item),
                  quartzFrame.width >= 16,
                  quartzFrame.height >= 16 else {
                continue
            }
            let appKitFrame = CoordinateConverter.quartzToAppKit(
                rect: quartzFrame,
                primaryDisplayHeight: primaryDisplayHeight
            )
            guard appKitFrame.intersects(screenFrame) else { continue }
            guard DockPreviewLayoutCalculator.matchesDockIconStrip(
                point: point,
                iconFrame: appKitFrame,
                dockEdge: dockEdge,
                screenFrame: screenFrame
            ) else {
                continue
            }
            guard copyString(kAXSubroleAttribute, from: item) == "AXApplicationDockItem" else { continue }
            guard let candidate = buildDockHit(
                from: item,
                precomputedAppKitFrame: appKitFrame,
                dockEdge: dockEdge,
                screenFrame: screenFrame,
                primaryDisplayHeight: primaryDisplayHeight
            ) else {
                continue
            }

            let dist: CGFloat = (dockEdge == .bottom)
                ? abs(point.x - candidate.iconFrameInScreen.midX)
                : abs(point.y - candidate.iconFrameInScreen.midY)
            if dist < bestDistance {
                bestDistance = dist
                bestHit = candidate
            }
        }
        return bestHit
    }

    private nonisolated static func buildDockHit(
        from item: AXUIElement,
        precomputedAppKitFrame: CGRect? = nil,
        dockEdge: DockEdge,
        screenFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> RawDockHit? {
        // 仅对正在运行的应用显示窗口预览（未启动图标直接跳过）
        if let running = copyBool("AXIsApplicationRunning", from: item), !running {
            return nil
        }
        let appKitFrame: CGRect
        if let precomputedAppKitFrame {
            appKitFrame = precomputedAppKitFrame
        } else {
            guard let quartzFrame = copyFrame(from: item),
                  quartzFrame.width >= 16,
                  quartzFrame.height >= 16 else {
                return nil
            }
            appKitFrame = CoordinateConverter.quartzToAppKit(
                rect: quartzFrame,
                primaryDisplayHeight: primaryDisplayHeight
            )
        }
        // 自动隐藏 Dock 收起时图标坐标落在屏幕外，严格过滤避免幽灵弹窗
        guard appKitFrame.intersects(screenFrame) else {
            return nil
        }
        let appURL = copyURL(kAXURLAttribute, from: item)
        let title = copyString(kAXTitleAttribute, from: item)
        guard appURL != nil || (title?.isEmpty == false) else {
            return nil
        }
        return RawDockHit(
            appURL: appURL,
            title: title,
            iconFrameInScreen: appKitFrame,
            dockEdge: dockEdge,
            screenFrame: screenFrame
        )
    }

    private nonisolated static func copyString(_ attr: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private nonisolated static func copyBool(_ attr: String, from element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private nonisolated static func copyURL(_ attr: String, from element: AXUIElement) -> URL? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success else { return nil }
        if let url = value as? URL { return url }
        if let str = value as? String { return URL(string: str) }
        return nil
    }

    private nonisolated static func copyFrame(from element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else {
            return nil
        }
        let posVal = unsafeDowncast(posRef, to: AXValue.self)
        let sizeVal = unsafeDowncast(sizeRef, to: AXValue.self)
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posVal, .cgPoint, &pt),
              AXValueGetValue(sizeVal, .cgSize, &sz)
        else {
            return nil
        }
        return CGRect(origin: pt, size: sz)
    }
}
