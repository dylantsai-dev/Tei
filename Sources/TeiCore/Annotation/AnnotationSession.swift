import CoreGraphics
import Foundation

/// 纯逻辑批注状态机（不依赖 AppKit 视图）：
/// - 管理当前工具/颜色/粗细、绘制中图元、Shift 约束；
/// - 支持已提交图元的二次选中、平移拖动、手柄缩放、方向键微调、实时改色/改粗细、文字原位二次编辑、删除与快照级撤销/重做。
public struct AnnotationSession: Sendable, Equatable {
    private static let minBrushSampleDistance: CGFloat = 1.2
    private static let minShapeDragDistance: CGFloat = 2.0
    private static let maxUndoSnapshots = 50

    private enum MagnifierDragTarget: Sendable, Equatable {
        case lens
        case source
        case both
    }

    private enum TransformSession: Sendable, Equatable {
        case moving(id: UUID, anchor: CGPoint, originalItem: AnnotationItem, snapshotBefore: [AnnotationItem], magnifierTarget: MagnifierDragTarget)
        case movingGroup(ids: Set<UUID>, anchor: CGPoint, originalItems: [UUID: AnnotationItem], groupBounds: CGRect, snapshotBefore: [AnnotationItem])
        case resizing(id: UUID, handle: AnnotationControlHandle, originalItem: AnnotationItem, snapshotBefore: [AnnotationItem])
        case rotating(id: UUID, pivot: CGPoint, startAngle: CGFloat, originalItem: AnnotationItem, snapshotBefore: [AnnotationItem])

        var snapshotBefore: [AnnotationItem] {
            switch self {
            case .moving(_, _, _, let snap, _),
                 .movingGroup(_, _, _, _, let snap),
                 .resizing(_, _, _, let snap),
                 .rotating(_, _, _, _, let snap):
                return snap
            }
        }
    }

    private enum CoalescedUndoAction: Sendable, Equatable {
        case recolor(Set<UUID>)
        case reoutline(Set<UUID>)
        case reoutlineWidth(Set<UUID>)
        case rewidth(Set<UUID>)
        case nudge(Set<UUID>)
        case rotateWheel(UUID)
        case renumber(UUID)
        case reopacity(Set<UUID>)
        case rezoom(UUID)
        case recorner(UUID)
    }

    public var isEnabled: Bool = false
    public var activeTool: AnnotationTool = .brush
    public var color: AnnotationColor = .red
    public var outlineColor: AnnotationColor? = nil
    public var outlineWidth: AnnotationOutlineWidth = .default
    public var highlighterOpacity: AnnotationHighlighterOpacity = .default
    public var magnifierZoom: CGFloat = AnnotationItem.defaultMagnifierZoom
    public var magnifierCornerRatio: CGFloat = AnnotationItem.defaultMagnifierCornerRatio
    public var strokeWidth: AnnotationStrokeWidth = .medium
    public var isColorPickerOpen: Bool = false
    public var isOutlinePopoverOpen: Bool = false
    public var isOpacityPopoverOpen: Bool = false

    public private(set) var items: [AnnotationItem] = []
    public private(set) var selectedIDs: Set<UUID> = []
    public private(set) var draftItem: AnnotationItem?
    public private(set) var marqueeRect: CGRect?

    /// 仅当精确选中单条图元时返回其 UUID（多选态返回 `nil`，确保单图元专属手柄/旋转/双击改字不误触）。
    public var selectedID: UUID? {
        selectedIDs.count == 1 ? selectedIDs.first : nil
    }

    public var hasSelection: Bool { !selectedIDs.isEmpty }
    public var isMultiSelected: Bool { selectedIDs.count > 1 }
    public var isMarqueeSelecting: Bool { marqueeAnchor != nil }

    private var undoHistory: [[AnnotationItem]] = []
    private var redoHistory: [[AnnotationItem]] = []
    private var transformSession: TransformSession?
    private var lastCoalescedAction: CoalescedUndoAction?
    private var strokeAnchor: CGPoint?
    private var marqueeAnchor: CGPoint?
    private var marqueeBaseSelectedIDs: Set<UUID> = []
    private var preciseWidthRemainder: CGFloat = 0
    private var preciseOpacityRemainder: CGFloat = 0
    private var preciseZoomRemainder: CGFloat = 0
    private var preciseCornerRemainder: CGFloat = 0
    private var preciseRotationRemainderDegrees: CGFloat = 0

    public var canUndo: Bool { !undoHistory.isEmpty }
    public var canRedo: Bool { !redoHistory.isEmpty }
    public var isDrawing: Bool { draftItem != nil }
    public var isTransformingSelection: Bool { transformSession != nil }

    public var isMovingSelection: Bool {
        switch transformSession {
        case .moving, .movingGroup: return true
        default: return false
        }
    }

    public var isRotatingSelection: Bool {
        if case .rotating = transformSession { return true }
        return false
    }

    /// 正在旋转选中图元时返回当前整数角度（°），供 HUD 实时提示。
    public var activeRotationDegrees: Int? {
        guard isRotatingSelection else { return nil }
        return selectedRotationDegrees
    }

    /// 当前选中图元的整数角度（°），`-180` 规范为 `180`，供拖拽与滚轮旋转实时提示。
    public var selectedRotationDegrees: Int? {
        guard let item = selectedItem else { return nil }
        let deg = Int((item.rotation * 180.0 / .pi).rounded())
        return deg == -180 ? 180 : deg
    }

    /// 正在缩放放大镜特写窗口时返回当前实时放大倍率，供 HUD 实时显示（如 `2.4×`）。
    public var activeMagnifierZoom: CGFloat? {
        guard case .resizing(_, let handle, let original, _) = transformSession,
              original.isMagnifier,
              handle == .topLeft || handle == .topRight || handle == .bottomRight || handle == .bottomLeft else {
            return nil
        }
        return selectedItem?.magnifierZoom
    }

    public var activeResizeHandle: AnnotationControlHandle? {
        if case .resizing(_, let handle, _, _) = transformSession { return handle }
        return nil
    }

    public var selectedItem: AnnotationItem? {
        guard let selectedID else { return nil }
        return items.first(where: { $0.id == selectedID })
    }

    public var selectedItems: [AnnotationItem] {
        guard !selectedIDs.isEmpty else { return [] }
        return items.filter { selectedIDs.contains($0.id) }
    }

    /// 下一枚待盖章的序号标号数字（自动取当前画布已有标号最大值 + 1，撤销末枚自动无缝续号，上限 99）。
    public var nextCounterNumber: Int {
        let maxNum = items.compactMap(\.counterNumber).max() ?? 0
        return min(99, maxNum + 1)
    }

    public var toolbarState: AnnotationToolbarState {
        let selectedList = selectedItems
        let hasAny = !selectedList.isEmpty
        let colorEnabled = hasAny ? selectedList.contains(where: { !$0.isMosaic }) : activeTool.usesColor
        let outlineEnabled = hasAny ? selectedList.contains(where: { !$0.isMosaic && !$0.isHighlighter }) : activeTool.usesOutline
        let opacityEnabled = hasAny ? selectedList.allSatisfy(\.isHighlighter) : (activeTool == .highlighter)
        let displayedColor = selectedList.first(where: { !$0.isMosaic })?.color ?? color
        let displayedOutline: AnnotationColor? = hasAny
            ? selectedList.first(where: { !$0.isMosaic && !$0.isHighlighter })?.outlineColor
            : outlineColor
        let displayedOutlineWidth = selectedList.first(where: { !$0.isMosaic && !$0.isHighlighter })?.outlineWidth ?? outlineWidth
        let displayedOpacity = selectedList.first(where: \.isHighlighter)?.highlighterOpacity ?? highlighterOpacity
        let displayedWidth = selectedList.first?.strokeWidth ?? strokeWidth
        return AnnotationToolbarState(
            isEnabled: isEnabled,
            activeTool: activeTool,
            color: displayedColor,
            outlineColor: displayedOutline,
            outlineWidth: displayedOutlineWidth,
            highlighterOpacity: displayedOpacity,
            strokeWidth: displayedWidth,
            canUndo: canUndo,
            canRedo: canRedo,
            isColorPickerOpen: isColorPickerOpen && colorEnabled,
            isOutlinePopoverOpen: isOutlinePopoverOpen && outlineEnabled,
            isOpacityPopoverOpen: isOpacityPopoverOpen && opacityEnabled,
            hasSelectedItem: hasAny,
            colorControlsEnabled: colorEnabled,
            outlineControlsEnabled: outlineEnabled,
            opacityControlsEnabled: opacityEnabled
        )
    }

    public var persistedSettings: AnnotationSettings {
        AnnotationSettings(
            activeTool: activeTool,
            color: color,
            strokeWidth: strokeWidth,
            outlineColor: outlineColor,
            outlineWidth: outlineWidth,
            highlighterOpacity: highlighterOpacity,
            magnifierCornerRatio: magnifierCornerRatio
        )
    }

