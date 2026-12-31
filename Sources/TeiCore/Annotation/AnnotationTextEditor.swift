import AppKit

/// 选区内的轻量行内文字批注编辑器：
/// - 点击即写，自动随输入内容与中文输入法未上屏拼音（`setMarkedText`）实时自适应宽高；
/// - 实时采用「外描边垫底 + 主色文字覆顶」双层绘制，编辑态与提交/导出态颜色、描边和位置完全所见即所得；
/// - `Return` 确认提交，`Shift+Return` 换行，`Esc` 取消编辑，点击外部自动提交。
@MainActor
public final class AnnotationTextEditor: NSView, NSTextViewDelegate {
    private static let paddingX: CGFloat = 8
    private static let paddingY: CGFloat = 5
    private static let minWidth: CGFloat = 88

    public let anchorTopLeft: CGPoint

    private let maxBounds: CGRect
    private let textView: InlineAnnotationTextView
    private var currentColor: AnnotationColor
    private var currentOutlineColor: AnnotationColor?
    private var currentOutlineWidth: AnnotationOutlineWidth
    private var currentWidth: AnnotationStrokeWidth
    private let onCommit: (_ text: String, _ origin: CGPoint) -> Void
    private let onCancel: () -> Void
    private var hasFinished = false

    public var currentAnnotationColor: AnnotationColor { currentColor }
    public var currentAnnotationOutlineColor: AnnotationColor? { currentOutlineColor }
    public var currentAnnotationOutlineWidth: AnnotationOutlineWidth { currentOutlineWidth }
    public var currentStrokeWidth: AnnotationStrokeWidth { currentWidth }

    public init(
        anchorTopLeft: CGPoint,
        within bounds: CGRect,
        color: AnnotationColor,
        strokeWidth: AnnotationStrokeWidth,
        outlineColor: AnnotationColor? = nil,
        outlineWidth: AnnotationOutlineWidth = .default,
        initialText: String = "",
        onCommit: @escaping (_ text: String, _ origin: CGPoint) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.anchorTopLeft = anchorTopLeft
        self.maxBounds = bounds
        self.currentColor = color
        self.currentOutlineColor = outlineColor
        self.currentOutlineWidth = outlineWidth
        self.currentWidth = strokeWidth
        self.onCommit = onCommit
        self.onCancel = onCancel
        self.textView = InlineAnnotationTextView(frame: .zero)

        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.32).cgColor
        layer?.borderWidth = 1.0
        layer?.borderColor = (outlineColor?.nsColor ?? NSColor.white).withAlphaComponent(0.76).cgColor

        configureTextView()
        if !initialText.isEmpty {
            textView.string = initialText
            applyTextStyle()
            let length = (initialText as NSString).length
            textView.setSelectedRange(NSRange(location: length, length: 0))
        }
        addSubview(textView)
        updateLayoutToFitText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func focus() {
        window?.makeFirstResponder(textView)
    }

    public func updateStyle(
        color: AnnotationColor,
        strokeWidth: AnnotationStrokeWidth,
        outlineColor: AnnotationColor?? = nil,
        outlineWidth: AnnotationOutlineWidth? = nil
    ) {
        currentColor = color
        currentWidth = strokeWidth
        if let outlineColor {
            currentOutlineColor = outlineColor
        }
        if let outlineWidth {
            currentOutlineWidth = outlineWidth
        }
        layer?.borderColor = (currentOutlineColor?.nsColor ?? NSColor.white).withAlphaComponent(0.76).cgColor
        applyTextStyle()
        updateLayoutToFitText()
    }

    public func commitNow() {
        guard !hasFinished else { return }
        hasFinished = true
        let text = textView.string
        // 文字内容实际左上锚点（补偿 textContainerInset 描边留白，保证提交前后 0px 跳动）
        let tcOrigin = textView.textContainerOrigin
        let textOrigin = CGPoint(
            x: frame.minX + textView.frame.minX + tcOrigin.x,
            y: frame.minY + textView.frame.maxY - tcOrigin.y
        )
        onCommit(text, textOrigin)
    }

    public func cancelNow() {
        guard !hasFinished else { return }
        hasFinished = true
        onCancel()
    }

    public func textDidChange(_ notification: Notification) {
        updateLayoutToFitText()
        textView.needsDisplay = true
    }

