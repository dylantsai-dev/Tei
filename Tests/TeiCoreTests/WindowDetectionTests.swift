import AppKit
import CoreGraphics
import Testing
@testable import TeiCore

@Suite("WindowDetection Tests")
struct WindowDetectionTests {
    private static func makeWindowDict(
        pid: Int32,
        windowNumber: Int,
        layer: Int = 0,
        alpha: Double = 1.0,
        isOnscreen: Bool = true,
        ownerName: String = "Safari",
        title: String = "Window",
        bounds: CGRect
    ) -> [String: Any] {
        [
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowNumber as String: NSNumber(value: windowNumber),
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowIsOnscreen as String: NSNumber(value: isOnscreen),
            kCGWindowOwnerName as String: ownerName,
            kCGWindowName as String: title,
            kCGWindowBounds as String: bounds.dictionaryRepresentation as NSDictionary,
        ]
    }

    @Test("WindowListProvider 按 Z 序解析多屏窗口，自动过滤自身进程、透明/离屏/背景层并精确裁边")
    func parsesAndFiltersMultiDisplayWindows() {
        let myPID: pid_t = 999
        // 主屏 1440x900 (0,0)，右侧副屏 1920x1080 位于 AppKit x = 1440, y = 0
        let secondaryDisplay = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let primaryHeight: CGFloat = 900

        // Quartz 坐标系：主屏顶 y = 0，底 y = 900；副屏 AppKit y ∈ [0, 1080] 对应 Quartz y ∈ [-180, 900]
        let rawList: [[String: Any]] = [
            // 自身进程应被过滤
            Self.makeWindowDict(pid: myPID, windowNumber: 1, ownerName: "Tei", bounds: CGRect(x: 1500, y: 0, width: 500, height: 400)),
            // 桌面层 (< 0) 与屏保层 (>= 25) 应被过滤
            Self.makeWindowDict(pid: 10, windowNumber: 2, layer: -1, bounds: CGRect(x: 1500, y: 0, width: 800, height: 600)),
            Self.makeWindowDict(pid: 10, windowNumber: 3, layer: 25, bounds: CGRect(x: 1500, y: 0, width: 800, height: 600)),
            // 透明与离屏窗口应被过滤
            Self.makeWindowDict(pid: 10, windowNumber: 4, alpha: 0.0, bounds: CGRect(x: 1500, y: 0, width: 800, height: 600)),
            Self.makeWindowDict(pid: 10, windowNumber: 5, isOnscreen: false, bounds: CGRect(x: 1500, y: 0, width: 800, height: 600)),
            // Window Server 背景应被过滤
            Self.makeWindowDict(pid: 10, windowNumber: 6, ownerName: "Window Server", bounds: CGRect(x: 1440, y: -180, width: 1920, height: 1080)),
            // 仅在主屏上的窗口与副屏不相交，应被过滤
            Self.makeWindowDict(pid: 20, windowNumber: 7, ownerName: "Finder", bounds: CGRect(x: 100, y: 100, width: 600, height: 400)),
            // 有效顶层窗口（位于副屏左上，Quartz x=1540, y=-80, w=800, h=500 -> AppKit y=900-420=480 -> view (100, 480, 800, 500)）
            Self.makeWindowDict(pid: 30, windowNumber: 101, ownerName: "Xcode", title: "Tei", bounds: CGRect(x: 1540, y: -80, width: 800, height: 500)),
            // 有效下层窗口（横跨副屏右边界被裁剪）
            Self.makeWindowDict(pid: 40, windowNumber: 102, ownerName: "Chrome", title: "Docs", bounds: CGRect(x: 3160, y: 100, width: 500, height: 400)),
        ]

        let parsed = WindowListProvider.parseWindowInfoList(
            rawList,
            excludingPID: myPID,
            displayFrame: secondaryDisplay,
            primaryDisplayHeight: primaryHeight
        )
        #expect(parsed.count == 2)
        #expect(parsed[0].windowNumber == 101)
        #expect(parsed[0].rectInView == CGRect(x: 100, y: 480, width: 800, height: 500))
        #expect(parsed[1].windowNumber == 102)
        // x = 3160 - 1440 = 1720，宽 500 超出 1920 被裁剪为 200
        #expect(parsed[1].rectInView == CGRect(x: 1720, y: 400, width: 200, height: 400))
    }