    public init(settings: AnnotationSettings = .default) {
        self.activeTool = settings.activeTool
        self.color = settings.resolvedColor
        self.strokeWidth = settings.resolvedStrokeWidth
        self.outlineColor = settings.resolvedOutlineColor
        self.outlineWidth = settings.resolvedOutlineWidth
        self.highlighterOpacity = settings.resolvedHighlighterOpacity
        self.magnifierCornerRatio = CGFloat(settings.magnifierCornerRatio)
    }

    public mutating func toggleEnabled() {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        preciseOpacityRemainder = 0
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        isEnabled.toggle()
        if !isEnabled {
            selectedIDs.removeAll()
            isColorPickerOpen = false
            isOutlinePopoverOpen = false
            isOpacityPopoverOpen = false
        }
    }

    public mutating func selectTool(_ tool: AnnotationTool) {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        preciseOpacityRemainder = 0
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        activeTool = tool
        isEnabled = true
        if tool != .select {
            selectedIDs.removeAll()
        }
        syncPopoversWithSelection()
    }

    public mutating func selectItem(id: UUID?) {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        preciseOpacityRemainder = 0
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        if let id, items.contains(where: { $0.id == id }) {
            selectedIDs = [id]
        } else {
            selectedIDs.removeAll()
        }
        syncPopoversWithSelection()
    }

    public mutating func selectItems(ids: Set<UUID>) {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        preciseOpacityRemainder = 0
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        let validIDs = Set(items.map(\.id))
        selectedIDs = ids.intersection(validIDs)
        syncPopoversWithSelection()
    }

    /// `Shift + 单击` 加选或取消选中单个图元。
    public mutating func toggleSelectItem(id: UUID) {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        guard items.contains(where: { $0.id == id }) else { return }
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
        syncPopoversWithSelection()
    }

    /// `⌘A` 一键全选当前画布上的所有批注。
    @discardableResult
    public mutating func selectAll() -> Bool {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        let allIDs = Set(items.map(\.id))
        guard selectedIDs != allIDs else { return false }
        selectedIDs = allIDs
        syncPopoversWithSelection()
        return !selectedIDs.isEmpty
    }

    // MARK: - 选中模式拉框框选（Marquee Selection）

    public mutating func beginMarqueeSelection(at point: CGPoint, additive: Bool = false) {
        cancelDraft()
        cancelTransformSelected()
        lastCoalescedAction = nil
        preciseOpacityRemainder = 0
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        marqueeAnchor = point
        marqueeRect = CGRect(origin: point, size: .zero)
        marqueeBaseSelectedIDs = additive ? selectedIDs : []
        if !additive {
            selectedIDs.removeAll()
        }
    }

    public mutating func updateMarqueeSelection(to point: CGPoint) {
        guard let anchor = marqueeAnchor else { return }
        let rect = CGRect(
            x: min(anchor.x, point.x),
            y: min(anchor.y, point.y),
            width: abs(point.x - anchor.x),
            height: abs(point.y - anchor.y)
        )
        marqueeRect = rect
        if rect.width >= 2.0 || rect.height >= 2.0 {
            let hits = Set(items.filter { AnnotationHitTester.intersectsMarquee(rect, item: $0) }.map(\.id))
            selectedIDs = marqueeBaseSelectedIDs.union(hits)
        } else {
            selectedIDs = marqueeBaseSelectedIDs
        }
    }

    public mutating func endMarqueeSelection() {
        guard marqueeAnchor != nil else { return }
        marqueeAnchor = nil
        marqueeRect = nil
        marqueeBaseSelectedIDs.removeAll()
        syncPopoversWithSelection()
    }

    public mutating func cancelMarqueeSelection() {
        guard marqueeAnchor != nil else { return }
        selectedIDs = marqueeBaseSelectedIDs.intersection(Set(items.map(\.id)))
        marqueeAnchor = nil
        marqueeRect = nil
        marqueeBaseSelectedIDs.removeAll()
        syncPopoversWithSelection()
    }

    private mutating func syncPopoversWithSelection() {
        if !toolbarState.colorControlsEnabled {
            isColorPickerOpen = false
        }
        if !toolbarState.outlineControlsEnabled {
            isOutlinePopoverOpen = false
        }
        if !toolbarState.opacityControlsEnabled {
            isOpacityPopoverOpen = false
        }
    }