    private func configureTextView() {
        textView.delegate = self
        textView.drawsBackground = false
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        if #available(macOS 15.2, *) {
            textView.writingToolsBehavior = .none
        }
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = false

        textView.onReturnCommit = { [weak self] in self?.commitNow() }
        textView.onEscapeCancel = { [weak self] in self?.cancelNow() }
        textView.onContentGeometryChanged = { [weak self] in
            self?.updateLayoutToFitText()
            self?.textView.needsDisplay = true
        }
        applyTextStyle()
    }

    private func applyTextStyle() {
        let fontSize = currentWidth.fontSizePoints
        // 编辑态主文字保持 100% 纯主色填充，绝不加 .strokeWidth 吞噬中文细笔画；外描边由 InlineAnnotationTextView 双层垫底绘制
        let attrs = AnnotationCompositor.makeTextAttributes(
            color: currentColor,
            fontSize: fontSize,
            includeShadow: currentOutlineColor == nil
        )
        textView.font = attrs[.font] as? NSFont
        textView.textColor = currentColor.nsColor
        textView.insertionPointColor = currentColor.nsColor
        textView.typingAttributes = attrs

        // 中文/日文输入法未上屏拼音（markedText）显式保留字号、主色与清晰下划线，避免系统默认暗字看不清
        var markedAttrs: [NSAttributedString.Key: Any] = [
            .font: attrs[.font] as Any,
            .foregroundColor: currentColor.nsColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: currentColor.nsColor.withAlphaComponent(0.92),
            .backgroundColor: NSColor.white.withAlphaComponent(0.14),
        ]
        if let shadow = attrs[.shadow] {
            markedAttrs[.shadow] = shadow
        }
        textView.markedTextAttributes = markedAttrs

        textView.outlineColor = currentOutlineColor
        textView.outlineWidth = currentOutlineWidth
        textView.currentStrokeWidth = currentWidth
        if let font = attrs[.font] as? NSFont {
            textView.updateLineMetrics(for: font)
        }

        // 仅更新未处于输入法组合态的字符，避免抹除正在拼写的下划线组合态
        if !textView.string.isEmpty {
            let nsString = textView.string as NSString
            let fullLength = nsString.length
            if textView.hasMarkedText() {
                let marked = textView.markedRange()
                if marked.location > 0 {
                    textView.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: marked.location))
                }
                let tailStart = marked.location + marked.length
                if tailStart < fullLength {
                    textView.textStorage?.setAttributes(attrs, range: NSRange(location: tailStart, length: fullLength - tailStart))
                }
            } else {
                textView.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: fullLength))
            }
        }
        textView.syncOutlineLayoutManager()
        textView.needsDisplay = true
    }

    private func updateLayoutToFitText() {
        let fontSize = currentWidth.fontSizePoints
        let attrs = AnnotationCompositor.makeTextAttributes(
            color: currentColor,
            fontSize: fontSize,
            includeShadow: currentOutlineColor == nil
        )
        let font = (attrs[.font] as? NSFont) ?? NSFont.systemFont(ofSize: fontSize, weight: .semibold)

        // 当启用外描边时给 textContainerInset 留足四边外扩空间，确保双层描边不被 textView.bounds 裁切
        let outlineInset: CGFloat = currentOutlineColor != nil ? ceil(currentOutlineWidth.points) + 1 : 0
        textView.textContainerInset = NSSize(width: outlineInset, height: outlineInset)

        let outerPadX = Self.paddingX
        let outerPadY = Self.paddingY
        let maxTotalW = max(Self.minWidth, maxBounds.width - 12)
        let maxContentW = max(
            Self.minWidth - (outerPadX + outlineInset) * 2,
            maxTotalW - (outerPadX + outlineInset) * 2
        )

        textView.textContainer?.containerSize = NSSize(width: maxContentW, height: 10_000)
        textView.syncOutlineLayoutManager()

        var layoutWidth: CGFloat = 0
        var layoutHeight: CGFloat = 0
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
            let usage = lm.usedRect(for: tc)
            if !textView.string.isEmpty {
                layoutWidth = ceil(usage.width)
            }
            layoutHeight = ceil(usage.height)
        }

        let rawText = textView.string
        let probeText: String
        if rawText.isEmpty {
            probeText = "Hg"
        } else if rawText.hasSuffix("\n") {
            probeText = rawText + "Hg"
        } else {
            probeText = rawText
        }
        let measured = (probeText as NSString).boundingRect(
            with: NSSize(width: maxContentW, height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )

        let fontSingleLineH = ceil(font.ascender - font.descender + font.leading)
        let textW = rawText.isEmpty ? 0 : max(layoutWidth, ceil(measured.width))
        // 右侧预留 14pt 光标与输入法拼音展开余量，避免末尾字母贴边被裁切
        let minContentW = max(24, Self.minWidth - (outerPadX + outlineInset) * 2)
        let contentW = min(maxContentW, max(minContentW, textW + 14))
        let contentH = max(fontSingleLineH, max(layoutHeight, ceil(measured.height)))

        let textViewW = ceil(contentW) + outlineInset * 2
        let textViewH = ceil(contentH) + outlineInset * 2
        let totalW = textViewW + outerPadX * 2
        let totalH = textViewH + outerPadY * 2

        let rawX = anchorTopLeft.x - outerPadX - outlineInset
        let clampedX = min(max(rawX, maxBounds.minX + 4), max(maxBounds.minX + 4, maxBounds.maxX - totalW - 4))
        let topY = min(max(anchorTopLeft.y + outerPadY + outlineInset, maxBounds.minY + totalH + 4), maxBounds.maxY - 4)
        let originY = max(maxBounds.minY + 4, topY - totalH)

        frame = CGRect(x: round(clampedX), y: round(originY), width: ceil(totalW), height: ceil(totalH))
        let centeredY = round((bounds.height - textViewH) / 2.0)
        textView.frame = CGRect(x: outerPadX, y: centeredY, width: textViewW, height: textViewH)
    }
}

