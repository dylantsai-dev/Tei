import AppKit
import Carbon.HIToolbox
import CoreMedia
import Foundation

/// 录屏期间的轻量全局交互监听器（仅在活跃录制阶段挂载，暂停/结束立即彻底注销）：
/// - 基于 Carbon `RegisterEventHotKey`（独立签名 `TEIR`，零辅助功能权限）监听推拉镜头快捷键：
///   - `⌥Z`：一键丝滑聚焦放大 / 退回全景；
///   - `⌥=`：步进推近放大（`+0.3×`）；
///   - `⌥-`：步进拉远缩小（`-0.3×`）。
/// - 通过 AppKit 全局 + 本地鼠标事件监听捕捉左右键点击坐标（自动排除 Tei 控制条区域），触发视频点击波纹。
@MainActor
public final class RecordingInputMonitor {
    private static let signature: OSType = 0x5445_4952 // "TEIR"（与主截屏快捷键 "TEIK" 严格隔离）
    private static let toggleZoomHotKeyID: UInt32 = 101
    private static let zoomInHotKeyID: UInt32 = 102
    private static let zoomOutHotKeyID: UInt32 = 103

    public struct Handlers {
        public let onToggleZoom: (_ normalizedCursor: CGPoint?) -> Void
        public let onAdjustZoom: (_ delta: CGFloat, _ normalizedCursor: CGPoint?) -> Void
        public let onClick: (_ normalizedPoint: CGPoint, _ kind: RecordingClickKind, _ hostTime: CMTime) -> Void
        public let isIgnoredScreenPoint: (_ screenPoint: CGPoint) -> Bool

        public init(
            onToggleZoom: @escaping (_ normalizedCursor: CGPoint?) -> Void,
            onAdjustZoom: @escaping (_ delta: CGFloat, _ normalizedCursor: CGPoint?) -> Void,
            onClick: @escaping (_ normalizedPoint: CGPoint, _ kind: RecordingClickKind, _ hostTime: CMTime) -> Void,
            isIgnoredScreenPoint: @escaping (_ screenPoint: CGPoint) -> Bool
        ) {
            self.onToggleZoom = onToggleZoom
            self.onAdjustZoom = onAdjustZoom
            self.onClick = onClick
            self.isIgnoredScreenPoint = isIgnoredScreenPoint
        }
    }

    private var captureRectInScreen: CGRect = .zero
    private var handlers: Handlers?
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var isActive = false

    public init() {}

    public func start(captureRectInScreen: CGRect, handlers: Handlers) {
        stop()
        self.captureRectInScreen = captureRectInScreen.standardized
        self.handlers = handlers
        self.isActive = true
        installHotKeys()
        installClickMonitors()
    }

    public func stop() {
        isActive = false
        handlers = nil

        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()

        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }

        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    /// 将当前全局鼠标位置换算到当前录制区域的归一化坐标（左下原点 `[0, 1] × [0, 1]`）。
    public func currentNormalizedCursor() -> CGPoint? {
        Self.normalize(screenPoint: NSEvent.mouseLocation, in: captureRectInScreen)
    }

    /// 线程安全的实时全局鼠标归一化坐标读取器（供 `videoQueue` 60fps 无锁追焦，不阻塞主线程）。
    public nonisolated static func liveNormalizedCursor(
        in captureRectInScreen: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> CGPoint? {
        guard let quartzLoc = CGEvent(source: nil)?.location else { return nil }
        let cocoaPt = CGPoint(x: quartzLoc.x, y: primaryDisplayHeight - quartzLoc.y)
        return normalize(screenPoint: cocoaPt, in: captureRectInScreen)
    }

    public nonisolated static func normalize(
        screenPoint: CGPoint,
        in captureRectInScreen: CGRect
    ) -> CGPoint? {
        let std = captureRectInScreen.standardized
        guard std.width > 1, std.height > 1 else { return nil }
        let u = (screenPoint.x - std.minX) / std.width
        let v = (screenPoint.y - std.minY) / std.height
        guard u >= 0.0, u <= 1.0, v >= 0.0, v <= 1.0 else { return nil }
        return CGPoint(x: u, y: v)
    }

    private func installHotKeys() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let eventRef, let userData else {
                    return OSStatus(eventNotHandledErr)
                }
                var hotKeyID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard paramStatus == noErr, hotKeyID.signature == RecordingInputMonitor.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let monitor = Unmanaged<RecordingInputMonitor>.fromOpaque(userData).takeUnretainedValue()
                let id = hotKeyID.id
                Task { @MainActor in
                    monitor.handleHotKey(id: id)
                }
                return noErr
            },
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        registerOneHotKey(id: Self.toggleZoomHotKeyID, keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(optionKey))
        registerOneHotKey(id: Self.zoomInHotKeyID, keyCode: UInt32(kVK_ANSI_Equal), modifiers: UInt32(optionKey))
        registerOneHotKey(id: Self.zoomOutHotKeyID, keyCode: UInt32(kVK_ANSI_Minus), modifiers: UInt32(optionKey))
    }

    private func registerOneHotKey(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }

    private func handleHotKey(id: UInt32) {
        guard isActive, let handlers else { return }
        let cursor = currentNormalizedCursor()
        switch id {
        case Self.toggleZoomHotKeyID:
            handlers.onToggleZoom(cursor)
        case Self.zoomInHotKeyID:
            handlers.onAdjustZoom(0.3, cursor)
        case Self.zoomOutHotKeyID:
            handlers.onAdjustZoom(-0.3, cursor)
        default:
            break
        }
    }

    private func installClickMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            // 同步当场冻结点击瞬间的鼠标坐标与精确宿主时钟，彻底杜绝异步切回主线程期间高速甩鼠标引发的坐标漂移
            let kind: RecordingClickKind = (event.type == .rightMouseDown) ? .right : .left
            let screenPoint = NSEvent.mouseLocation
            let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
            Task { @MainActor [weak self] in
                self?.handleMouseClick(kind: kind, screenPoint: screenPoint, hostTime: hostTime)
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let kind: RecordingClickKind = (event.type == .rightMouseDown) ? .right : .left
            let screenPoint = NSEvent.mouseLocation
            let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
            self?.handleMouseClick(kind: kind, screenPoint: screenPoint, hostTime: hostTime)
            return event
        }
    }

    private func handleMouseClick(kind: RecordingClickKind, screenPoint: CGPoint, hostTime: CMTime) {
        guard isActive, let handlers else { return }
        guard !handlers.isIgnoredScreenPoint(screenPoint) else { return }
        guard let normalized = Self.normalize(screenPoint: screenPoint, in: captureRectInScreen) else { return }
        handlers.onClick(normalized, kind, hostTime)
    }
}
