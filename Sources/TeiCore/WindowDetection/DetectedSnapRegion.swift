import CoreGraphics
import Foundation

/// 自动吸附命中的区域层级类型。
public enum SnapRegionKind: String, Sendable, Equatable {
    case element
    case window
    case display
}

/// 单个可吸附的窗口或 UI 子元素候选区（坐标已归一化至当前屏幕的视图坐标系）。
public struct DetectedSnapRegion: Sendable, Equatable {
    public let rectInView: CGRect
    public let kind: SnapRegionKind
    public let ownerPID: pid_t
    public let windowNumber: Int
    public let title: String?

    public init(
        rectInView: CGRect,
        kind: SnapRegionKind,
        ownerPID: pid_t = 0,
        windowNumber: Int = 0,
        title: String? = nil
    ) {
        self.rectInView = rectInView.standardized
        self.kind = kind
        self.ownerPID = ownerPID
        self.windowNumber = windowNumber
        self.title = title
    }

    public var area: CGFloat {
        rectInView.width * rectInView.height
    }
}

/// 纯逻辑吸附候选排序、裁剪与去重解析器（零 AppKit 依赖，100% 可单测）。
public enum SnapCandidateResolver {
    private static let minElementSide: CGFloat = 14.0
    private static let dedupeTolerance: CGFloat = 4.0

    /// 按「当前指针下最小 UI 子元素 → 父容器 → 顶层窗口 → 被遮挡的下层窗口 → 整屏」顺序构建去重候选栈。
    public static func resolveCandidates(
        at point: CGPoint,
        elements: [DetectedSnapRegion],
        windows: [DetectedSnapRegion],
        displayBounds: CGRect
    ) -> [DetectedSnapRegion] {
        guard !displayBounds.isEmpty, displayBounds.contains(point) else { return [] }

        let hittingWindows = windows.filter { $0.rectInView.contains(point) }
        let topWindow = hittingWindows.first
        let clipBounds = topWindow?.rectInView ?? displayBounds

        // 1. 过滤并按面积从小到大排序顶层窗口内的 UI 子元素
        var filteredElements: [DetectedSnapRegion] = []
        filteredElements.reserveCapacity(elements.count)
        for element in elements {
            let clipped = element.rectInView.intersection(clipBounds).intersection(displayBounds)
            guard !clipped.isNull,
                  clipped.width >= minElementSide,
                  clipped.height >= minElementSide,
                  clipped.insetBy(dx: -1.5, dy: -1.5).contains(point) else {
                continue
            }
            filteredElements.append(
                DetectedSnapRegion(
                    rectInView: clipped,
                    kind: .element,
                    ownerPID: element.ownerPID,
                    windowNumber: element.windowNumber,
                    title: element.title
                )
            )
        }
        filteredElements.sort { lhs, rhs in
            if abs(lhs.area - rhs.area) > 1.0 {
                return lhs.area < rhs.area
            }
            return lhs.rectInView.width < rhs.rectInView.width
        }

        // 2. 依次拼装：子元素 -> 顶层/下层窗口 -> 整屏兜底
        var rawCandidates: [DetectedSnapRegion] = []
        rawCandidates.reserveCapacity(filteredElements.count + hittingWindows.count + 1)
        rawCandidates.append(contentsOf: filteredElements)
        rawCandidates.append(contentsOf: hittingWindows)
        rawCandidates.append(DetectedSnapRegion(rectInView: displayBounds, kind: .display))

        // 3. 去重近似重合的矩形（若某 AX 元素与所属窗口外框几乎重合，优先保留语义更清晰的 .window / .display）
        var result: [DetectedSnapRegion] = []
        result.reserveCapacity(rawCandidates.count)
        for candidate in rawCandidates {
            if let existingIdx = result.firstIndex(where: { isApproximatelySameRect($0.rectInView, candidate.rectInView) }) {
                if result[existingIdx].kind == .element && candidate.kind != .element {
                    result[existingIdx] = candidate
                }
                continue
            }
            result.append(candidate)
        }
        return result
    }

    /// 计算默认高亮索引：元素优先模式取最深子元素（索引 0）；窗口优先模式直接跳至顶层窗口。
    public static func defaultIndex(in candidates: [DetectedSnapRegion], preferWindowOnly: Bool) -> Int {
        guard !candidates.isEmpty else { return 0 }
        guard preferWindowOnly else { return 0 }
        return candidates.firstIndex(where: { $0.kind != .element }) ?? 0
    }

    public static func isApproximatelySameRect(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= dedupeTolerance
            && abs(lhs.minY - rhs.minY) <= dedupeTolerance
            && abs(lhs.width - rhs.width) <= dedupeTolerance
            && abs(lhs.height - rhs.height) <= dedupeTolerance
    }
}