/// 轻量行内文本视图：
/// - 采用双 `NSLayoutManager` 共享同一份 `NSTextStorage`：底层镜像 `outlineLayoutManager` 与顶层主 `layoutManager`
///   共享完全一致的字形、PingFang SC 混排基线、折行与输入法未上屏拼音坐标，实现严格 0.0px 零偏移双层描边且绝不触发重绘循环；
/// - 拦截 `setMarkedText` / `unmarkText` / `insertText` 通知外框实时随未上屏拼音自适应扩展。
@MainActor
private final class InlineAnnotationTextView: NSTextView {
    var onReturnCommit: (() -> Void)?
    var onEscapeCancel: (() -> Void)?
    var onContentGeometryChanged: (() -> Void)?

    var outlineColor: AnnotationColor?
    var outlineWidth: AnnotationOutlineWidth = .default
    var currentStrokeWidth: AnnotationStrokeWidth = .medium

    private let mainTypesetter = FixedBaselineTypesetter()
    private let outlineTypesetter = FixedBaselineTypesetter()
    private let outlineLayoutManager = NSLayoutManager()
    private let outlineTextContainer = NSTextContainer(size: NSSize(width: 240, height: 10_000))

    override init(frame frameRect: NSRect) {
        let storage = NSTextStorage()
        let mainLM = NSLayoutManager()
        mainLM.typesetter = mainTypesetter
        let mainTC = NSTextContainer(size: NSSize(width: 240, height: 10_000))
        mainTC.lineFragmentPadding = 0
        mainLM.addTextContainer(mainTC)
        storage.addLayoutManager(mainLM)

        outlineLayoutManager.typesetter = outlineTypesetter
        outlineTextContainer.lineFragmentPadding = 0
        outlineLayoutManager.addTextContainer(outlineTextContainer)
        storage.addLayoutManager(outlineLayoutManager)

        super.init(frame: frameRect, textContainer: mainTC)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLineMetrics(for font: NSFont) {
        let changedMain = mainTypesetter.update(for: font)
        let changedOutline = outlineTypesetter.update(for: font)
        guard changedMain || changedOutline, let ts = textStorage, ts.length > 0 else { return }
        let fullRange = NSRange(location: 0, length: ts.length)
        layoutManager?.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
        outlineLayoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
    }

    func syncOutlineLayoutManager() {
        if let mainSize = textContainer?.containerSize {
            outlineTextContainer.containerSize = mainSize
        }
        guard let ts = textStorage, ts.length > 0 else { return }
        let fullRange = NSRange(location: 0, length: ts.length)

        guard let outlineColor else {
            outlineLayoutManager.removeTemporaryAttribute(.strokeColor, forCharacterRange: fullRange)
            outlineLayoutManager.removeTemporaryAttribute(.strokeWidth, forCharacterRange: fullRange)
            outlineLayoutManager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: fullRange)
            outlineLayoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)
            return
        }

