import AppKit
import CoreGraphics

/// 截屏批注工具类型。
public enum AnnotationTool: String, CaseIterable, Codable, Sendable, Equatable {
    case select
    case brush
    case highlighter
    case arrow
    case rectangle
    case ellipse
    case mosaic
    case text
    case counter
    case magnifier

    public var symbolName: String {
        switch self {
        case .select:      return "cursorarrow"
        case .brush:       return "scribble.variable"
        case .highlighter: return "highlighter"
        case .arrow:       return "arrow.up.right"
        case .rectangle:   return "rectangle"
        case .ellipse:     return "circle"
        case .mosaic:      return "square.grid.3x3.fill"
        case .text:        return "character.textbox"
        case .counter:     return "1.circle"
        case .magnifier:   return "magnifyingglass"
        }
    }

    public var tooltipKey: L10nKey {
        switch self {
        case .select:      return .annotationToolSelectTooltip
        case .brush:       return .annotationToolBrushTooltip
        case .highlighter: return .annotationToolHighlighterTooltip
        case .arrow:       return .annotationToolArrowTooltip
        case .rectangle:   return .annotationToolRectTooltip
        case .ellipse:     return .annotationToolEllipseTooltip
        case .mosaic:      return .annotationToolMosaicTooltip
        case .text:        return .annotationToolTextTooltip
        case .counter:     return .annotationToolCounterTooltip
        case .magnifier:   return .annotationToolMagnifierTooltip
        }
    }

    /// 马赛克与空选态的选择工具不需要颜色选择器，其余工具共用调色板。
    public var usesColor: Bool {
        self != .mosaic && self != .select
    }

    /// 荧光笔（半透明高亮墨水）、马赛克与空选态选择工具不使用外描边。
    public var usesOutline: Bool {
        usesColor && self != .highlighter
    }
}

/// 批注颜色（sRGB 值类型）：内置 10 个高对比度精选预设，并支持任意自定义颜色。
public struct AnnotationColor: Sendable, Equatable, Hashable {
    public let r: CGFloat
    public let g: CGFloat
    public let b: CGFloat
    public let a: CGFloat

