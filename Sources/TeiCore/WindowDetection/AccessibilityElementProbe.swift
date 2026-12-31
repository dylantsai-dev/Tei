import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 后台非阻塞 UI 子元素探测器（基于 macOS Accessibility `AXUIElement`）：
/// - 仅在已授辅助功能权限时工作，绝不弹系统权限打断框、绝不阻塞主线程；
/// - 独立串行队列 + `40ms` 内核 IPC 超时硬帽 + 8pt 空间缓存 + 30ms 快速滑过防抖，杜绝 Electron/重型 App 卡顿；
/// - 命中深层控件后自动沿 `AXParent` 向上收集完整「按钮 → 卡片 → 面板 → 窗口」层级栈。
@MainActor
public final class AccessibilityElementProbe {
    private struct CacheKey: Equatable {
        let pid: pid_t
        let qx: Int
        let qy: Int
    }

    private static let workerQueue = DispatchQueue(label: "com.tei.ax-element-probe", qos: .userInteractive)
    private nonisolated static let maxParentDepth = 10
    private nonisolated static let axTimeoutSeconds: Float = 0.04
    private static let quantizeGrid: CGFloat = 8.0

    private let displayFrame: CGRect
    private let primaryDisplayHeight: CGFloat
    private var generation: UInt64 = 0
    private var debounceTask: Task<Void, Never>?
    private var lastCacheKey: CacheKey?
    private var lastCachedElements: [DetectedSnapRegion] = []

    public init(displayFrame: CGRect, primaryDisplayHeight: CGFloat? = nil) {
        self.displayFrame = displayFrame
        self.primaryDisplayHeight = primaryDisplayHeight
            ?? NSScreen.screens.first?.frame.height
            ?? displayFrame.height
    }

    public func probe(
        at viewPoint: CGPoint,
        topWindow: DetectedSnapRegion?,
        completion: @escaping @MainActor ([DetectedSnapRegion]) -> Void
    ) {
        guard AXIsProcessTrusted(), let topWindow, topWindow.ownerPID > 0 else {
            cancel()
            return
        }

        let key = CacheKey(
            pid: topWindow.ownerPID,
            qx: Int((viewPoint.x / Self.quantizeGrid).rounded()),
            qy: Int((viewPoint.y / Self.quantizeGrid).rounded())
        )
        if key == lastCacheKey {
            completion(lastCachedElements)
            return
        }

        generation &+= 1
        let capturedGen = generation
        debounceTask?.cancel()

        let frame = displayFrame
        let primaryH = primaryDisplayHeight
        let targetPID = topWindow.ownerPID
        let targetWindowNum = topWindow.windowNumber
        let windowRectInView = topWindow.rectInView

        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(28))
            guard !Task.isCancelled, let self, self.generation == capturedGen else { return }

            let elements: [DetectedSnapRegion] = await withCheckedContinuation { continuation in
                Self.workerQueue.async {
                    let probed = Self.queryHierarchy(
                        viewPoint: viewPoint,
                        ownerPID: targetPID,
                        windowNumber: targetWindowNum,
                        windowRectInView: windowRectInView,
                        displayFrame: frame,
                        primaryDisplayHeight: primaryH
                    )
                    continuation.resume(returning: probed)
                }
            }

            guard !Task.isCancelled, self.generation == capturedGen else { return }
            self.lastCacheKey = key
            self.lastCachedElements = elements
            completion(elements)
        }
    }

    public func cancel() {
        generation &+= 1
        debounceTask?.cancel()
        debounceTask = nil
    }

    public func resetCache() {
        lastCacheKey = nil
        lastCachedElements.removeAll()
    }

    // MARK: - 后台串行队列 AX 查询

    private nonisolated static func queryHierarchy(
        viewPoint: CGPoint,
        ownerPID: pid_t,
        windowNumber: Int,
        windowRectInView: CGRect,
        displayFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> [DetectedSnapRegion] {
        let appElement = AXUIElementCreateApplication(ownerPID)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)

        let globalAppKitX = displayFrame.origin.x + viewPoint.x
        let globalAppKitY = displayFrame.origin.y + viewPoint.y
        let quartzX = Float(globalAppKitX)
        let quartzY = Float(primaryDisplayHeight - globalAppKitY)

        var rawHit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(appElement, quartzX, quartzY, &rawHit)
        guard status == .success, var current = rawHit else {
            return []
        }

        var collected: [DetectedSnapRegion] = []
        collected.reserveCapacity(maxParentDepth)

        for _ in 0..<maxParentDepth {
            AXUIElementSetMessagingTimeout(current, axTimeoutSeconds)

            if let role = copyStringAttribute(kAXRoleAttribute, from: current), role == kAXApplicationRole as String {
                break
            }

            if let quartzRect = copyFrame(from: current),
               quartzRect.width >= 14,
               quartzRect.height >= 14 {
                let appKitGlobal = CoordinateConverter.quartzToAppKit(
                    rect: quartzRect,
                    primaryDisplayHeight: primaryDisplayHeight
                )
                let rectInView = CGRect(
                    x: appKitGlobal.origin.x - displayFrame.origin.x,
                    y: appKitGlobal.origin.y - displayFrame.origin.y,
                    width: appKitGlobal.width,
                    height: appKitGlobal.height
                )
                let clipped = rectInView.intersection(windowRectInView)
                if !clipped.isNull,
                   clipped.width >= 14,
                   clipped.height >= 14,
                   clipped.insetBy(dx: -2, dy: -2).contains(viewPoint) {
                    let roleTitle = copyStringAttribute(kAXRoleDescriptionAttribute, from: current)
                    collected.append(
                        DetectedSnapRegion(
                            rectInView: clipped,
                            kind: .element,
                            ownerPID: ownerPID,
                            windowNumber: windowNumber,
                            title: roleTitle
                        )
                    )
                }
            }

            guard let parent = copyElementAttribute(kAXParentAttribute, from: current) else {
                break
            }
            current = parent
        }

        return collected
    }

    private nonisolated static func copyFrame(from element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        let gotPos = AXValueGetValue(posVal as! AXValue, .cgPoint, &point)
        let gotSize = AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        guard gotPos, gotSize,
              point.x.isFinite, point.y.isFinite,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    private nonisolated static func copyElementAttribute(_ attribute: String, from element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return (ref as! AXUIElement)
    }

    private nonisolated static func copyStringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}