        let fontSize = currentStrokeWidth.fontSizePoints
        let outlineAttrs = AnnotationCompositor.makeTextOutlineAttributes(
            outlineColor: outlineColor,
            fontSize: fontSize,
            outlineWidth: outlineWidth.points
        )
        var tempAttrs: [NSAttributedString.Key: Any] = [
            .underlineStyle: 0,
            .backgroundColor: NSColor.clear,
        ]
        if let strokeColor = outlineAttrs[.strokeColor] {
            tempAttrs[.strokeColor] = strokeColor
        }
        if let strokeWidth = outlineAttrs[.strokeWidth] {
            tempAttrs[.strokeWidth] = strokeWidth
        }
        outlineLayoutManager.setTemporaryAttributes(tempAttrs, forCharacterRange: fullRange)
    }

    override func draw(_ dirtyRect: NSRect) {
        if outlineColor != nil,
           let ts = textStorage,
           ts.length > 0,
           let ctx = NSGraphicsContext.current?.cgContext {
            if let mainSize = textContainer?.containerSize, outlineTextContainer.containerSize != mainSize {
                outlineTextContainer.containerSize = mainSize
            }
            let glyphRange = outlineLayoutManager.glyphRange(for: outlineTextContainer)
            if glyphRange.length > 0 {
                ctx.saveGState()
                ctx.setLineJoin(.round)
                ctx.setLineCap(.round)
                outlineLayoutManager.drawGlyphs(forGlyphRange: glyphRange, at: textContainerOrigin)
                ctx.restoreGState()
            }
        }
        super.draw(dirtyRect)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        syncOutlineLayoutManager()
        onContentGeometryChanged?()
    }

    override func unmarkText() {
        super.unmarkText()
        syncOutlineLayoutManager()
        onContentGeometryChanged?()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        syncOutlineLayoutManager()
        onContentGeometryChanged?()
    }

    override func keyDown(with event: NSEvent) {
        // 输入法正在拼音/日文候选组合态时，交给系统输入法处理 Return / Esc
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }

        switch event.keyCode {
        case 53: // Esc
            onEscapeCancel?()
        case 36, 76: // Return / Enter
            if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                insertNewline(nil)
            } else {
                onReturnCommit?()
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            super.cancelOperation(sender)
            return
        }
        onEscapeCancel?()
    }
}

/// 固定基线与行高的轻量排版器：
/// 解决 macOS `NSLayoutManager` 在纯中文（PingFang SC，行高较矮）与中文+拼音未上屏字母（SF Pro，行高较高）之间
/// 来回切换时引发的 3–5pt 上下跳动（“打字跳舞”），同时令编辑态基线与 `NSAttributedString.draw` 提交态严格 0px 对齐。
private final class FixedBaselineTypesetter: NSATSTypesetter {
    private var fixedLineHeight: CGFloat = 28
    private var fixedBaselineFromTop: CGFloat = 23

    @discardableResult
    func update(for font: NSFont) -> Bool {
        let metricsLM = NSLayoutManager()
        let nextLH = ceil(metricsLM.defaultLineHeight(for: font))
        let nextBO = ceil(metricsLM.defaultBaselineOffset(for: font))
        guard abs(nextLH - fixedLineHeight) > 0.01 || abs(nextBO - fixedBaselineFromTop) > 0.01 else {
            return false
        }
        fixedLineHeight = nextLH
        fixedBaselineFromTop = nextBO
        return true
    }

    override func baselineOffset(in layoutManager: NSLayoutManager, glyphIndex: Int) -> CGFloat {
        max(0, fixedLineHeight - fixedBaselineFromTop)
    }

    override func willSetLineFragmentRect(
        _ lineRect: UnsafeMutablePointer<NSRect>,
        forGlyphRange glyphRange: NSRange,
        usedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>
    ) {
        lineRect.pointee.size.height = fixedLineHeight
        usedRect.pointee.size.height = fixedLineHeight
        baselineOffset.pointee = fixedBaselineFromTop
    }
}