    public init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1.0) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    public init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat = 1.0) {
        let h = ((hue.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0)
        let s = min(max(saturation, 0), 1)
        let v = min(max(brightness, 0), 1)
        let i = Int(floor(h * 6.0))
        let f = h * 6.0 - CGFloat(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)
        switch i % 6 {
        case 0: self.init(r: v, g: t, b: p, a: alpha)
        case 1: self.init(r: q, g: v, b: p, a: alpha)
        case 2: self.init(r: p, g: v, b: t, a: alpha)
        case 3: self.init(r: p, g: q, b: v, a: alpha)
        case 4: self.init(r: t, g: p, b: v, a: alpha)
        default: self.init(r: v, g: p, b: q, a: alpha)
        }
    }

    public static let red    = AnnotationColor(r: 1.00, g: 0.23, b: 0.19) // #FF3B30
    public static let orange = AnnotationColor(r: 1.00, g: 0.58, b: 0.00) // #FF9500
    public static let yellow = AnnotationColor(r: 1.00, g: 0.80, b: 0.00) // #FFCC00
    public static let green  = AnnotationColor(r: 0.20, g: 0.78, b: 0.35) // #34C759
    public static let teal   = AnnotationColor(r: 0.00, g: 0.78, b: 0.75) // #00C7BE
    public static let blue   = AnnotationColor(r: 0.04, g: 0.52, b: 1.00) // #0A84FF
    public static let purple = AnnotationColor(r: 0.69, g: 0.32, b: 0.87) // #AF52DE
    public static let pink   = AnnotationColor(r: 1.00, g: 0.18, b: 0.33) // #FF2D55
    public static let white  = AnnotationColor(r: 1.00, g: 1.00, b: 1.00) // #FFFFFF
    public static let black  = AnnotationColor(r: 0.11, g: 0.11, b: 0.12) // #1C1C1E

    public static let presets: [AnnotationColor] = [
        .red, .orange, .yellow, .green, .teal,
        .blue, .purple, .pink, .white, .black,
    ]

    /// 外描边（外边框）精选预设色（前两项为高对比度白/黑，紧跟常用强调色）。
    public static let outlinePresets: [AnnotationColor] = [
        .white, .black, .red, .orange, .yellow, .green, .blue, .purple,
    ]

    public var isPreset: Bool {
        Self.presets.contains(where: { isApproximatelyEqual(to: $0) })
    }

    public func isApproximatelyEqual(to other: AnnotationColor, tolerance: CGFloat = 0.015) -> Bool {
        abs(r - other.r) <= tolerance
            && abs(g - other.g) <= tolerance
            && abs(b - other.b) <= tolerance
            && abs(a - other.a) <= tolerance
    }

    public var hsb: (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        let brightness = maxC
        let saturation = maxC > 0.0001 ? (delta / maxC) : 0

        var hue: CGFloat = 0
        if delta > 0.0001 {
            if maxC == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == g {
                hue = ((b - r) / delta) + 2.0
            } else {
                hue = ((r - g) / delta) + 4.0
            }
            hue /= 6.0
            if hue < 0 { hue += 1.0 }
        }
        return (hue, saturation, brightness)
    }

    public var hexString: String {
        let ri = Int((r * 255).rounded())
        let gi = Int((g * 255).rounded())
        let bi = Int((b * 255).rounded())
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    public init?(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard stripped.count == 6, let value = UInt32(stripped, radix: 16) else {
            return nil
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        self.init(r: r, g: g, b: b, a: 1.0)
    }

    public var cgColor: CGColor {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: [r, g, b, a])
            ?? CGColor(red: r, green: g, blue: b, alpha: a)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    /// 依据相对亮度自动挑选高对比度前景字色（浅黄/纯白底配深炭黑，鲜艳/深色底配纯白），确保序号标号永不撞色。
    public var preferredContrastingTextColor: AnnotationColor {
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.68 ? .black : .white
    }
}

/// 连续可调画笔粗细（1–24 pt，支持滚轮精细调节与单击循环预设，同时联动箭头/马赛克/文字尺寸）。
public struct AnnotationStrokeWidth: Sendable, Equatable, Hashable {
    public static let minPoints: CGFloat = 1.0
    public static let maxPoints: CGFloat = 24.0
    public static let presets: [CGFloat] = [2.0, 4.0, 8.0, 14.0, 20.0]

    public static let thin = AnnotationStrokeWidth(points: 2.0)
    public static let medium = AnnotationStrokeWidth(points: 4.0)
    public static let thick = AnnotationStrokeWidth(points: 8.0)

    /// 视图坐标下的描边宽度（pt，范围 1...24）
    public let strokePoints: CGFloat

    public init(points: CGFloat) {
        let clamped = min(max(points, Self.minPoints), Self.maxPoints)
        self.strokePoints = (clamped * 2.0).rounded() / 2.0
    }

    public var normalizedRatio: CGFloat {
        (strokePoints - Self.minPoints) / (Self.maxPoints - Self.minPoints)
    }

    public var displayPixels: Int {
        Int(strokePoints.rounded())
    }

    public var mosaicBrushPoints: CGFloat {
        min(68.0, max(12.0, 10.0 + strokePoints * 2.8))
    }

    public var mosaicBlockPoints: CGFloat {
        min(24.0, max(5.0, (5.0 + strokePoints * 0.85).rounded()))
    }

    public var fontSizePoints: CGFloat {
        min(56.0, max(12.0, 12.0 + strokePoints * 1.8))
    }

    /// 荧光笔宽幅（默认 4px -> 18.4pt，贴合单行正文高度，可在 13.6–50.4pt 间丝滑无级调节）。
    public var highlighterPoints: CGFloat {
        min(54.0, max(12.0, 12.0 + strokePoints * 1.6))
    }

    /// 序号标号圆徽章直径（默认 4px -> 24pt，可在 20–56pt 间无级调节）。
    public var counterDiameterPoints: CGFloat {
        min(56.0, max(20.0, 18.0 + strokePoints * 1.5))
    }

    /// 放大镜特写卡片与取景框描边宽（默认 4px -> 2.2pt，克制纤细不喧宾夺主）。
    public var magnifierBorderPoints: CGFloat {
        min(4.0, max(1.5, 1.3 + strokePoints * 0.22))
    }

    public func nextPreset() -> AnnotationStrokeWidth {
        for value in Self.presets where value > strokePoints + 0.4 {
            return AnnotationStrokeWidth(points: value)
        }
        return AnnotationStrokeWidth(points: Self.presets[0])
    }
}

/// 连续可调的外描边（外边框）单侧厚度（0.5–10 pt，0.5pt 精细步进，支持滑条拖拽与悬停滚轮微调）。
public struct AnnotationOutlineWidth: Sendable, Equatable, Hashable {
    public static let minPoints: CGFloat = 0.5
    public static let maxPoints: CGFloat = 10.0
    public static let `default` = AnnotationOutlineWidth(points: 2.5)

    /// 视图坐标下的单侧外描边厚度（pt，范围 0.5...10.0）
    public let points: CGFloat

    public init(points: CGFloat) {
        let clamped = min(max(points, Self.minPoints), Self.maxPoints)
        self.points = (clamped * 2.0).rounded() / 2.0
    }

    /// 保留两位小数精度，用于文字/笔触滚轮连续等比缩放时避免每格四舍五入吃掉微小变化导致比例失真。
    public init(exactPoints: CGFloat) {
        let clamped = min(max(exactPoints, Self.minPoints), Self.maxPoints)
        self.points = (clamped * 100.0).rounded() / 100.0
    }

    /// 按比例等比缩放外描边单侧厚度（缩小文字/线条时外边框同步变细，保留字内空隙绝不糊成一团）。
    public func scaled(by factor: CGFloat) -> AnnotationOutlineWidth {
        guard factor.isFinite, factor > 0 else { return self }
        return AnnotationOutlineWidth(exactPoints: points * factor)
    }

    public var normalizedRatio: CGFloat {
        (points - Self.minPoints) / (Self.maxPoints - Self.minPoints)
    }

    public static func fromNormalized(_ ratio: CGFloat) -> AnnotationOutlineWidth {
        let clamped = min(max(ratio, 0), 1)
        return AnnotationOutlineWidth(points: minPoints + clamped * (maxPoints - minPoints))
    }

    public var displayText: String {
        let roundedHalf = (points * 2.0).rounded() / 2.0
        let roundedInt = roundedHalf.rounded()
        if abs(roundedHalf - roundedInt) < 0.01 {
            return "\(Int(roundedInt))px"
        }
        return String(format: "%.1fpx", roundedHalf)
    }
}

/// 连续可调的荧光笔不透明度（10%–90%，默认 38%），深色与浅色背景均可按需调节通透度。
public struct AnnotationHighlighterOpacity: Sendable, Equatable, Hashable {
    public static let minAlpha: CGFloat = 0.10
    public static let maxAlpha: CGFloat = 0.90
    public static let `default` = AnnotationHighlighterOpacity(alpha: 0.38)
    public static let presets: [CGFloat] = [0.20, 0.35, 0.50, 0.70, 0.85]

    public let alpha: CGFloat

    public init(alpha: CGFloat) {
        let clamped = min(max(alpha, Self.minAlpha), Self.maxAlpha)
        self.alpha = (clamped * 100.0).rounded() / 100.0
    }

    public var displayPercent: Int {
        Int((alpha * 100.0).rounded())
    }

    public var normalizedRatio: CGFloat {
        (alpha - Self.minAlpha) / (Self.maxAlpha - Self.minAlpha)
    }

    public static func fromNormalized(_ ratio: CGFloat) -> AnnotationHighlighterOpacity {
        let clamped = min(max(ratio, 0), 1)
        return AnnotationHighlighterOpacity(alpha: minAlpha + clamped * (maxAlpha - minAlpha))
    }
}

/// 钢笔/画笔单个采样点（携带事件时间戳以推导书写速度与笔锋粗细变化）。
public struct AnnotationBrushSample: Sendable, Equatable {
    public let point: CGPoint
    public let timestamp: TimeInterval

    public init(point: CGPoint, timestamp: TimeInterval = 0) {
        self.point = point
        self.timestamp = timestamp
    }

    public func translated(dx: CGFloat, dy: CGFloat) -> AnnotationBrushSample {
        AnnotationBrushSample(point: CGPoint(x: point.x + dx, y: point.y + dy), timestamp: timestamp)
    }
}

/// 批注图元的具体矢量几何与样式载荷。
public enum AnnotationKind: Sendable, Equatable {
    case brush(
        samples: [AnnotationBrushSample],
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default
    )
    case highlighter(
        points: [CGPoint],
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        opacity: AnnotationHighlighterOpacity = .default
    )
    case arrow(
        start: CGPoint,
        end: CGPoint,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default
    )
    case rectangle(
        rect: CGRect,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        isFilled: Bool = false
    )
    case ellipse(
        rect: CGRect,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        isFilled: Bool = false
    )
    case mosaic(points: [CGPoint], width: AnnotationStrokeWidth)
    case text(
        origin: CGPoint,
        content: String,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default
    )
    case counter(
        center: CGPoint,
        number: Int,
        tailPoint: CGPoint?,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default
    )
    case magnifier(
        sourceRect: CGRect,
        lensCenter: CGPoint,
        zoom: CGFloat,
        cornerRatio: CGFloat = AnnotationItem.defaultMagnifierCornerRatio,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default
    )
}

/// 带稳定 `UUID` 标识与 360° 旋转角的单条批注图元（支持二次选中、拖动平移、手柄缩放、自由旋转、重改样式/外描边与文本二次编辑）。
public struct AnnotationItem: Sendable, Equatable, Identifiable {
    public let id: UUID
    public var kind: AnnotationKind
    /// 绕图元自身几何中心旋转的弧度角（AppKit Y 轴向上坐标系，逆时针为正，范围 (-π, π]）。
    public var rotation: CGFloat

    public init(id: UUID = UUID(), kind: AnnotationKind, rotation: CGFloat = 0) {
        self.id = id
        self.kind = kind
        self.rotation = Self.normalizedAngle(rotation)
    }

    public static func normalizedAngle(_ radians: CGFloat) -> CGFloat {
        guard radians.isFinite else { return 0 }
        var angle = radians.truncatingRemainder(dividingBy: 2.0 * .pi)
        if angle > .pi { angle -= 2.0 * .pi }
        if angle <= -.pi { angle += 2.0 * .pi }
        if abs(angle) < 1e-5 { return 0 }
        return angle
    }

    public static func brush(
        id: UUID = UUID(),
        samples: [AnnotationBrushSample],
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        AnnotationItem(
            id: id,
            kind: .brush(samples: samples, color: color, width: width, outlineColor: outlineColor, outlineWidth: outlineWidth),
            rotation: rotation
        )
    }

    public static func highlighter(
        id: UUID = UUID(),
        points: [CGPoint],
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        opacity: AnnotationHighlighterOpacity = .default,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        AnnotationItem(
            id: id,
            kind: .highlighter(points: points, color: color, width: width, opacity: opacity),
            rotation: rotation
        )
    }

    public static func arrow(
        id: UUID = UUID(),
        start: CGPoint,
        end: CGPoint,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        AnnotationItem(
            id: id,
            kind: .arrow(start: start, end: end, color: color, width: width, outlineColor: outlineColor, outlineWidth: outlineWidth),
            rotation: rotation
        )
    }

    public static func rectangle(
        id: UUID = UUID(),
        rect: CGRect,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        isFilled: Bool = false,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        AnnotationItem(
            id: id,
            kind: .rectangle(
                rect: rect,
                color: color,
                width: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth,
                isFilled: isFilled
            ),
            rotation: rotation
        )
    }

    public static func ellipse(
        id: UUID = UUID(),
        rect: CGRect,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        isFilled: Bool = false,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        AnnotationItem(
            id: id,
            kind: .ellipse(
                rect: rect,
                color: color,
                width: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth,
                isFilled: isFilled
            ),
            rotation: rotation
        )
    }

    public static func mosaic(
        id: UUID = UUID(),
        points: [CGPoint],
        width: AnnotationStrokeWidth,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        AnnotationItem(id: id, kind: .mosaic(points: points, width: width), rotation: rotation)
    }

    public static func text(
        id: UUID = UUID(),
        origin: CGPoint,
        content: String,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        AnnotationItem(
            id: id,
            kind: .text(origin: origin, content: content, color: color, width: width, outlineColor: outlineColor, outlineWidth: outlineWidth),
            rotation: rotation
        )
    }

    public static func counter(
        id: UUID = UUID(),
        center: CGPoint,
        number: Int,
        tailPoint: CGPoint? = nil,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        rotation: CGFloat = 0
    ) -> AnnotationItem {
        let clampedNumber = min(max(number, 1), 99)
        return AnnotationItem(
            id: id,
            kind: .counter(
                center: center,
                number: clampedNumber,
                tailPoint: tailPoint,
                color: color,
                width: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            ),
            rotation: rotation
        )
    }

    public static let minMagnifierSourceSide: CGFloat = 16.0
    public static let defaultMagnifierSourceSize: CGFloat = 64.0
    public static let minMagnifierZoom: CGFloat = 1.2
    public static let maxMagnifierZoom: CGFloat = 6.0
    public static let defaultMagnifierZoom: CGFloat = 2.2
    public static let defaultMagnifierCornerRatio: CGFloat = 0.28

    public static func magnifier(
        id: UUID = UUID(),
        sourceRect: CGRect,
        lensCenter: CGPoint,
        zoom: CGFloat = defaultMagnifierZoom,
        cornerRatio: CGFloat = defaultMagnifierCornerRatio,
        color: AnnotationColor,
        width: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default
    ) -> AnnotationItem {
        let std = sourceRect.standardized
        let clampedRect = CGRect(
            x: std.minX,
            y: std.minY,
            width: max(std.width, minMagnifierSourceSide),
            height: max(std.height, minMagnifierSourceSide)
        )
        let clampedZoom = (min(max(zoom, minMagnifierZoom), maxMagnifierZoom) * 10.0).rounded() / 10.0
        let clampedCorner = (min(max(cornerRatio, 0.0), 1.0) * 100.0).rounded() / 100.0
        return AnnotationItem(
            id: id,
            kind: .magnifier(
                sourceRect: clampedRect,
                lensCenter: lensCenter,
                zoom: clampedZoom,
                cornerRatio: clampedCorner,
                color: color,
                width: width,
                outlineColor: outlineColor,
                outlineWidth: outlineWidth
            ),
            rotation: 0
        )
    }

    public func withRotation(_ newRotation: CGFloat) -> AnnotationItem {
        if isMagnifier { return self }
        var copy = self
        copy.rotation = Self.normalizedAngle(newRotation)
        return copy
    }

    public var isMosaic: Bool {
        if case .mosaic = kind { return true }
        return false
    }

    public var isHighlighter: Bool {
        if case .highlighter = kind { return true }
        return false
    }

    public var isText: Bool {
        if case .text = kind { return true }
        return false
    }

    public var isCounter: Bool {
        if case .counter = kind { return true }
        return false
    }

    public var isMagnifier: Bool {
        if case .magnifier = kind { return true }
        return false
    }

    public var counterNumber: Int? {
        if case .counter(_, let num, _, _, _, _, _) = kind { return num }
        return nil
    }

    public var magnifierZoom: CGFloat? {
        if case .magnifier(_, _, let zoom, _, _, _, _, _) = kind { return zoom }
        return nil
    }

    public var magnifierCornerRatio: CGFloat? {
        if case .magnifier(_, _, _, let ratio, _, _, _, _) = kind { return ratio }
        return nil
    }

    public var magnifierSourceRect: CGRect? {
        if case .magnifier(let src, _, _, _, _, _, _, _) = kind { return src }
        return nil
    }

    public var magnifierLensRect: CGRect? {
        guard case .magnifier(let src, let lensCenter, let zoom, let ratio, _, _, _, _) = kind else { return nil }
        return AnnotationPathBuilder.magnifierLayout(sourceRect: src, lensCenter: lensCenter, zoom: zoom, cornerRatio: ratio).lensRect
    }

    public var supportsFillToggle: Bool {
        switch kind {
        case .rectangle, .ellipse: return true
        default: return false
        }
    }

    public var isFilledShape: Bool {
        switch kind {
        case .rectangle(_, _, _, _, _, let filled), .ellipse(_, _, _, _, _, let filled):
            return filled
        default:
            return false
        }
    }

    public func withFilled(_ filled: Bool) -> AnnotationItem? {
        var copy = self
        switch kind {
        case .rectangle(let rect, let c, let w, let o, let ow, _):
            copy.kind = .rectangle(rect: rect, color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)
            return copy
        case .ellipse(let rect, let c, let w, let o, let ow, _):
            copy.kind = .ellipse(rect: rect, color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)
            return copy
        default:
            return nil
        }
    }

    public var color: AnnotationColor? {
        switch kind {
        case .brush(_, let c, _, _, _), .highlighter(_, let c, _, _), .arrow(_, _, let c, _, _, _),
             .rectangle(_, let c, _, _, _, _), .ellipse(_, let c, _, _, _, _), .text(_, _, let c, _, _, _),
             .counter(_, _, _, let c, _, _, _), .magnifier(_, _, _, _, let c, _, _, _):
            return c
        case .mosaic:
            return nil
        }
    }

    public var highlighterOpacity: AnnotationHighlighterOpacity? {
        if case .highlighter(_, _, _, let opacity) = kind { return opacity }
        return nil
    }

    public func withHighlighterOpacity(_ newOpacity: AnnotationHighlighterOpacity) -> AnnotationItem? {
        guard case .highlighter(let points, let c, let w, _) = kind else { return nil }
        var copy = self
        copy.kind = .highlighter(points: points, color: c, width: w, opacity: newOpacity)
        return copy
    }

    public func withMagnifierZoom(_ newZoom: CGFloat) -> AnnotationItem? {
        guard case .magnifier(let src, let lens, _, let ratio, let c, let w, let o, let ow) = kind else { return nil }
        let clamped = (min(max(newZoom, Self.minMagnifierZoom), Self.maxMagnifierZoom) * 10.0).rounded() / 10.0
        var copy = self
        copy.kind = .magnifier(
            sourceRect: src,
            lensCenter: lens,
            zoom: clamped,
            cornerRatio: ratio,
            color: c,
            width: w,
            outlineColor: o,
            outlineWidth: ow
        )
        return copy
    }

    public func withMagnifierCornerRatio(_ newRatio: CGFloat) -> AnnotationItem? {
        guard case .magnifier(let src, let lens, let zoom, _, let c, let w, let o, let ow) = kind else { return nil }
        let clamped = (min(max(newRatio, 0.0), 1.0) * 100.0).rounded() / 100.0
        var copy = self
        copy.kind = .magnifier(
            sourceRect: src,
            lensCenter: lens,
            zoom: zoom,
            cornerRatio: clamped,
            color: c,
            width: w,
            outlineColor: o,
            outlineWidth: ow
        )
        return copy
    }

    public func translatedMagnifierLensOnly(dx: CGFloat, dy: CGFloat) -> AnnotationItem {
        guard case .magnifier(let src, let lens, let zoom, let ratio, let c, let w, let o, let ow) = kind else {
            return translated(dx: dx, dy: dy)
        }
        var copy = self
        copy.kind = .magnifier(
            sourceRect: src,
            lensCenter: CGPoint(x: lens.x + dx, y: lens.y + dy),
            zoom: zoom,
            cornerRatio: ratio,
            color: c,
            width: w,
            outlineColor: o,
            outlineWidth: ow
        )
        return copy
    }

    public func translatedMagnifierSourceOnly(dx: CGFloat, dy: CGFloat) -> AnnotationItem {
        guard case .magnifier(let src, let lens, let zoom, let ratio, let c, let w, let o, let ow) = kind else {
            return translated(dx: dx, dy: dy)
        }
        var copy = self
        copy.kind = .magnifier(
            sourceRect: src.offsetBy(dx: dx, dy: dy),
            lensCenter: lens,
            zoom: zoom,
            cornerRatio: ratio,
            color: c,
            width: w,
            outlineColor: o,
            outlineWidth: ow
        )
        return copy
    }

    public var outlineColor: AnnotationColor? {
        switch kind {
        case .brush(_, _, _, let o, _), .arrow(_, _, _, _, let o, _), .rectangle(_, _, _, let o, _, _),
             .ellipse(_, _, _, let o, _, _), .text(_, _, _, _, let o, _), .counter(_, _, _, _, _, let o, _),
             .magnifier(_, _, _, _, _, _, let o, _):
            return o
        case .mosaic, .highlighter:
            return nil
        }
    }

    public var outlineWidth: AnnotationOutlineWidth {
        switch kind {
        case .brush(_, _, _, _, let ow), .arrow(_, _, _, _, _, let ow), .rectangle(_, _, _, _, let ow, _),
             .ellipse(_, _, _, _, let ow, _), .text(_, _, _, _, _, let ow), .counter(_, _, _, _, _, _, let ow),
             .magnifier(_, _, _, _, _, _, _, let ow):
            return ow
        case .mosaic, .highlighter:
            return .default
        }
    }

    public var strokeWidth: AnnotationStrokeWidth {
        switch kind {
        case .brush(_, _, let w, _, _), .highlighter(_, _, let w, _), .arrow(_, _, _, let w, _, _),
             .rectangle(_, _, let w, _, _, _), .ellipse(_, _, let w, _, _, _), .mosaic(_, let w),
             .text(_, _, _, let w, _, _), .counter(_, _, _, _, let w, _, _), .magnifier(_, _, _, _, _, let w, _, _):
            return w
        }
    }

    public func withCounterNumber(_ newNumber: Int) -> AnnotationItem? {
        guard case .counter(let center, _, let tail, let c, let w, let o, let ow) = kind else {
            return nil
        }
        let clamped = min(max(newNumber, 1), 99)
        var copy = self
        copy.kind = .counter(center: center, number: clamped, tailPoint: tail, color: c, width: w, outlineColor: o, outlineWidth: ow)
        return copy
    }

    public func translated(dx: CGFloat, dy: CGFloat) -> AnnotationItem {
        guard dx != 0 || dy != 0 else { return self }
        var copy = self
        switch kind {
        case .brush(let samples, let c, let w, let o, let ow):
            copy.kind = .brush(
                samples: samples.map { $0.translated(dx: dx, dy: dy) },
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow
            )
        case .highlighter(let points, let c, let w, let opacity):
            copy.kind = .highlighter(points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }, color: c, width: w, opacity: opacity)
        case .arrow(let start, let end, let c, let w, let o, let ow):
            copy.kind = .arrow(
                start: CGPoint(x: start.x + dx, y: start.y + dy),
                end: CGPoint(x: end.x + dx, y: end.y + dy),
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow
            )
        case .rectangle(let rect, let c, let w, let o, let ow, let filled):
            copy.kind = .rectangle(rect: rect.offsetBy(dx: dx, dy: dy), color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)
        case .ellipse(let rect, let c, let w, let o, let ow, let filled):
            copy.kind = .ellipse(rect: rect.offsetBy(dx: dx, dy: dy), color: c, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)
        case .mosaic(let points, let w):
            copy.kind = .mosaic(points: points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }, width: w)
        case .text(let origin, let content, let c, let w, let o, let ow):
            copy.kind = .text(
                origin: CGPoint(x: origin.x + dx, y: origin.y + dy),
                content: content,
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow
            )
        case .counter(let center, let num, let tail, let c, let w, let o, let ow):
            let shiftedTail = tail.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            copy.kind = .counter(
                center: CGPoint(x: center.x + dx, y: center.y + dy),
                number: num,
                tailPoint: shiftedTail,
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow
            )
        case .magnifier(let src, let lens, let zoom, let ratio, let c, let w, let o, let ow):
            copy.kind = .magnifier(
                sourceRect: src.offsetBy(dx: dx, dy: dy),
                lensCenter: CGPoint(x: lens.x + dx, y: lens.y + dy),
                zoom: zoom,
                cornerRatio: ratio,
                color: c,
                width: w,
                outlineColor: o,
                outlineWidth: ow
            )
        }
        return copy
    }

    public func withColor(_ newColor: AnnotationColor) -> AnnotationItem? {
        var copy = self
        switch kind {
        case .brush(let samples, _, let w, let o, let ow):
            copy.kind = .brush(samples: samples, color: newColor, width: w, outlineColor: o, outlineWidth: ow)
        case .highlighter(let points, _, let w, let opacity):
            copy.kind = .highlighter(points: points, color: newColor, width: w, opacity: opacity)
        case .arrow(let start, let end, _, let w, let o, let ow):
            copy.kind = .arrow(start: start, end: end, color: newColor, width: w, outlineColor: o, outlineWidth: ow)
        case .rectangle(let rect, _, let w, let o, let ow, let filled):
            copy.kind = .rectangle(rect: rect, color: newColor, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)
        case .ellipse(let rect, _, let w, let o, let ow, let filled):
            copy.kind = .ellipse(rect: rect, color: newColor, width: w, outlineColor: o, outlineWidth: ow, isFilled: filled)
        case .text(let origin, let content, _, let w, let o, let ow):
            copy.kind = .text(origin: origin, content: content, color: newColor, width: w, outlineColor: o, outlineWidth: ow)
        case .counter(let center, let num, let tail, _, let w, let o, let ow):
            copy.kind = .counter(center: center, number: num, tailPoint: tail, color: newColor, width: w, outlineColor: o, outlineWidth: ow)
        case .magnifier(let src, let lens, let zoom, let ratio, _, let w, let o, let ow):
            copy.kind = .magnifier(sourceRect: src, lensCenter: lens, zoom: zoom, cornerRatio: ratio, color: newColor, width: w, outlineColor: o, outlineWidth: ow)
        case .mosaic:
            return nil
        }
        return copy
    }

    public func withOutlineColor(_ newOutline: AnnotationColor?) -> AnnotationItem? {
        var copy = self
        switch kind {
        case .brush(let samples, let c, let w, _, let ow):
            copy.kind = .brush(samples: samples, color: c, width: w, outlineColor: newOutline, outlineWidth: ow)
        case .arrow(let start, let end, let c, let w, _, let ow):
            copy.kind = .arrow(start: start, end: end, color: c, width: w, outlineColor: newOutline, outlineWidth: ow)
        case .rectangle(let rect, let c, let w, _, let ow, let filled):
            copy.kind = .rectangle(rect: rect, color: c, width: w, outlineColor: newOutline, outlineWidth: ow, isFilled: filled)
        case .ellipse(let rect, let c, let w, _, let ow, let filled):
            copy.kind = .ellipse(rect: rect, color: c, width: w, outlineColor: newOutline, outlineWidth: ow, isFilled: filled)
        case .text(let origin, let content, let c, let w, _, let ow):
            copy.kind = .text(origin: origin, content: content, color: c, width: w, outlineColor: newOutline, outlineWidth: ow)
        case .counter(let center, let num, let tail, let c, let w, _, let ow):
            copy.kind = .counter(center: center, number: num, tailPoint: tail, color: c, width: w, outlineColor: newOutline, outlineWidth: ow)
        case .magnifier(let src, let lens, let zoom, let ratio, let c, let w, _, let ow):
            copy.kind = .magnifier(sourceRect: src, lensCenter: lens, zoom: zoom, cornerRatio: ratio, color: c, width: w, outlineColor: newOutline, outlineWidth: ow)
        case .mosaic, .highlighter:
            return nil
        }
        return copy
    }

    public func withOutlineWidth(_ newOutlineWidth: AnnotationOutlineWidth) -> AnnotationItem? {
        var copy = self
        switch kind {
        case .brush(let samples, let c, let w, let o, _):
            copy.kind = .brush(samples: samples, color: c, width: w, outlineColor: o, outlineWidth: newOutlineWidth)
        case .arrow(let start, let end, let c, let w, let o, _):
            copy.kind = .arrow(start: start, end: end, color: c, width: w, outlineColor: o, outlineWidth: newOutlineWidth)
        case .rectangle(let rect, let c, let w, let o, _, let filled):
            copy.kind = .rectangle(rect: rect, color: c, width: w, outlineColor: o, outlineWidth: newOutlineWidth, isFilled: filled)
        case .ellipse(let rect, let c, let w, let o, _, let filled):
            copy.kind = .ellipse(rect: rect, color: c, width: w, outlineColor: o, outlineWidth: newOutlineWidth, isFilled: filled)
        case .text(let origin, let content, let c, let w, let o, _):
            copy.kind = .text(origin: origin, content: content, color: c, width: w, outlineColor: o, outlineWidth: newOutlineWidth)
        case .counter(let center, let num, let tail, let c, let w, let o, _):
            copy.kind = .counter(center: center, number: num, tailPoint: tail, color: c, width: w, outlineColor: o, outlineWidth: newOutlineWidth)
        case .magnifier(let src, let lens, let zoom, let ratio, let c, let w, let o, _):
            copy.kind = .magnifier(sourceRect: src, lensCenter: lens, zoom: zoom, cornerRatio: ratio, color: c, width: w, outlineColor: o, outlineWidth: newOutlineWidth)
        case .mosaic, .highlighter:
            return nil
        }
        return copy
    }

    public func withStrokeWidth(_ newWidth: AnnotationStrokeWidth) -> AnnotationItem {
        var copy = self
        switch kind {
        case .brush(let samples, let c, let oldWidth, let o, let ow):
            let ratio = newWidth.strokePoints / max(oldWidth.strokePoints, 0.5)
            let scaledOutline = (o != nil) ? ow.scaled(by: ratio) : ow
            copy.kind = .brush(samples: samples, color: c, width: newWidth, outlineColor: o, outlineWidth: scaledOutline)
        case .highlighter(let points, let c, _, let opacity):
            copy.kind = .highlighter(points: points, color: c, width: newWidth, opacity: opacity)
        case .arrow(let start, let end, let c, let oldWidth, let o, let ow):
            let ratio = newWidth.strokePoints / max(oldWidth.strokePoints, 0.5)
            let scaledOutline = (o != nil) ? ow.scaled(by: ratio) : ow
            copy.kind = .arrow(start: start, end: end, color: c, width: newWidth, outlineColor: o, outlineWidth: scaledOutline)
        case .rectangle(let rect, let c, let oldWidth, let o, let ow, let filled):
            let ratio = newWidth.strokePoints / max(oldWidth.strokePoints, 0.5)
            let scaledOutline = (o != nil) ? ow.scaled(by: ratio) : ow
            copy.kind = .rectangle(rect: rect, color: c, width: newWidth, outlineColor: o, outlineWidth: scaledOutline, isFilled: filled)
        case .ellipse(let rect, let c, let oldWidth, let o, let ow, let filled):
            let ratio = newWidth.strokePoints / max(oldWidth.strokePoints, 0.5)
            let scaledOutline = (o != nil) ? ow.scaled(by: ratio) : ow
            copy.kind = .ellipse(rect: rect, color: c, width: newWidth, outlineColor: o, outlineWidth: scaledOutline, isFilled: filled)
        case .mosaic(let points, _):
            copy.kind = .mosaic(points: points, width: newWidth)
        case .text(let origin, let content, let c, let oldWidth, let o, let ow):
            // 缩放文字字号时锁定几何中心（rotationPivot）并同比缩放外描边厚度，缩小后字内空隙依然清晰透亮
            let oldFontSize = oldWidth.fontSizePoints
            let newFontSize = newWidth.fontSizePoints
            let oldSize = AnnotationHitTester.measureTextSize(content: content, color: c, fontSize: oldFontSize)
            let newSize = AnnotationHitTester.measureTextSize(content: content, color: c, fontSize: newFontSize)
            let centeredOrigin = CGPoint(
                x: origin.x + (oldSize.width - newSize.width) * 0.5,
                y: origin.y + (newSize.height - oldSize.height) * 0.5
            )
            let fontRatio = newFontSize / max(oldFontSize, 1.0)
            let scaledOutline = (o != nil) ? ow.scaled(by: fontRatio) : ow
            copy.kind = .text(
                origin: centeredOrigin,
                content: content,
                color: c,
                width: newWidth,
                outlineColor: o,
                outlineWidth: scaledOutline
            )
        case .counter(let center, let num, let tail, let c, let oldWidth, let o, let ow):
            let diameterRatio = newWidth.counterDiameterPoints / max(oldWidth.counterDiameterPoints, 1.0)
            let scaledOutline = (o != nil) ? ow.scaled(by: diameterRatio) : ow
            copy.kind = .counter(
                center: center,
                number: num,
                tailPoint: tail,
                color: c,
                width: newWidth,
                outlineColor: o,
                outlineWidth: scaledOutline
            )
        case .magnifier(let src, let lens, let zoom, let ratio, let c, let oldWidth, let o, let ow):
            let borderRatio = newWidth.magnifierBorderPoints / max(oldWidth.magnifierBorderPoints, 0.5)
            let scaledOutline = (o != nil) ? ow.scaled(by: borderRatio) : ow
            copy.kind = .magnifier(
                sourceRect: src,
                lensCenter: lens,
                zoom: zoom,
                cornerRatio: ratio,
                color: c,
                width: newWidth,
                outlineColor: o,
                outlineWidth: scaledOutline
            )
        }
        return copy
    }
}

