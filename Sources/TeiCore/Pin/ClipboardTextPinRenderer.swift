import AppKit
import CoreGraphics
import Foundation

/// 剪贴板纯文本透明高分渲染器：
/// - 零背景、零底色、零外框，仅渲染透明底上的高对比纯文字（白字配极细暗描边与柔和文字投影，
///   在纯黑 IDE 与纯白网页上均清晰通透），无缝复用 `PinPanel` 拖拽、滚轮缩放、半透与无损复制原文；
/// - 自动识别代码片段（切 `SF Mono` 等宽字体）与 `#RRGGBB` 十六进制色值（左侧附圆角色点）。
@MainActor
public enum ClipboardTextPinRenderer {
    public struct RenderedCard: Sendable {
        public let image: CGImage
        public let logicalSize: CGSize
    }

    private static let minWidth: CGFloat = 32
    private static let maxWidth: CGFloat = 560
    private static let minHeight: CGFloat = 28
    private static let maxHeight: CGFloat = 620
    /// 仅用于容纳细描边与文字投影防边沿裁切的纯透明留白（alpha = 0）
    private static let transparentEdgePadding: CGFloat = 8
    private static let swatchSize: CGFloat = 16
    private static let swatchGap: CGFloat = 8

    public static func render(
        text: String,
        scaleFactor: CGFloat = 2.0
    ) -> RenderedCard? {
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .newlines)
        guard !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let hexColor = parseHexColor(cleaned.trimmingCharacters(in: .whitespacesAndNewlines))
        let isCode = (hexColor == nil) && isCodeLike(cleaned)
        let font: NSFont = isCode
            ? NSFont.monospacedSystemFont(ofSize: 14.5, weight: .medium)
            : (hexColor != nil
                ? NSFont.monospacedSystemFont(ofSize: 16, weight: .semibold)
                : NSFont.systemFont(ofSize: 16, weight: .medium))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = isCode ? 3.5 : 4.5

        let fillAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ]
        let fillAttributed = NSAttributedString(string: cleaned, attributes: fillAttrs)

        // 垫底描边 + 轻投影层：先画在白字背后，既保细笔画中文不被吞色，又确保纯白背景下同样清晰可读
        let outlineShadow = NSShadow()
        outlineShadow.shadowColor = NSColor.black.withAlphaComponent(0.65)
        outlineShadow.shadowOffset = NSSize(width: 0, height: -1)
        outlineShadow.shadowBlurRadius = 3.0

        let outlineAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.clear,
            .strokeColor: NSColor.black.withAlphaComponent(0.78),
            .strokeWidth: 7.5,
            .paragraphStyle: paragraph,
            .shadow: outlineShadow,
        ]
        let outlineAttributed = NSAttributedString(string: cleaned, attributes: outlineAttrs)

        let swatchLead: CGFloat = (hexColor != nil) ? (swatchSize + swatchGap) : 0
        let maxTextWidth = maxWidth - transparentEdgePadding * 2 - swatchLead
        let maxTextHeight = maxHeight - transparentEdgePadding * 2

        let measured = measureText(fillAttributed, maxWidth: maxTextWidth, maxHeight: maxTextHeight)
        let logicalW = ceil(min(max(measured.width + transparentEdgePadding * 2 + swatchLead, minWidth), maxWidth))
        let logicalH = ceil(min(max(measured.height + transparentEdgePadding * 2, minHeight), maxHeight))
        let logicalSize = CGSize(width: logicalW, height: logicalH)

        // 至少 2× 超采样，确保滚轮放大或 1x 外接屏上依然刀锋锐利
        let renderScale = max(2.0, min(scaleFactor, 3.0))
        let pixelW = max(2, Int((logicalW * renderScale).rounded()))
        let pixelH = max(2, Int((logicalH * renderScale).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // 画布完全透明（零底色、零背景、零边框）
        ctx.clear(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)
        ctx.scaleBy(x: renderScale, y: renderScale)

        // 使用翻转坐标系与 AppKit 文本排版对齐
        ctx.saveGState()
        ctx.translateBy(x: 0, y: logicalH)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setLineJoin(.round)

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        let textDrawHeight = min(measured.height, maxTextHeight)
        let textTopY = max(transparentEdgePadding, (logicalH - textDrawHeight) / 2)

        if let hexColor {
            let swatchY = (logicalH - swatchSize) / 2
            let swatchRect = CGRect(x: transparentEdgePadding, y: swatchY, width: swatchSize, height: swatchSize)
            let swatchPath = NSBezierPath(roundedRect: swatchRect, xRadius: 5, yRadius: 5)
            hexColor.setFill()
            swatchPath.fill()
            NSColor.black.withAlphaComponent(0.45).setStroke()
            swatchPath.lineWidth = 1.0
            swatchPath.stroke()
        }

        let drawRect = CGRect(
            x: transparentEdgePadding + swatchLead,
            y: textTopY,
            width: logicalW - transparentEdgePadding * 2 - swatchLead,
            height: maxTextHeight
        )
        let drawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
        // 先垫底绘制柔和暗描边与文字阴影，再叠绘纯白正文（双层分离，绝不吞噬细笔画）
        outlineAttributed.draw(with: drawRect, options: drawingOptions)
        fillAttributed.draw(with: drawRect, options: drawingOptions)

        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()

        guard let cgImage = ctx.makeImage() else { return nil }
        return RenderedCard(image: cgImage, logicalSize: logicalSize)
    }

    /// 识别纯 `#RGB` / `#RRGGBB` / `#RRGGBBAA` 十六进制色值字符串，渲染色卡徽标。
    public static func parseHexColor(_ raw: String) -> NSColor? {
        guard raw.hasPrefix("#") else { return nil }
        let hex = String(raw.dropFirst())
        guard hex.count == 3 || hex.count == 6 || hex.count == 8,
              hex.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }

        let expanded: String
        if hex.count == 3 {
            expanded = hex.map { "\($0)\($0)" }.joined() + "FF"
        } else if hex.count == 6 {
            expanded = hex + "FF"
        } else {
            expanded = hex
        }
        guard let value = UInt32(expanded, radix: 16) else { return nil }
        let r = CGFloat((value >> 24) & 0xFF) / 255.0
        let g = CGFloat((value >> 16) & 0xFF) / 255.0
        let b = CGFloat((value >> 8) & 0xFF) / 255.0
        let a = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public static func isCodeLike(_ text: String) -> Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count >= 2 {
            let indented = lines.filter { $0.hasPrefix("  ") || $0.hasPrefix("\t") }.count
            if indented >= 2 { return true }
        }
        let codeTokens = ["func ", "let ", "var ", "const ", "import ", "def ", "class ", "return ", "=>", "{\n", "}\n", "SELECT ", "http://", "https://"]
        let hitCount = codeTokens.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
        return hitCount >= 2 || (text.hasPrefix("{") && text.hasSuffix("}")) || (text.hasPrefix("[") && text.hasSuffix("]"))
    }

    private static func measureText(
        _ attributed: NSAttributedString,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> CGSize {
        let storage = NSTextStorage(attributedString: attributed)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: maxWidth, height: maxHeight))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        let used = layoutManager.usedRect(for: container)
        return CGSize(
            width: ceil(min(used.width, maxWidth)),
            height: ceil(min(used.height, maxHeight))
        )
    }
}
