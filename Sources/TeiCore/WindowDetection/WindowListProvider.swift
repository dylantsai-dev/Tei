import AppKit
import CoreGraphics
import Foundation

/// 基于 `CGWindowListCopyWindowInfo` 的瞬时窗口边界快照采集器（无需辅助功能权限，耗时 < 2ms）。
public enum WindowListProvider {
    private static let minWindowSide: CGFloat = 20.0
    private static let ignoredOwnerNames: Set<String> = [
        "Window Server",
        "Wallpaper",
        "Desktop",
    ]

    /// 采集当前截屏所在显示器上的全部可见窗口（按从前到后真实 Z 序排列，坐标已转为视图本地坐标）。
    @MainActor
    public static func visibleWindows(
        on snapshot: CapturedDisplay,
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> [DetectedSnapRegion] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? snapshot.frame.height
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }
        return parseWindowInfoList(
            rawList,
            excludingPID: excludingPID,
            displayFrame: snapshot.frame,
            primaryDisplayHeight: primaryHeight
        )
    }

    /// 纯逻辑窗口列表解析器：过滤不可见/系统背景/自身进程窗口，并将 Quartz 全局坐标精准映射至指定显示器本地视图坐标。
    public static func parseWindowInfoList(
        _ infoList: [[String: Any]],
        excludingPID: pid_t,
        displayFrame: CGRect,
        primaryDisplayHeight: CGFloat
    ) -> [DetectedSnapRegion] {
        guard !displayFrame.isEmpty else { return [] }

        var results: [DetectedSnapRegion] = []
        results.reserveCapacity(min(infoList.count, 48))

        for dict in infoList {
            let ownerPID = pid_t((dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0)
            if ownerPID == excludingPID {
                continue
            }

            let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            // 排除桌面壁纸层 (< 0) 与系统屏保/状态栏遮罩层 (>= 25)，保留普通应用窗口 (0) 与浮动面板/弹出层 (1..24)
            guard layer >= 0, layer < 25 else { continue }

            let alpha = (dict[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0.01 else { continue }

            if let isOnscreen = (dict[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue, !isOnscreen {
                continue
            }

            let ownerName = (dict[kCGWindowOwnerName as String] as? String) ?? ""
            if ignoredOwnerNames.contains(ownerName) {
                continue
            }

            guard let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary,
                  let quartzRect = CGRect(dictionaryRepresentation: boundsDict),
                  quartzRect.width >= minWindowSide,
                  quartzRect.height >= minWindowSide else {
                continue
            }

            let appKitGlobal = CoordinateConverter.quartzToAppKit(
                rect: quartzRect,
                primaryDisplayHeight: primaryDisplayHeight
            )
            let clippedGlobal = appKitGlobal.intersection(displayFrame)
            guard !clippedGlobal.isNull,
                  clippedGlobal.width >= minWindowSide,
                  clippedGlobal.height >= minWindowSide else {
                continue
            }

            let rectInView = CGRect(
                x: clippedGlobal.origin.x - displayFrame.origin.x,
                y: clippedGlobal.origin.y - displayFrame.origin.y,
                width: clippedGlobal.width,
                height: clippedGlobal.height
            )

            // 忽略由系统透明覆盖层伪造的整屏空窗口（如无标题 Dock/ControlCenter 整屏层）
            let coversEntireDisplay = abs(rectInView.width - displayFrame.width) <= 2
                && abs(rectInView.height - displayFrame.height) <= 2
            let windowTitle = (dict[kCGWindowName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if coversEntireDisplay && layer > 0 && (windowTitle?.isEmpty ?? true) {
                continue
            }

            let windowNumber = (dict[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
            let label = (windowTitle?.isEmpty == false) ? windowTitle : (ownerName.isEmpty ? nil : ownerName)
            results.append(
                DetectedSnapRegion(
                    rectInView: rectInView,
                    kind: .window,
                    ownerPID: ownerPID,
                    windowNumber: windowNumber,
                    title: label
                )
            )
        }

        return results
    }
}