/// 同步给二级液态玻璃批注栏的轻量状态快照。
public struct AnnotationToolbarState: Sendable, Equatable {
    public let isEnabled: Bool
    public let activeTool: AnnotationTool
    public let color: AnnotationColor
    public let outlineColor: AnnotationColor?
    public let outlineWidth: AnnotationOutlineWidth
    public let highlighterOpacity: AnnotationHighlighterOpacity
    public let strokeWidth: AnnotationStrokeWidth
    public let canUndo: Bool
    public let canRedo: Bool
    public let isColorPickerOpen: Bool
    public let isOutlinePopoverOpen: Bool
    public let isOpacityPopoverOpen: Bool
    public let hasSelectedItem: Bool
    public let colorControlsEnabled: Bool
    public let outlineControlsEnabled: Bool
    public let opacityControlsEnabled: Bool

    public init(
        isEnabled: Bool = false,
        activeTool: AnnotationTool = .brush,
        color: AnnotationColor = .red,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        highlighterOpacity: AnnotationHighlighterOpacity = .default,
        strokeWidth: AnnotationStrokeWidth = .medium,
        canUndo: Bool = false,
        canRedo: Bool = false,
        isColorPickerOpen: Bool = false,
        isOutlinePopoverOpen: Bool = false,
        isOpacityPopoverOpen: Bool = false,
        hasSelectedItem: Bool = false,
        colorControlsEnabled: Bool? = nil,
        outlineControlsEnabled: Bool? = nil,
        opacityControlsEnabled: Bool? = nil
    ) {
        self.isEnabled = isEnabled
        self.activeTool = activeTool
        self.color = color
        self.outlineColor = outlineColor
        self.outlineWidth = outlineWidth
        self.highlighterOpacity = highlighterOpacity
        self.strokeWidth = strokeWidth
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.isColorPickerOpen = isColorPickerOpen
        self.isOutlinePopoverOpen = isOutlinePopoverOpen
        self.isOpacityPopoverOpen = isOpacityPopoverOpen
        self.hasSelectedItem = hasSelectedItem
        let resolvedColor = colorControlsEnabled ?? activeTool.usesColor
        self.colorControlsEnabled = resolvedColor
        self.outlineControlsEnabled = outlineControlsEnabled ?? (resolvedColor && activeTool.usesOutline)
        self.opacityControlsEnabled = opacityControlsEnabled ?? (activeTool == .highlighter)
    }
}
