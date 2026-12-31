import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

/// 内部共享的 `AXUIElement ↔ CGWindowID` 桥接工具（纯 nonisolated，仅在后台串行队列调用）：
/// - 优先通过动态符号 `_AXUIElementGetWindow` 建立毫秒级零歧义映射；
/// - 同步保留基于「标题 + 屏幕坐标容差」的纯公开 API 兜底匹配，确保跨系统版本稳定。
internal enum DockAXWindowBridge {
    private typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let getWindowFn: AXUIElementGetWindowFn? = {
        guard let sym = dlsym(dlopen(nil, RTLD_LAZY), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(sym, to: AXUIElementGetWindowFn.self)
    }()

    nonisolated static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let fn = getWindowFn else { return nil }
        var wid: CGWindowID = kCGNullWindowID
        guard fn(element, &wid) == .success, wid != kCGNullWindowID else { return nil }
        return wid
    }

    nonisolated static func copyWindows(of pid: pid_t, timeout: Float = 0.08) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
              let windows = ref as? [AXUIElement]
        else {
            return []
        }
        return windows
    }

    nonisolated static func copyString(_ attr: String, from element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    nonisolated static func copyBool(_ attr: String, from element: AXUIElement) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success else { return nil }
        return (ref as? NSNumber)?.boolValue
    }

    nonisolated static func copyQuartzFrame(from element: AXUIElement) -> CGRect? {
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

/// 精准单窗激活与最小化还原服务：
/// - 针对多窗口应用（如 Antigravity / Chrome / Finder），精确将用户点击的那一个窗口提到最前（而非粗暴拉起整个 App 的全部窗口）；
/// - 若目标窗口处于最小化状态，先解除 `kAXMinimizedAttribute` 再设置主窗、触发 `AXRaise` 并激活对应进程。
@MainActor
public final class WindowActivationService {
    private static let axQueue = DispatchQueue(label: "com.tei.dock-window-activate", qos: .userInteractive)

    public init() {}

    public func activate(_ item: DockWindowItem) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? item.frameInScreen.maxY
        let targetPID = item.ownerPID
        let targetWindowID = item.windowID
        let targetTitle = item.title
        let targetFrame = item.frameInScreen

        // 先在后台串行 AX 队列取消最小化并精准抬升目标窗口，再激活所属进程确保跨 Space 与置顶生效
        Self.axQueue.async {
            Self.raiseWindowOnAXQueue(
                pid: targetPID,
                windowID: targetWindowID,
                title: targetTitle,
                appKitFrame: targetFrame,
                primaryDisplayHeight: primaryHeight
            )
            DispatchQueue.main.async {
                if let app = NSRunningApplication(processIdentifier: targetPID), !app.isTerminated {
                    if app.isHidden {
                        app.unhide()
                    }
                    app.activate()
                }
            }
        }
    }

    /// 通过触发目标窗口的原生 `AXCloseButton`（等价点击左上角红点，遇未保存文档会正常弹出保存确认绝不丢稿）关闭单个窗口。
    public func close(
        _ item: DockWindowItem,
        completion: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? item.frameInScreen.maxY
        let targetPID = item.ownerPID
        let targetWindowID = item.windowID
        let targetTitle = item.title
        let targetFrame = item.frameInScreen

        Self.axQueue.async {
            let closed = Self.closeWindowOnAXQueue(
                pid: targetPID,
                windowID: targetWindowID,
                title: targetTitle,
                appKitFrame: targetFrame,
                primaryDisplayHeight: primaryHeight
            )
            DispatchQueue.main.async {
                completion(closed)
            }
        }
    }

    private nonisolated static func findWindowElementOnAXQueue(
        pid: pid_t,
        windowID: CGWindowID,
        title: String,
        appKitFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> AXUIElement? {
        let windows = DockAXWindowBridge.copyWindows(of: pid, timeout: 0.10)
        guard !windows.isEmpty else { return nil }

        if windowID != kCGNullWindowID {
            if let exact = windows.first(where: { win in
                AXUIElementSetMessagingTimeout(win, 0.08)
                return DockAXWindowBridge.windowID(of: win) == windowID
            }) {
                return exact
            }
        }

        // 公开 API 兜底：当无法取得 windowID 时按标题 + 屏幕坐标容差精确匹配
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return windows.first { win in
            AXUIElementSetMessagingTimeout(win, 0.08)
            let wTitle = (DockAXWindowBridge.copyString(kAXTitleAttribute, from: win) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty && wTitle == trimmedTitle {
                return true
            }
            if let qRect = DockAXWindowBridge.copyQuartzFrame(from: win) {
                let akRect = CoordinateConverter.quartzToAppKit(
                    rect: qRect,
                    primaryDisplayHeight: primaryDisplayHeight
                )
                let sameOrigin = abs(akRect.minX - appKitFrame.minX) < 12 && abs(akRect.minY - appKitFrame.minY) < 12
                let sameSize = abs(akRect.width - appKitFrame.width) < 12 && abs(akRect.height - appKitFrame.height) < 12
                return sameOrigin && sameSize
            }
            return false
        }
    }

    private nonisolated static func raiseWindowOnAXQueue(
        pid: pid_t,
        windowID: CGWindowID,
        title: String,
        appKitFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) {
        guard let targetWindow = findWindowElementOnAXQueue(
            pid: pid,
            windowID: windowID,
            title: title,
            appKitFrame: appKitFrame,
            primaryDisplayHeight: primaryDisplayHeight
        ) else {
            return
        }
        AXUIElementSetMessagingTimeout(targetWindow, 0.10)

        if DockAXWindowBridge.copyBool(kAXMinimizedAttribute, from: targetWindow) == true {
            AXUIElementSetAttributeValue(targetWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(targetWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(targetWindow, kAXRaiseAction as CFString)
    }

    private nonisolated static func closeWindowOnAXQueue(
        pid: pid_t,
        windowID: CGWindowID,
        title: String,
        appKitFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> Bool {
        guard let targetWindow = findWindowElementOnAXQueue(
            pid: pid,
            windowID: windowID,
            title: title,
            appKitFrame: appKitFrame,
            primaryDisplayHeight: primaryDisplayHeight
        ) else {
            return false
        }
        AXUIElementSetMessagingTimeout(targetWindow, 0.10)

        var closeButtonRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(targetWindow, kAXCloseButtonAttribute as CFString, &closeButtonRef) == .success,
              let closeButtonRef,
              CFGetTypeID(closeButtonRef) == AXUIElementGetTypeID()
        else {
            return false
        }
        let closeButton = unsafeDowncast(closeButtonRef, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(closeButton, 0.10)
        return AXUIElementPerformAction(closeButton, kAXPressAction as CFString) == .success
    }
}