    @Test("SnapCandidateResolver 按子元素→父容器→顶层窗口→下层窗口→整屏排序、去重并支持整窗优先模式")
    func resolvesElementAndWindowHierarchyCleanly() {
        let displayBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let topWindow = DetectedSnapRegion(
            rectInView: CGRect(x: 100, y: 100, width: 800, height: 600),
            kind: .window,
            ownerPID: 100,
            windowNumber: 1
        )
        let backWindow = DetectedSnapRegion(
            rectInView: CGRect(x: 50, y: 50, width: 1000, height: 700),
            kind: .window,
            ownerPID: 200,
            windowNumber: 2
        )
        let elements: [DetectedSnapRegion] = [
            // 与顶层窗口几乎重合的 AX 元素（差 2px）应被去重并保留语义更清晰的 .window
            DetectedSnapRegion(rectInView: CGRect(x: 101, y: 101, width: 798, height: 598), kind: .element),
            // 侧边栏面板
            DetectedSnapRegion(rectInView: CGRect(x: 100, y: 100, width: 240, height: 600), kind: .element),
            // 按钮（最小命中子元素）
            DetectedSnapRegion(rectInView: CGRect(x: 120, y: 500, width: 90, height: 32), kind: .element),
            // 不包含当前指针的其他控件应被过滤
            DetectedSnapRegion(rectInView: CGRect(x: 600, y: 200, width: 100, height: 40), kind: .element),
            // 极小 6x6 噪声点应被过滤
            DetectedSnapRegion(rectInView: CGRect(x: 150, y: 510, width: 6, height: 6), kind: .element),
        ]

        let hoverPoint = CGPoint(x: 152, y: 514)
        let candidates = SnapCandidateResolver.resolveCandidates(
            at: hoverPoint,
            elements: elements,
            windows: [topWindow, backWindow],
            displayBounds: displayBounds
        )

        #expect(candidates.count == 5)
        #expect(candidates[0].kind == .element && candidates[0].rectInView == CGRect(x: 120, y: 500, width: 90, height: 32))
        #expect(candidates[1].kind == .element && candidates[1].rectInView == CGRect(x: 100, y: 100, width: 240, height: 600))
        #expect(candidates[2].kind == .window && candidates[2].windowNumber == 1)
        #expect(candidates[3].kind == .window && candidates[3].windowNumber == 2)
        #expect(candidates[4].kind == .display && candidates[4].rectInView == displayBounds)

        // 默认元素优先取索引 0（按钮）；整窗优先模式（Space / Option）直接跳至索引 2（顶层窗口）
        #expect(SnapCandidateResolver.defaultIndex(in: candidates, preferWindowOnly: false) == 0)
        #expect(SnapCandidateResolver.defaultIndex(in: candidates, preferWindowOnly: true) == 2)

        // 悬停在桌面空白处时兜底返回整屏
        let emptyCandidates = SnapCandidateResolver.resolveCandidates(
            at: CGPoint(x: 1300, y: 800),
            elements: [],
            windows: [topWindow, backWindow],
            displayBounds: displayBounds
        )
        #expect(emptyCandidates.count == 1)
        #expect(emptyCandidates[0].kind == .display)
    }

    @Test("SnapPreviewAnimator 首次直接贴合就位并支持后续平滑切换与停表清理")
    @MainActor
    func snapPreviewAnimatorLifecycle() {
        _ = NSApplication.shared
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        var emitted: [SnapPreviewAnimator.RenderFrame] = []
        let animator = SnapPreviewAnimator(hostView: host) { emitted.append($0) }

        let firstRect = CGRect(x: 50, y: 50, width: 200, height: 120)
        animator.transition(to: firstRect)
        #expect(emitted.last?.rect == firstRect)
        #expect(animator.currentRect == firstRect)

        animator.transition(to: CGRect(x: 100, y: 100, width: 400, height: 300))
        animator.stop()
        #expect(animator.currentRect == nil)
    }
}