    /// 切换当前颜色；若已有选中图元（支持单选与多选，跳过马赛克），同步原地批量更新并记入单步撤销栈。
    /// 返回值表示是否修改了已提交图元列表。
    @discardableResult
    public mutating func applyColor(_ newColor: AnnotationColor, coalesceUndo: Bool = false) -> Bool {
        color = newColor
        guard !selectedIDs.isEmpty else { return false }
        var nextItems = items
        var changed = false
        for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
            if let updated = nextItems[idx].withColor(newColor), updated != nextItems[idx] {
                nextItems[idx] = updated
                changed = true
            }
        }
        guard changed else { return false }
        if !coalesceUndo || lastCoalescedAction != .recolor(selectedIDs) {
            recordUndoSnapshot()
        }
        lastCoalescedAction = coalesceUndo ? .recolor(selectedIDs) : nil
        items = nextItems
        return true
    }

    /// 切换外描边（外边框）颜色（`nil` 表示关闭描边）；若已有选中图元（支持单选与多选），同步批量更新并记入单步撤销栈。
    @discardableResult
    public mutating func applyOutlineColor(_ newOutline: AnnotationColor?, coalesceUndo: Bool = false) -> Bool {
        outlineColor = newOutline
        guard !selectedIDs.isEmpty else { return false }
        var nextItems = items
        var changed = false
        for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
            if let updated = nextItems[idx].withOutlineColor(newOutline), updated != nextItems[idx] {
                nextItems[idx] = updated
                changed = true
            }
        }
        guard changed else { return false }
        if !coalesceUndo || lastCoalescedAction != .reoutline(selectedIDs) {
            recordUndoSnapshot()
        }
        lastCoalescedAction = coalesceUndo ? .reoutline(selectedIDs) : nil
        items = nextItems
        return true
    }

    /// 调节外描边单侧粗细（0.5–10 pt）；若已有选中图元（支持单选与多选），同步批量更新并支持合并撤销。
    @discardableResult
    public mutating func applyOutlineWidth(_ newOutlineWidth: AnnotationOutlineWidth, coalesceUndo: Bool = false) -> Bool {
        outlineWidth = newOutlineWidth
        guard !selectedIDs.isEmpty else { return false }
        var nextItems = items
        var changed = false
        for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
            if let updated = nextItems[idx].withOutlineWidth(newOutlineWidth), updated != nextItems[idx] {
                nextItems[idx] = updated
                changed = true
            }
        }
        guard changed else { return false }
        if !coalesceUndo || lastCoalescedAction != .reoutlineWidth(selectedIDs) {
            recordUndoSnapshot()
        }
        lastCoalescedAction = coalesceUndo ? .reoutlineWidth(selectedIDs) : nil
        items = nextItems
        return true
    }

    /// 悬停在放大镜「取景框」上滚轮无级调节圆角率（0.0 直角矩形 ↔ 0.28 圆角卡片 ↔ 1.0 全圆/圆形），连续滚动合并为单步 `⌘Z` 撤销。
    @discardableResult
    public mutating func adjustSelectedMagnifierCornerRatio(delta: CGFloat, isPrecise: Bool) -> Bool {
        guard delta != 0,
              let id = selectedID,
              let idx = items.firstIndex(where: { $0.id == id }),
              let currentRatio = items[idx].magnifierCornerRatio else {
            return false
        }
        let nextRatio: CGFloat
        if isPrecise {
            preciseCornerRemainder += delta * 0.008
            let steps = (preciseCornerRemainder * 50.0).rounded(.towardZero)
            guard steps != 0 else { return false }
            let deltaRatio = steps / 50.0
            preciseCornerRemainder -= deltaRatio
            nextRatio = currentRatio + deltaRatio
        } else {
            preciseCornerRemainder = 0
            let step: CGFloat = delta > 0 ? 0.10 : -0.10
            let snapped = (currentRatio / 0.10).rounded() * 0.10 + step
            nextRatio = snapped
        }
        guard let updated = items[idx].withMagnifierCornerRatio(nextRatio), updated != items[idx] else {
            return false
        }
        if lastCoalescedAction != .recorner(id) {
            recordUndoSnapshot()
            lastCoalescedAction = .recorner(id)
        }
        items[idx] = updated
        if let resolved = updated.magnifierCornerRatio {
            magnifierCornerRatio = resolved
        }
        return true
    }

    /// 双击矩形/椭圆一键切换「空心框 ↔ 同色实心填充」（支持多选与单步 ⌘Z 撤销）。
    @discardableResult
    public mutating func toggleFillSelected() -> Bool {
        guard !selectedIDs.isEmpty else { return false }
        let targets = items.filter { selectedIDs.contains($0.id) && $0.supportsFillToggle }
        guard !targets.isEmpty else { return false }

        // 若单选或选中集合中任意一个为空心则统一实心填充，全部已填充则统一取消填充
        let targetFilled = !targets.allSatisfy(\.isFilledShape)
        var nextItems = items
        var changed = false
        for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
            if let updated = nextItems[idx].withFilled(targetFilled), updated != nextItems[idx] {
                nextItems[idx] = updated
                changed = true
            }
        }
        guard changed else { return false }
        recordUndoSnapshot()
        lastCoalescedAction = nil
        items = nextItems
        return true
    }

    /// 快捷切换放大镜「圆角矩形 (0.28) ↔ 满圆 (1.0)」（供双击放大镜或按 Tab 使用，无需额外按钮）。
    @discardableResult
    public mutating func toggleMagnifierRoundness() -> Bool {
        let current = selectedItem?.magnifierCornerRatio ?? magnifierCornerRatio
        let target: CGFloat = current >= 0.90 ? AnnotationItem.defaultMagnifierCornerRatio : 1.0
        magnifierCornerRatio = target
        guard let id = selectedID,
              let idx = items.firstIndex(where: { $0.id == id }),
              let updated = items[idx].withMagnifierCornerRatio(target),
              updated != items[idx] else {
            return false
        }
        recordUndoSnapshot()
        lastCoalescedAction = nil
        items[idx] = updated
        return true
    }

    /// 调节荧光笔不透明度（10%–90%）；若当前选中一条或多条荧光笔，同步实时更新并支持连续拖拽/滚轮合并单步撤销。
    @discardableResult
    public mutating func applyHighlighterOpacity(
        _ newOpacity: AnnotationHighlighterOpacity,
        coalesceUndo: Bool = false
    ) -> Bool {
        highlighterOpacity = newOpacity
        guard !selectedIDs.isEmpty else { return false }
        var nextItems = items
        var changed = false
        for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
            if let updated = nextItems[idx].withHighlighterOpacity(newOpacity), updated != nextItems[idx] {
                nextItems[idx] = updated
                changed = true
            }
        }
        guard changed else { return false }
        if !coalesceUndo || lastCoalescedAction != .reopacity(selectedIDs) {
            recordUndoSnapshot()
        }
        lastCoalescedAction = coalesceUndo ? .reopacity(selectedIDs) : nil
        items = nextItems
        return true
    }

    /// 滚轮平滑调节荧光笔不透明度（鼠标逐格 ±5%，触控板丝滑累加 1% 精度），选中荧光笔时实时联动。
    @discardableResult
    public mutating func adjustHighlighterOpacity(delta: CGFloat, isPrecise: Bool) -> Bool {
        guard delta != 0 else { return false }
        let base = selectedItems.first(where: \.isHighlighter)?.highlighterOpacity ?? highlighterOpacity
        let next: AnnotationHighlighterOpacity
        if isPrecise {
            preciseOpacityRemainder += delta * 0.004
            let steps = (preciseOpacityRemainder * 100.0).rounded(.towardZero)
            guard steps != 0 else { return false }
            let deltaAlpha = steps / 100.0
            preciseOpacityRemainder -= deltaAlpha
            next = AnnotationHighlighterOpacity(alpha: base.alpha + deltaAlpha)
        } else {
            preciseOpacityRemainder = 0
            let step: CGFloat = delta > 0 ? 0.05 : -0.05
            let snapped = ((base.alpha / 0.05).rounded() * 0.05) + step
            next = AnnotationHighlighterOpacity(alpha: snapped)
        }
        guard next != base else { return false }
        _ = applyHighlighterOpacity(next, coalesceUndo: true)
        return true
    }

    /// 滚轮平滑调节自定义画笔粗细（触控板高精度滚动以 0.5pt 步进丝滑累加，鼠标滚轮逐格 1pt / 按住 Option 为 0.5pt 微调）；
    /// 若当前有选中图元（支持单选与多选），同步更新其粗细/字号并合并连续滚轮为单条撤销记录。
    @discardableResult
    public mutating func adjustStrokeWidth(delta: CGFloat, isPrecise: Bool, fine: Bool = false) -> Bool {
        guard delta != 0 else { return false }
        let baseWidth = selectedItems.first?.strokeWidth ?? strokeWidth
        let nextWidth: AnnotationStrokeWidth
        if isPrecise {
            let scaled = delta * (fine ? 0.045 : 0.085)
            preciseWidthRemainder += scaled
            let halfSteps = (preciseWidthRemainder * 2.0).rounded(.towardZero)
            guard halfSteps != 0 else { return false }
            let stepDelta = halfSteps * 0.5
            preciseWidthRemainder -= stepDelta
            nextWidth = AnnotationStrokeWidth(points: baseWidth.strokePoints + stepDelta)
        } else {
            preciseWidthRemainder = 0
            let step: CGFloat = (delta > 0 ? 1.0 : -1.0) * (fine ? 0.5 : 1.0)
            nextWidth = AnnotationStrokeWidth(points: baseWidth.strokePoints + step)
        }
        guard nextWidth != baseWidth else { return false }
        strokeWidth = nextWidth

        if !selectedIDs.isEmpty {
            var nextItems = items
            var changed = false
            var syncedOutlineWidth: AnnotationOutlineWidth?
            for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
                let updated = nextItems[idx].withStrokeWidth(nextWidth)
                if updated != nextItems[idx] {
                    nextItems[idx] = updated
                    changed = true
                    if syncedOutlineWidth == nil, updated.outlineColor != nil {
                        syncedOutlineWidth = updated.outlineWidth
                    }
                }
            }
            if changed {
                if lastCoalescedAction != .rewidth(selectedIDs) {
                    recordUndoSnapshot()
                    lastCoalescedAction = .rewidth(selectedIDs)
                }
                items = nextItems
                if let syncedOutlineWidth {
                    outlineWidth = syncedOutlineWidth
                }
            }
        } else if activeTool == .text, outlineColor != nil {
            let ratio = nextWidth.fontSizePoints / max(baseWidth.fontSizePoints, 1.0)
            outlineWidth = outlineWidth.scaled(by: ratio)
        }
        return true
    }

    public mutating func cycleStrokeWidthPreset() {
        preciseWidthRemainder = 0
        let baseWidth = selectedItems.first?.strokeWidth ?? strokeWidth
        let nextWidth = baseWidth.nextPreset()
        strokeWidth = nextWidth

        if !selectedIDs.isEmpty {
            var nextItems = items
            var changed = false
            var syncedOutlineWidth: AnnotationOutlineWidth?
            for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
                let updated = nextItems[idx].withStrokeWidth(nextWidth)
                if updated != nextItems[idx] {
                    nextItems[idx] = updated
                    changed = true
                    if syncedOutlineWidth == nil, updated.outlineColor != nil {
                        syncedOutlineWidth = updated.outlineWidth
                    }
                }
            }
            if changed {
                recordUndoSnapshot()
                lastCoalescedAction = nil
                items = nextItems
                if let syncedOutlineWidth {
                    outlineWidth = syncedOutlineWidth
                }
            }
        } else if activeTool == .text, outlineColor != nil {
            let ratio = nextWidth.fontSizePoints / max(baseWidth.fontSizePoints, 1.0)
            outlineWidth = outlineWidth.scaled(by: ratio)
        }
    }

    public mutating func beginStroke(
        at point: CGPoint,
        within bounds: CGRect = .zero,
        preferredBounds: CGRect = .zero,
        timestamp: TimeInterval = 0
    ) {
        guard isEnabled, activeTool != .text, activeTool != .select else { return }
        cancelTransformSelected()
        cancelMarqueeSelection()
        selectedIDs.removeAll()
        lastCoalescedAction = nil
        strokeAnchor = point
        switch activeTool {
        case .brush:
            draftItem = .brush(
                samples: [AnnotationBrushSample(point: point, timestamp: timestamp)],
                color: color,
                width: strokeWidth,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
        case .highlighter:
            draftItem = .highlighter(
                points: [point],
                color: color,
                width: strokeWidth,
                opacity: highlighterOpacity
            )
        case .mosaic:
            draftItem = .mosaic(points: [point], width: strokeWidth)
        case .arrow:
            draftItem = .arrow(
                start: point,
                end: point,
                color: color,
                width: strokeWidth,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
        case .rectangle:
            draftItem = .rectangle(
                rect: CGRect(origin: point, size: .zero),
                color: color,
                width: strokeWidth,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
        case .ellipse:
            draftItem = .ellipse(
                rect: CGRect(origin: point, size: .zero),
                color: color,
                width: strokeWidth,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
        case .counter:
            draftItem = .counter(
                center: point,
                number: nextCounterNumber,
                tailPoint: nil,
                color: color,
                width: strokeWidth,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
        case .magnifier:
            let seedSide = AnnotationItem.minMagnifierSourceSide
            let seedRect = CGRect(
                x: point.x - seedSide * 0.5,
                y: point.y - seedSide * 0.5,
                width: seedSide,
                height: seedSide
            )
            let fitZoom = Self.initialMagnifierZoom(for: seedRect.size, preferredZoom: magnifierZoom, within: bounds)
            let lensCenter = Self.preferredMagnifierLensCenter(
                for: seedRect,
                zoom: fitZoom,
                within: bounds,
                preferredBounds: preferredBounds
            )
            draftItem = .magnifier(
                sourceRect: seedRect,
                lensCenter: lensCenter,
                zoom: fitZoom,
                cornerRatio: magnifierCornerRatio,
                color: color,
                width: strokeWidth,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            )
        case .text, .select:
            break
        }
    }

    public mutating func updateStroke(
        to point: CGPoint,
        constrain: Bool = false,
        within bounds: CGRect = .zero,
        preferredBounds: CGRect = .zero,
        timestamp: TimeInterval = 0
    ) {
        guard let anchor = strokeAnchor, let current = draftItem else { return }

        switch current.kind {
        case .brush(var samples, let c, let w, let o, let ow):
            if let last = samples.last, hypot(point.x - last.point.x, point.y - last.point.y) < Self.minBrushSampleDistance {
                return
            }
            samples.append(AnnotationBrushSample(point: point, timestamp: timestamp))
            draftItem = .brush(id: current.id, samples: samples, color: c, width: w, outlineColor: o, outlineWidth: ow)

        case .highlighter(var points, let c, let w, let opacity):
            if constrain {
                // 按住 Shift 任意 360° 角度画笔直直线，同时在接近水平/竖直（±4° 内）轻度磁吸摆平，既自由又好对齐正文行
                let resolvedEnd = Self.straightLineWithAxisMagnet(from: anchor, to: point)
                draftItem = .highlighter(id: current.id, points: [anchor, resolvedEnd], color: c, width: w, opacity: opacity)
            } else {
                if let last = points.last, hypot(point.x - last.x, point.y - last.y) < Self.minBrushSampleDistance {
                    return
                }
                points.append(point)
                draftItem = .highlighter(id: current.id, points: points, color: c, width: w, opacity: opacity)
            }

        case .mosaic(var points, let w):
            if let last = points.last, hypot(point.x - last.x, point.y - last.y) < Self.minBrushSampleDistance {
                return
            }
            points.append(point)
            draftItem = .mosaic(id: current.id, points: points, width: w)

        case .arrow(let start, _, let c, let w, let o, let ow):
            let resolvedEnd = constrain ? Self.snapTo45Degrees(from: start, to: point) : point
            draftItem = .arrow(id: current.id, start: start, end: resolvedEnd, color: c, width: w, outlineColor: o, outlineWidth: ow)

        case .rectangle(_, let c, let w, let o, let ow, let filled):
            let rect = Self.shapeRect(from: anchor, to: point, constrainSquare: constrain)
            draftItem = .rectangle(id: current.id, rect: rect, color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)

        case .ellipse(_, let c, let w, let o, let ow, let filled):
            let rect = Self.shapeRect(from: anchor, to: point, constrainSquare: constrain)
            draftItem = .ellipse(id: current.id, rect: rect, color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)

        case .counter(let center, let num, _, let c, let w, let o, let ow):
            let resolved = constrain ? Self.snapTo45Degrees(from: center, to: point) : point
            let threshold = max(16.0, w.counterDiameterPoints * 0.5 * 1.25)
            let tail: CGPoint? = hypot(resolved.x - center.x, resolved.y - center.y) >= threshold ? resolved : nil
            draftItem = .counter(
                id: current.id,
                center: center,
                number: num,
                tailPoint: tail,
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow
            )

        case .magnifier(_, _, _, let ratio, let c, let w, let o, let ow):
            let rawRect = Self.shapeRect(from: anchor, to: point, constrainSquare: constrain, bounds: bounds)
            let minSide = AnnotationItem.minMagnifierSourceSide
            let srcRect = CGRect(
                x: rawRect.minX,
                y: rawRect.minY,
                width: max(rawRect.width, minSide),
                height: max(rawRect.height, minSide)
            )
            let fitZoom = Self.initialMagnifierZoom(for: srcRect.size, preferredZoom: magnifierZoom, within: bounds)
            let lensCenter = Self.preferredMagnifierLensCenter(
                for: srcRect,
                zoom: fitZoom,
                within: bounds,
                preferredBounds: preferredBounds
            )
            draftItem = .magnifier(
                id: current.id,
                sourceRect: srcRect,
                lensCenter: lensCenter,
                zoom: fitZoom,
                cornerRatio: ratio,
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow
            )

        case .text:
            break
        }
    }

    @discardableResult
    public mutating func endStroke(
        at point: CGPoint? = nil,
        within bounds: CGRect = .zero,
        preferredBounds: CGRect = .zero,
        timestamp: TimeInterval = 0
    ) -> Bool {
        let savedAnchor = strokeAnchor
        defer {
            draftItem = nil
            strokeAnchor = nil
        }
        guard var finished = draftItem else { return false }

        // 放大镜原地轻点未拉框时：自动以落点为中心生成一枚 64×64 取景框并智能弹出特写窗
        if case .magnifier(let src, _, _, let ratio, let c, let w, let o, let ow) = finished.kind,
           let anchor = savedAnchor,
           src.width <= AnnotationItem.minMagnifierSourceSide + 0.5,
           src.height <= AnnotationItem.minMagnifierSourceSide + 0.5 {
            let dragDist = point.map { hypot($0.x - anchor.x, $0.y - anchor.y) } ?? 0
            if dragDist < 8.0 {
                let side = AnnotationItem.defaultMagnifierSourceSize
                var defaultSrc = CGRect(x: anchor.x - side * 0.5, y: anchor.y - side * 0.5, width: side, height: side)
                if !bounds.isEmpty {
                    let clampedW = min(defaultSrc.width, max(AnnotationItem.minMagnifierSourceSide, bounds.width - 8))
                    let clampedH = min(defaultSrc.height, max(AnnotationItem.minMagnifierSourceSide, bounds.height - 8))
                    let cx = min(max(anchor.x, bounds.minX + clampedW * 0.5), bounds.maxX - clampedW * 0.5)
                    let cy = min(max(anchor.y, bounds.minY + clampedH * 0.5), bounds.maxY - clampedH * 0.5)
                    defaultSrc = CGRect(x: cx - clampedW * 0.5, y: cy - clampedH * 0.5, width: clampedW, height: clampedH)
                }
                let fitZoom = Self.initialMagnifierZoom(for: defaultSrc.size, preferredZoom: magnifierZoom, within: bounds)
                let lensCenter = Self.preferredMagnifierLensCenter(
                    for: defaultSrc,
                    zoom: fitZoom,
                    within: bounds,
                    preferredBounds: preferredBounds
                )
                finished = .magnifier(
                    id: finished.id,
                    sourceRect: defaultSrc,
                    lensCenter: lensCenter,
                    zoom: fitZoom,
                    cornerRatio: ratio,
                    color: c,
                    width: w,
                    outlineColor: o,
                    outlineWidth: ow
                )
            }
        }

        // 记录抬笔瞬间的停顿/终点时间戳，让钢笔算法区分「停顿圆润收笔」与「快扫甩出笔锋」
        if case .brush(var samples, let c, let w, let o, let ow) = finished.kind,
           let last = samples.last,
           timestamp > last.timestamp + 0.012 {
            let releasePoint = point ?? last.point
            samples.append(AnnotationBrushSample(point: releasePoint, timestamp: timestamp))
            finished = .brush(id: finished.id, samples: samples, color: c, width: w, outlineColor: o, outlineWidth: ow)
        }

        switch finished.kind {
        case .brush(let samples, _, _, _, _):
            guard !samples.isEmpty else { return false }
            appendCommitted(finished, autoSelect: false)
            return true

        case .highlighter(let points, _, _, _):
            guard !points.isEmpty else { return false }
            appendCommitted(finished, autoSelect: false)
            return true

        case .mosaic(let points, _):
            guard !points.isEmpty else { return false }
            appendCommitted(finished, autoSelect: false)
            return true

        case .arrow(let start, let end, _, _, _, _):
            guard hypot(end.x - start.x, end.y - start.y) >= Self.minShapeDragDistance else { return false }
            appendCommitted(finished, autoSelect: true)
            return true

        case .rectangle(let rect, _, _, _, _, _), .ellipse(let rect, _, _, _, _, _):
            guard rect.width >= Self.minShapeDragDistance || rect.height >= Self.minShapeDragDistance else {
                return false
            }
            appendCommitted(finished, autoSelect: true)
            return true

        case .counter, .magnifier:
            appendCommitted(finished, autoSelect: true)
            return true

        case .text:
            return false
        }
    }

    public mutating func cancelDraft() {
        draftItem = nil
        strokeAnchor = nil
    }

    @discardableResult
    public mutating func commitText(_ rawText: String, at origin: CGPoint) -> Bool {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let item = AnnotationItem.text(
            origin: origin,
            content: rawText,
            color: color,
            width: strokeWidth,
            outlineColor: outlineColor,
            outlineWidth: outlineWidth
        )
        appendCommitted(item, autoSelect: true)
        return true
    }

    /// 原位更新已有文字批注；若内容被清空则自动删除该条文字批注，均支持单步撤销。
    @discardableResult
    public mutating func commitEditedText(
        id: UUID,
        rawText: String,
        origin: CGPoint,
        color: AnnotationColor? = nil,
        strokeWidth: AnnotationStrokeWidth? = nil,
        outlineColor: AnnotationColor?? = nil,
        outlineWidth: AnnotationOutlineWidth? = nil
    ) -> Bool {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              case .text(_, _, let oldColor, let oldWidth, let oldOutline, let oldOutlineWidth) = items[idx].kind else {
            return false
        }
        lastCoalescedAction = nil
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            recordUndoSnapshot()
            items.remove(at: idx)
            selectedIDs.remove(id)
            return true
        }
        let resolvedOutline: AnnotationColor? = outlineColor ?? oldOutline
        let updated = AnnotationItem.text(
            id: id,
            origin: origin,
            content: rawText,
            color: color ?? oldColor,
            width: strokeWidth ?? oldWidth,
            outlineColor: resolvedOutline,
            outlineWidth: outlineWidth ?? oldOutlineWidth,
            rotation: items[idx].rotation
        )
        selectedIDs = [id]
        guard updated != items[idx] else { return false }
        recordUndoSnapshot()
        items[idx] = updated
        return true
    }

    // MARK: - 选中图元的平移、缩放、微调与删除

    @discardableResult
    public mutating func beginMoveSelected(at point: CGPoint) -> Bool {
        cancelDraft()
        cancelMarqueeSelection()
        let selectedList = selectedItems
        guard !selectedList.isEmpty else { return false }
        lastCoalescedAction = nil

        if selectedList.count > 1 {
            let originalMap = Dictionary(uniqueKeysWithValues: selectedList.map { ($0.id, $0) })
            let groupBox = AnnotationHitTester.groupBoundingBox(of: selectedList)
            transformSession = .movingGroup(
                ids: selectedIDs,
                anchor: point,
                originalItems: originalMap,
                groupBounds: groupBox,
                snapshotBefore: items
            )
            return true
        }

        let item = selectedList[0]
        let target: MagnifierDragTarget
        if case .magnifier(let src, let lensCenter, let zoom, let ratio, _, _, _, _) = item.kind {
            let layout = AnnotationPathBuilder.magnifierLayout(sourceRect: src, lensCenter: lensCenter, zoom: zoom, cornerRatio: ratio)
            if layout.lensRect.insetBy(dx: -4, dy: -4).contains(point) {
                target = .lens
            } else if layout.sourceRect.insetBy(dx: -6, dy: -6).contains(point) {
                target = .source
            } else {
                target = .both
            }
        } else {
            target = .both
        }
        transformSession = .moving(
            id: item.id,
            anchor: point,
            originalItem: item,
            snapshotBefore: items,
            magnifierTarget: target
        )
        return true
    }

    @discardableResult
    public mutating func updateMoveSelected(
        to point: CGPoint,
        within bounds: CGRect,
        moveWholeMagnifier: Bool = false
    ) -> Bool {
        if case .movingGroup(let ids, let anchor, let originalItems, let groupBox, _) = transformSession {
            let rawDX = point.x - anchor.x
            let rawDY = point.y - anchor.y
            let clamped = Self.clampedTranslation(dx: rawDX, dy: rawDY, forBox: groupBox, within: bounds)
            var nextItems = items
            var changed = false
            for idx in nextItems.indices where ids.contains(nextItems[idx].id) {
                guard let original = originalItems[nextItems[idx].id] else { continue }
                let moved = original.translated(dx: clamped.dx, dy: clamped.dy)
                if moved != nextItems[idx] {
                    nextItems[idx] = moved
                    changed = true
                }
            }
            guard changed else { return false }
            items = nextItems
            return true
        }

        guard case .moving(let id, let anchor, let originalItem, _, let magTarget) = transformSession,
              let idx = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let rawDX = point.x - anchor.x
        let rawDY = point.y - anchor.y
        let moved: AnnotationItem
        if case .magnifier(let src, let lens, let zoom, let ratio, _, _, _, _) = originalItem.kind,
           !moveWholeMagnifier,
           magTarget != .both {
            switch magTarget {
            case .lens:
                let lensRect = AnnotationPathBuilder.magnifierLayout(sourceRect: src, lensCenter: lens, zoom: zoom, cornerRatio: ratio).lensRect
                let clampedDX: CGFloat
                let clampedDY: CGFloat
                if bounds.isEmpty {
                    clampedDX = rawDX
                    clampedDY = rawDY
                } else {
                    let halfW = min(lensRect.width * 0.5, bounds.width * 0.5)
                    let halfH = min(lensRect.height * 0.5, bounds.height * 0.5)
                    let targetX = min(max(lens.x + rawDX, bounds.minX + halfW), bounds.maxX - halfW)
                    let targetY = min(max(lens.y + rawDY, bounds.minY + halfH), bounds.maxY - halfH)
                    clampedDX = targetX - lens.x
                    clampedDY = targetY - lens.y
                }
                moved = originalItem.translatedMagnifierLensOnly(dx: clampedDX, dy: clampedDY)
            case .source:
                let clampedDX: CGFloat
                let clampedDY: CGFloat
                if bounds.isEmpty {
                    clampedDX = rawDX
                    clampedDY = rawDY
                } else {
                    clampedDX = min(max(rawDX, bounds.minX - src.minX), bounds.maxX - src.maxX)
                    clampedDY = min(max(rawDY, bounds.minY - src.minY), bounds.maxY - src.maxY)
                }
                moved = originalItem.translatedMagnifierSourceOnly(dx: clampedDX, dy: clampedDY)
            case .both:
                let clamped = Self.clampedTranslation(dx: rawDX, dy: rawDY, for: originalItem, within: bounds)
                moved = originalItem.translated(dx: clamped.dx, dy: clamped.dy)
            }
        } else {
            let clamped = Self.clampedTranslation(dx: rawDX, dy: rawDY, for: originalItem, within: bounds)
            moved = originalItem.translated(dx: clamped.dx, dy: clamped.dy)
        }
        guard moved != items[idx] else { return false }
        items[idx] = moved
        return true
    }

    @discardableResult
    public mutating func beginResizeSelected(handle: AnnotationControlHandle, at point: CGPoint) -> Bool {
        cancelDraft()
        guard let item = selectedItem else { return false }
        lastCoalescedAction = nil
        if handle == .rotate {
            return beginRotateSelected(at: point)
        }
        transformSession = .resizing(id: item.id, handle: handle, originalItem: item, snapshotBefore: items)
        return true
    }

    @discardableResult
    public mutating func beginRotateSelected(at point: CGPoint) -> Bool {
        cancelDraft()
        guard let item = selectedItem else { return false }
        let pivot = AnnotationHitTester.rotationPivot(of: item)
        let startAngle = atan2(point.y - pivot.y, point.x - pivot.x)
        lastCoalescedAction = nil
        transformSession = .rotating(
            id: item.id,
            pivot: pivot,
            startAngle: startAngle,
            originalItem: item,
            snapshotBefore: items
        )
        return true
    }

    @discardableResult
    public mutating func updateRotateSelected(to point: CGPoint, constrain: Bool = false) -> Bool {
        guard case .rotating(let id, let pivot, let startAngle, let originalItem, _) = transformSession,
              let idx = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let dx = point.x - pivot.x
        let dy = point.y - pivot.y
        guard hypot(dx, dy) > 2.0 else { return false }

        let currentAngle = atan2(dy, dx)
        var nextAngle = AnnotationItem.normalizedAngle(originalItem.rotation + (currentAngle - startAngle))

        if constrain {
            // Shift 锁定 15° 整档步进
            let step = CGFloat.pi / 12.0
            nextAngle = AnnotationItem.normalizedAngle((nextAngle / step).rounded() * step)
        } else {
            // 接近水平/垂直 90° 倍数（±2.5° 内）轻度磁吸归正，方便摆平
            let snapStep = CGFloat.pi / 2.0
            let nearest = (nextAngle / snapStep).rounded() * snapStep
            let magneticTolerance: CGFloat = 2.5 * .pi / 180.0
            if abs(nextAngle - nearest) <= magneticTolerance {
                nextAngle = AnnotationItem.normalizedAngle(nearest)
            }
        }

        let rotated = originalItem.withRotation(nextAngle)
        guard rotated != items[idx] else { return false }
        items[idx] = rotated
        return true
    }

    @discardableResult
    public mutating func resetRotationSelected() -> Bool {
        cancelDraft()
        cancelTransformSelected()
        preciseRotationRemainderDegrees = 0
        guard let id = selectedID,
              let idx = items.firstIndex(where: { $0.id == id }),
              abs(items[idx].rotation) > 1e-5 else {
            return false
        }
        recordUndoSnapshot()
        lastCoalescedAction = nil
        items[idx] = items[idx].withRotation(0)
        return true
    }

    /// 悬停在顶部旋转柄（小天线）上滚轮旋转选中图元：
    /// - 鼠标离散滚轮：默认按 5° 整档对齐步进（按住 Shift 为 15° 整档，按住 Option 为 1° 微调），天然能精准归零/落到 90°；
    /// - 触控板高精度滚动：丝滑连续旋转（Shift 仍按 15° 整档，Option 为超细腻微调）；
    /// - 连续滚轮自动合并为单条 `⌘Z` 撤销快照。
    @discardableResult
    public mutating func rotateSelectedByWheel(
        delta: CGFloat,
        isPrecise: Bool,
        constrain: Bool = false,
        fine: Bool = false
    ) -> Bool {
        guard delta != 0,
              let id = selectedID,
              let idx = items.firstIndex(where: { $0.id == id }),
              AnnotationHitTester.rotateStemEndpoints(for: items[idx]) != nil else {
            return false
        }

        let currentDeg = items[idx].rotation * 180.0 / .pi
        let nextDeg: CGFloat

        if isPrecise {
            if constrain {
                preciseRotationRemainderDegrees += delta * 0.55
                let threshold: CGFloat = 12.0
                guard abs(preciseRotationRemainderDegrees) >= threshold else { return false }
                let direction: CGFloat = preciseRotationRemainderDegrees > 0 ? 1.0 : -1.0
                preciseRotationRemainderDegrees -= direction * threshold
                nextDeg = Self.stepAlignedDegrees(from: currentDeg, step: 15.0, positive: direction > 0)
            } else {
                preciseRotationRemainderDegrees = 0
                let scale: CGFloat = fine ? 0.14 : 0.42
                nextDeg = currentDeg + delta * scale
            }
        } else {
            preciseRotationRemainderDegrees = 0
            let stepDeg: CGFloat = constrain ? 15.0 : (fine ? 1.0 : 5.0)
            nextDeg = Self.stepAlignedDegrees(from: currentDeg, step: stepDeg, positive: delta > 0)
        }

        let nextRadians = AnnotationItem.normalizedAngle(nextDeg * .pi / 180.0)
        let rotated = items[idx].withRotation(nextRadians)
        guard rotated != items[idx] else { return false }

        if lastCoalescedAction != .rotateWheel(id) {
            recordUndoSnapshot()
            lastCoalescedAction = .rotateWheel(id)
        }
        items[idx] = rotated
        return true
    }

    private static func stepAlignedDegrees(from currentDeg: CGFloat, step: CGFloat, positive: Bool) -> CGFloat {
        let eps: CGFloat = 1e-4
        if positive {
            return (floor((currentDeg + eps) / step) + 1.0) * step
        }
        return (ceil((currentDeg - eps) / step) - 1.0) * step
    }

    @discardableResult
    public mutating func updateResizeSelected(
        to point: CGPoint,
        constrain: Bool = false,
        within bounds: CGRect
    ) -> Bool {
        guard case .resizing(let id, let handle, let originalItem, _) = transformSession,
              let idx = items.firstIndex(where: { $0.id == id }) else {
            return false
        }

        let targetPoint: CGPoint
        if bounds.isEmpty {
            targetPoint = point
        } else {
            targetPoint = CGPoint(
                x: min(max(point.x, bounds.minX), bounds.maxX),
                y: min(max(point.y, bounds.minY), bounds.maxY)
            )
        }

        let resized: AnnotationItem
        switch originalItem.kind {
        case .arrow(let start, let end, let c, let w, let o, let ow):
            switch handle {
            case .arrowStart:
                let nextStart = constrain ? Self.snapTo45Degrees(from: end, to: targetPoint) : targetPoint
                resized = .arrow(id: id, start: nextStart, end: end, color: c, width: w, outlineColor: o, outlineWidth: ow)
            case .arrowEnd:
                let nextEnd = constrain ? Self.snapTo45Degrees(from: start, to: targetPoint) : targetPoint
                resized = .arrow(id: id, start: start, end: nextEnd, color: c, width: w, outlineColor: o, outlineWidth: ow)
            default:
                return false
            }

        case .rectangle(let rect, let c, let w, let o, let ow, let filled):
            guard let nextRect = Self.resizedRotatedRect(
                originalRect: rect.standardized,
                rotation: originalItem.rotation,
                handle: handle,
                targetWorldPoint: targetPoint,
                constrainSquare: constrain,
                bounds: bounds
            ) else { return false }
            resized = .rectangle(id: id, rect: nextRect, color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled, rotation: originalItem.rotation)

        case .ellipse(let rect, let c, let w, let o, let ow, let filled):
            guard let nextRect = Self.resizedRotatedRect(
                originalRect: rect.standardized,
                rotation: originalItem.rotation,
                handle: handle,
                targetWorldPoint: targetPoint,
                constrainSquare: constrain,
                bounds: bounds
            ) else { return false }
            resized = .ellipse(id: id, rect: nextRect, color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled, rotation: originalItem.rotation)

        case .counter(let center, let num, _, let c, let w, let o, let ow):
            guard handle == .counterTail else { return false }
            // 在图元局部未旋转坐标系中调整尖角指向，支持旋转态与 Shift 45° 锁定，拖回圆内自动收起尖角
            let localTarget = targetPoint.applying(AnnotationHitTester.inverseRotationTransform(for: originalItem))
            let resolved = constrain ? Self.snapTo45Degrees(from: center, to: localTarget) : localTarget
            let retractRadius = max(14.0, w.counterDiameterPoints * 0.5 * 1.18)
            let nextTail: CGPoint? = hypot(resolved.x - center.x, resolved.y - center.y) >= retractRadius ? resolved : nil
            resized = .counter(
                id: id,
                center: center,
                number: num,
                tailPoint: nextTail,
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow,
                rotation: originalItem.rotation
            )

        case .magnifier(let src, let lens, let zoom, let ratio, let c, let w, let o, let ow):
            switch handle {
            case .magnifierSourceTopLeft, .magnifierSourceTopRight, .magnifierSourceBottomRight, .magnifierSourceBottomLeft:
                let minSide = AnnotationItem.minMagnifierSourceSide
                let nextSrc: CGRect
                if ratio >= 0.85 {
                    // 高圆角/圆形状态下沿 45° 弧边以圆心为中心对称缩放（按住 Shift 锁正圆），焦点不跑偏
                    let cx = src.midX
                    let cy = src.midY
                    let k: CGFloat = 1.0 - (1.0 - 0.70710678) * ratio
                    var halfW = max(minSide * 0.5, abs(targetPoint.x - cx) / max(0.5, k))
                    var halfH = max(minSide * 0.5, abs(targetPoint.y - cy) / max(0.5, k))
                    if constrain {
                        let r = max(halfW, halfH)
                        halfW = r
                        halfH = r
                    }
                    if !bounds.isEmpty {
                        let maxHalfW = max(minSide * 0.5, min(cx - bounds.minX, bounds.maxX - cx))
                        let maxHalfH = max(minSide * 0.5, min(cy - bounds.minY, bounds.maxY - cy))
                        if constrain {
                            let r = min(halfW, min(maxHalfW, maxHalfH))
                            halfW = max(minSide * 0.5, r)
                            halfH = max(minSide * 0.5, r)
                        } else {
                            halfW = min(halfW, maxHalfW)
                            halfH = min(halfH, maxHalfH)
                        }
                    }
                    nextSrc = CGRect(x: cx - halfW, y: cy - halfH, width: halfW * 2.0, height: halfH * 2.0)
                } else {
                    guard let anchor = Self.oppositeCornerAnchor(for: handle, in: src) else { return false }
                    let rawNext = Self.shapeRect(from: anchor, to: targetPoint, constrainSquare: constrain, bounds: bounds)
                    nextSrc = CGRect(
                        x: rawNext.minX,
                        y: rawNext.minY,
                        width: max(rawNext.width, minSide),
                        height: max(rawNext.height, minSide)
                    )
                }
                resized = .magnifier(
                    id: id,
                    sourceRect: nextSrc,
                    lensCenter: lens,
                    zoom: zoom,
                    cornerRatio: ratio,
                    color: c,
                    width: w,
                    outlineColor: o,
                    outlineWidth: ow
                )
            case .topLeft, .topRight, .bottomRight, .bottomLeft:
                let arcInsetFactor: CGFloat = 1.0 - 0.70710678
                let minSrcSide = min(src.width, src.height)
                let insetPerZoom = minSrcSide * 0.5 * ratio * arcInsetFactor
                let effHalfWPerZoom = max(4.0, src.width * 0.5 - insetPerZoom)
                let effHalfHPerZoom = max(4.0, src.height * 0.5 - insetPerZoom)
                let zoomX = abs(targetPoint.x - lens.x) / effHalfWPerZoom
                let zoomY = abs(targetPoint.y - lens.y) / effHalfHPerZoom
                let nextZoom = max(zoomX, zoomY)
                resized = .magnifier(
                    id: id,
                    sourceRect: src,
                    lensCenter: lens,
                    zoom: nextZoom,
                    cornerRatio: ratio,
                    color: c,
                    width: w,
                    outlineColor: o,
                    outlineWidth: ow
                )
                if let resolved = resized.magnifierZoom {
                    magnifierZoom = resolved
                }
            default:
                return false
            }

        case .brush, .highlighter, .mosaic, .text:
            return false
        }

        guard resized != items[idx] else { return false }
        items[idx] = resized
        return true
    }

    /// 滚轮丝滑调节当前选中放大镜的放大倍率（1.5x – 5.0x），连续滚动合并为单步 `⌘Z` 撤销。
    @discardableResult
    public mutating func adjustSelectedMagnifierZoom(delta: CGFloat, isPrecise: Bool) -> Bool {
        guard delta != 0,
              let id = selectedID,
              let idx = items.firstIndex(where: { $0.id == id }),
              let currentZoom = items[idx].magnifierZoom else {
            return false
        }
        let nextZoom: CGFloat
        if isPrecise {
            preciseZoomRemainder += delta * 0.014
            let tenths = (preciseZoomRemainder * 10.0).rounded(.towardZero)
            guard tenths != 0 else { return false }
            let step = tenths / 10.0
            preciseZoomRemainder -= step
            nextZoom = currentZoom + step
        } else {
            preciseZoomRemainder = 0
            let step: CGFloat = delta > 0 ? 0.2 : -0.2
            nextZoom = currentZoom + step
        }
        guard let updated = items[idx].withMagnifierZoom(nextZoom), updated != items[idx] else {
            return false
        }
        if lastCoalescedAction != .rezoom(id) {
            recordUndoSnapshot()
            lastCoalescedAction = .rezoom(id)
        }
        items[idx] = updated
        if let resolved = updated.magnifierZoom {
            magnifierZoom = resolved
        }
        return true
    }

    /// 调整当前选中序号标号的数字（1–99），连续步进自动合并为单条撤销快照。
    @discardableResult
    public mutating func adjustSelectedCounterNumber(delta: Int) -> Bool {
        guard delta != 0,
              let id = selectedID,
              let idx = items.firstIndex(where: { $0.id == id }),
              let currentNum = items[idx].counterNumber,
              let updated = items[idx].withCounterNumber(currentNum + delta),
              updated != items[idx] else {
            return false
        }
        if lastCoalescedAction != .renumber(id) {
            recordUndoSnapshot()
            lastCoalescedAction = .renumber(id)
        }
        items[idx] = updated
        return true
    }

    @discardableResult
    public mutating func endTransformSelected() -> Bool {
        guard let session = transformSession else { return false }
        transformSession = nil

        switch session {
        case .movingGroup(_, _, _, _, let snapshotBefore):
            guard items != snapshotBefore else { return false }
            pushUndoSnapshot(snapshotBefore)
            return true

        case .moving(let itemID, _, let originalItem, let snapshotBefore, _),
             .resizing(let itemID, _, let originalItem, let snapshotBefore),
             .rotating(let itemID, _, _, let originalItem, let snapshotBefore):
            guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return false }
            let current = items[idx]
            if Self.isDegenerate(current) {
                items[idx] = originalItem
                return false
            }
            guard current != originalItem else { return false }
            pushUndoSnapshot(snapshotBefore)
            return true
        }
    }

    public mutating func cancelTransformSelected() {
        guard let session = transformSession else { return }
        transformSession = nil
        items = session.snapshotBefore
    }

    @discardableResult
    public mutating func nudgeSelected(dx: CGFloat, dy: CGFloat, within bounds: CGRect) -> Bool {
        guard dx != 0 || dy != 0 else { return false }
        let selectedList = selectedItems
        guard !selectedList.isEmpty else { return false }

        let groupBox = AnnotationHitTester.groupBoundingBox(of: selectedList)
        let clamped = Self.clampedTranslation(dx: dx, dy: dy, forBox: groupBox, within: bounds)
        var nextItems = items
        var changed = false
        for idx in nextItems.indices where selectedIDs.contains(nextItems[idx].id) {
            let moved = nextItems[idx].translated(dx: clamped.dx, dy: clamped.dy)
            if moved != nextItems[idx] {
                nextItems[idx] = moved
                changed = true
            }
        }
        guard changed else { return false }

        if lastCoalescedAction != .nudge(selectedIDs) {
            recordUndoSnapshot()
            lastCoalescedAction = .nudge(selectedIDs)
        }
        items = nextItems
        return true
    }

    @discardableResult
    public mutating func deleteSelected() -> Bool {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        guard !selectedIDs.isEmpty else { return false }
        let removedAny = items.contains { selectedIDs.contains($0.id) }
        guard removedAny else { return false }
        recordUndoSnapshot()
        lastCoalescedAction = nil
        items.removeAll { selectedIDs.contains($0.id) }
        selectedIDs.removeAll()
        syncPopoversWithSelection()
        return true
    }

    // MARK: - 快照级撤销 / 重做

    @discardableResult
    public mutating func undo() -> Bool {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        guard let previous = undoHistory.popLast() else { return false }
        redoHistory.append(items)
        items = previous
        selectedIDs = selectedIDs.intersection(Set(items.map(\.id)))
        syncPopoversWithSelection()
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        guard let restored = redoHistory.popLast() else { return false }
        undoHistory.append(items)
        items = restored
        selectedIDs = selectedIDs.intersection(Set(items.map(\.id)))
        syncPopoversWithSelection()
        return true
    }

    public mutating func clearAll() {
        cancelDraft()
        cancelTransformSelected()
        cancelMarqueeSelection()
        lastCoalescedAction = nil
        preciseZoomRemainder = 0
        preciseCornerRemainder = 0
        preciseRotationRemainderDegrees = 0
        selectedIDs.removeAll()
        items.removeAll()
        undoHistory.removeAll()
        redoHistory.removeAll()
    }

    private mutating func appendCommitted(_ item: AnnotationItem, autoSelect: Bool) {
        recordUndoSnapshot()
        lastCoalescedAction = nil
        items.append(item)
        selectedIDs = autoSelect ? [item.id] : []
    }

    private mutating func recordUndoSnapshot() {
        pushUndoSnapshot(items)
    }

    private mutating func pushUndoSnapshot(_ snapshot: [AnnotationItem]) {
        undoHistory.append(snapshot)
        if undoHistory.count > Self.maxUndoSnapshots {
            undoHistory.removeFirst(undoHistory.count - Self.maxUndoSnapshots)
        }
        redoHistory.removeAll()
    }

    private static func isDegenerate(_ item: AnnotationItem) -> Bool {
        switch item.kind {
        case .arrow(let start, let end, _, _, _, _):
            return hypot(end.x - start.x, end.y - start.y) < Self.minShapeDragDistance
        case .rectangle(let rect, _, _, _, _, _), .ellipse(let rect, _, _, _, _, _):
            return rect.width < Self.minShapeDragDistance && rect.height < Self.minShapeDragDistance
        default:
            return false
        }
    }

    private static func oppositeCornerAnchor(for handle: AnnotationControlHandle, in rect: CGRect) -> CGPoint? {
        switch handle {
        case .topLeft, .magnifierSourceTopLeft:         return CGPoint(x: rect.maxX, y: rect.minY)
        case .topRight, .magnifierSourceTopRight:       return CGPoint(x: rect.minX, y: rect.minY)
        case .bottomRight, .magnifierSourceBottomRight: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomLeft, .magnifierSourceBottomLeft:   return CGPoint(x: rect.maxX, y: rect.maxY)
        case .arrowStart, .arrowEnd, .counterTail, .rotate:
            return nil
        }
    }

    /// 框选较大取景区域时智能收敛首帧放大倍率，避免刚松手特写窗就撑破整个截屏选区（后续仍可自由滚轮放大至 6×）。
    public static func initialMagnifierZoom(
        for sourceSize: CGSize,
        preferredZoom: CGFloat,
        within bounds: CGRect
    ) -> CGFloat {
        guard !bounds.isEmpty else {
            return min(max(preferredZoom, AnnotationItem.minMagnifierZoom), AnnotationItem.maxMagnifierZoom)
        }
        let maxW = max(140.0, bounds.width * 0.72)
        let maxH = max(100.0, bounds.height * 0.62)
        let fitW = maxW / max(AnnotationItem.minMagnifierSourceSide, sourceSize.width)
        let fitH = maxH / max(AnnotationItem.minMagnifierSourceSide, sourceSize.height)
        let cap = max(AnnotationItem.minMagnifierZoom, min(fitW, fitH))
        let resolved = min(preferredZoom, cap)
        return (min(max(resolved, AnnotationItem.minMagnifierZoom), AnnotationItem.maxMagnifierZoom) * 10.0).rounded() / 10.0
    }

    /// 自动为新建放大镜挑选不遮挡取景框、且最宽敞干净的特写窗落点：
    /// 若取景框位于选区内，优先在选区内按 上 → 下 → 右 → 左 寻找不遮挡的纯净位置（开箱即落入成图内）；
    /// 若选区偏紧凑或取景框本身就在选区外，则无缝回退到全屏边界，确保绝不挡住取景框。
    public static func preferredMagnifierLensCenter(
        for sourceRect: CGRect,
        zoom: CGFloat,
        within bounds: CGRect,
        preferredBounds: CGRect = .zero
    ) -> CGPoint {
        let src = sourceRect.standardized
        let lensW = max(AnnotationItem.minMagnifierSourceSide, src.width * zoom)
        let lensH = max(AnnotationItem.minMagnifierSourceSide, src.height * zoom)
        let gap: CGFloat = 24.0
        let pad: CGFloat = 10.0

        let above = CGPoint(x: src.midX, y: src.maxY + gap + lensH * 0.5)
        let below = CGPoint(x: src.midX, y: src.minY - gap - lensH * 0.5)
        let right = CGPoint(x: src.maxX + gap + lensW * 0.5, y: src.midY)
        let left  = CGPoint(x: src.minX - gap - lensW * 0.5, y: src.midY)
        let candidates = [above, below, right, left]

        func clamped(_ center: CGPoint, inside container: CGRect) -> CGPoint {
            let halfW = min(lensW * 0.5, max(0, container.width * 0.5))
            let halfH = min(lensH * 0.5, max(0, container.height * 0.5))
            return CGPoint(
                x: min(max(center.x, container.minX + halfW), container.maxX - halfW),
                y: min(max(center.y, container.minY + halfH), container.maxY - halfH)
            )
        }
        func rectFor(_ center: CGPoint) -> CGRect {
            CGRect(x: center.x - lensW * 0.5, y: center.y - lensH * 0.5, width: lensW, height: lensH)
        }

        if !preferredBounds.isEmpty, preferredBounds.intersects(src) {
            let safePref = preferredBounds.insetBy(dx: pad, dy: pad)
            if safePref.width >= lensW, safePref.height >= lensH {
                for candidate in candidates {
                    let c = clamped(candidate, inside: safePref)
                    let r = rectFor(c)
                    if safePref.contains(r) && !r.insetBy(dx: -6, dy: -6).intersects(src) {
                        return c
                    }
                }
            }
        }

        guard !bounds.isEmpty else { return above }

        let safeBounds = bounds.insetBy(dx: pad, dy: pad)
        for candidate in candidates {
            let c = clamped(candidate, inside: safeBounds)
            let r = rectFor(c)
            if safeBounds.contains(r) && !r.insetBy(dx: -6, dy: -6).intersects(src) {
                return c
            }
        }

        // 若空间极端局促，挑出四方向中与取景框重叠面积最小、可见面积最宽裕的一侧
        var bestCenter = clamped(above, inside: safeBounds)
        var bestScore = -CGFloat.greatestFiniteMagnitude
        for candidate in candidates {
            let c = clamped(candidate, inside: safeBounds)
            let r = rectFor(c)
            let overlap = r.intersection(src)
            let overlapArea = overlap.isNull ? 0 : overlap.width * overlap.height
            let visible = r.intersection(bounds)
            let visibleArea = visible.isNull ? 0 : visible.width * visible.height
            let score = visibleArea - overlapArea * 4.0
            if score > bestScore {
                bestScore = score
                bestCenter = c
            }
        }
        return bestCenter
    }

    /// 旋转态矩形/椭圆的锚点锁定缩放：逆旋转至局部坐标系缩放后，精确补偿世界中心漂移，保证对角锚点纹丝不动。
    private static func resizedRotatedRect(
        originalRect: CGRect,
        rotation: CGFloat,
        handle: AnnotationControlHandle,
        targetWorldPoint: CGPoint,
        constrainSquare: Bool,
        bounds: CGRect
    ) -> CGRect? {
        guard let anchorLocal = oppositeCornerAnchor(for: handle, in: originalRect) else { return nil }
        guard abs(rotation) > 1e-5 else {
            return Self.shapeRect(from: anchorLocal, to: targetWorldPoint, constrainSquare: constrainSquare, bounds: bounds)
        }

        let origCenter = CGPoint(x: originalRect.midX, y: originalRect.midY)
        let cosR = cos(rotation)
        let sinR = sin(rotation)

        // 原始对角锚点在世界坐标中的固定位置
        let anchorRelX = anchorLocal.x - origCenter.x
        let anchorRelY = anchorLocal.y - origCenter.y
        let anchorWorld = CGPoint(
            x: origCenter.x + anchorRelX * cosR - anchorRelY * sinR,
            y: origCenter.y + anchorRelX * sinR + anchorRelY * cosR
        )

        // 将鼠标目标点逆旋转到原始局部坐标系
        let mouseRelX = targetWorldPoint.x - origCenter.x
        let mouseRelY = targetWorldPoint.y - origCenter.y
        let mouseLocal = CGPoint(
            x: origCenter.x + mouseRelX * cosR + mouseRelY * sinR,
            y: origCenter.y - mouseRelX * sinR + mouseRelY * cosR
        )

        let rawLocal = Self.shapeRect(from: anchorLocal, to: mouseLocal, constrainSquare: constrainSquare)
        let newCenterLocal = CGPoint(x: rawLocal.midX, y: rawLocal.midY)

        // 令 anchorLocal 在新局部中心旋转后仍精确落回 anchorWorld
        let newAnchorRelX = anchorLocal.x - newCenterLocal.x
        let newAnchorRelY = anchorLocal.y - newCenterLocal.y
        let rotatedOffsetX = newAnchorRelX * cosR - newAnchorRelY * sinR
        let rotatedOffsetY = newAnchorRelX * sinR + newAnchorRelY * cosR
        let desiredCenterX = anchorWorld.x - rotatedOffsetX
        let desiredCenterY = anchorWorld.y - rotatedOffsetY

        return rawLocal.offsetBy(dx: desiredCenterX - newCenterLocal.x, dy: desiredCenterY - newCenterLocal.y)
    }

    private static func clampedTranslation(
        dx: CGFloat,
        dy: CGFloat,
        for item: AnnotationItem,
        within bounds: CGRect
    ) -> (dx: CGFloat, dy: CGFloat) {
        clampedTranslation(dx: dx, dy: dy, forBox: AnnotationHitTester.boundingBox(of: item), within: bounds)
    }

    private static func clampedTranslation(
        dx: CGFloat,
        dy: CGFloat,
        forBox box: CGRect,
        within bounds: CGRect
    ) -> (dx: CGFloat, dy: CGFloat) {
        guard !bounds.isEmpty, !box.isEmpty else { return (dx, dy) }

        let clampedDX: CGFloat
        if box.width <= bounds.width {
            clampedDX = min(max(dx, bounds.minX - box.minX), bounds.maxX - box.maxX)
        } else {
            clampedDX = min(max(dx, bounds.minX - box.maxX + 16), bounds.maxX - box.minX - 16)
        }

        let clampedDY: CGFloat
        if box.height <= bounds.height {
            clampedDY = min(max(dy, bounds.minY - box.minY), bounds.maxY - box.maxY)
        } else {
            clampedDY = min(max(dy, bounds.minY - box.maxY + 16), bounds.maxY - box.minY - 16)
        }
        return (clampedDX, clampedDY)
    }

    private static func shapeRect(
        from anchor: CGPoint,
        to point: CGPoint,
        constrainSquare: Bool,
        bounds: CGRect = .zero
    ) -> CGRect {
        let dx = point.x - anchor.x
        let dy = point.y - anchor.y
        if constrainSquare {
            var side = max(abs(dx), abs(dy))
            if !bounds.isEmpty {
                let maxXSpan = dx >= 0 ? (bounds.maxX - anchor.x) : (anchor.x - bounds.minX)
                let maxYSpan = dy >= 0 ? (bounds.maxY - anchor.y) : (anchor.y - bounds.minY)
                side = min(side, max(0, min(maxXSpan, maxYSpan)))
            }
            let endX = anchor.x + (dx >= 0 ? side : -side)
            let endY = anchor.y + (dy >= 0 ? side : -side)
            return CGRect(
                x: min(anchor.x, endX),
                y: min(anchor.y, endY),
                width: side,
                height: side
            )
        }
        return CGRect(
            x: min(anchor.x, point.x),
            y: min(anchor.y, point.y),
            width: abs(dx),
            height: abs(dy)
        )
    }

    private static func snapTo45Degrees(from start: CGPoint, to point: CGPoint) -> CGPoint {
        let dx = point.x - start.x
        let dy = point.y - start.y
        let dist = hypot(dx, dy)
        guard dist > 0.001 else { return point }
        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4.0
        let snapped = (angle / step).rounded() * step
        return CGPoint(
            x: start.x + cos(snapped) * dist,
            y: start.y + sin(snapped) * dist
        )
    }

    /// 360° 任意角度笔直直线：仅在接近水平/竖直（±4° 内）轻度磁吸归正，其余任意斜率均完全跟随光标拉出直线。
    private static func straightLineWithAxisMagnet(from start: CGPoint, to point: CGPoint) -> CGPoint {
        let dx = point.x - start.x
        let dy = point.y - start.y
        let dist = hypot(dx, dy)
        guard dist > 0.001 else { return point }
        let angle = atan2(dy, dx)
        let axisStep = CGFloat.pi / 2.0
        let nearestAxis = (angle / axisStep).rounded() * axisStep
        let magnetTolerance: CGFloat = 4.0 * .pi / 180.0
        if abs(angle - nearestAxis) <= magnetTolerance {
            return CGPoint(
                x: start.x + cos(nearestAxis) * dist,
                y: start.y + sin(nearestAxis) * dist
            )
        }
        return point
    }
}
