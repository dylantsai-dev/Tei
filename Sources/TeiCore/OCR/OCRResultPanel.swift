import AppKit
import CoreGraphics

/// 液态玻璃识字结果悬浮浮窗：
/// - 含位置信息版（`accurate`）默认提供「纯文本 / 原图定位」双视图，既可划词编辑也可在原图点击任意文字框单行复制；
/// - 纯文字版（`accurate_basic`）直接展示简洁文本视图；支持一键复制全部与 Esc 快速关闭。
@MainActor
public final class OCRResultPanel: NSPanel, NSTextViewDelegate {
    private static let shadowPadding: CGFloat = 24

    private let sourceImage: CGImage
    private let result: OCRResult
    private let onCopyText: (String) -> Void

    private let textView = NSTextView()
    private let textContainerView = NSView()
    private var overlayContainerView: NSView?
    private let titleLabel = NSTextField(labelWithString: "")
    private let modeButton: LiquidGlassButton?
    private let copyButton: LiquidGlassButton
    private var isShowingOverlay = false

    public init(
        image: CGImage,
        result: OCRResult,
        anchorPoint: CGPoint,
        onCopyText: @escaping (String) -> Void
    ) {
        self.sourceImage = image
        self.result = result
        self.onCopyText = onCopyText
        self.copyButton = LiquidGlassButton(
            symbolName: "doc.on.doc",
            title: L10n.string(.ocrCopyAll),
            toolTip: L10n.string(.ocrCopyAll),
            isPrimary: true,
            height: 28,
            horizontalPadding: 12,
            usesSharedSlider: false,
            target: nil,
            action: #selector(handleCopyAll)
        )
        if result.hasLocations {
            self.modeButton = LiquidGlassButton(
                symbolName: "viewfinder",
                title: L10n.string(.ocrModeOverlay),
                toolTip: L10n.string(.ocrModeOverlayTooltip),
                isPrimary: false,
                height: 28,
                horizontalPadding: 10,
                usesSharedSlider: false,
                target: nil,
                action: #selector(handleToggleMode)
            )
        } else {
            self.modeButton = nil
        }

        let visibleRect = Self.computeFrame(
            near: anchorPoint,
            textLength: result.text.count,
            hasLocations: result.hasLocations
        )
        let panelRect = GlassPanelContainerView.expandedFrame(
            for: visibleRect,
            shadowPadding: Self.shadowPadding
        )
        super.init(
            contentRect: panelRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)

        copyButton.target = self
        modeButton?.target = self
        buildContent(visibleSize: visibleRect.size, panelSize: panelRect.size)
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            closePanel()
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        closePanel()
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closePanel()
            return true
        }
        return false
    }

    private func buildContent(visibleSize: CGSize, panelSize: CGSize) {
        let host = NSView(frame: CGRect(origin: .zero, size: visibleSize))
        host.wantsLayer = true
        host.appearance = NSAppearance(named: .darkAqua)

        titleLabel.stringValue = L10n.string(.ocrResultTitle)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = LiquidGlassPalette.primaryForeground
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let closeButton = LiquidGlassButton(
            symbolName: "xmark",
            title: nil,
            toolTip: L10n.string(.commonCancel),
            isPrimary: false,
            isDestructive: true,
            height: 26,
            usesSharedSlider: false,
            target: self,
            action: #selector(closePanel)
        )

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.heightAnchor.constraint(equalToConstant: 1).isActive = true

        var headerViews: [NSView] = [titleLabel, spacer]
        if let modeButton {
            headerViews.append(modeButton)
        }
        headerViews.append(contentsOf: [copyButton, closeButton])

        let header = NSStackView(views: headerViews)
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        // 纯文本视图
        textContainerView.wantsLayer = true
        textContainerView.layer?.cornerRadius = 11
        textContainerView.layer?.masksToBounds = true
        textContainerView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
        textContainerView.layer?.borderWidth = 0.75
        textContainerView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        textContainerView.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.delegate = self
        textView.string = result.text
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        textView.textColor = LiquidGlassPalette.primaryForeground
        textView.insertionPointColor = LiquidGlassPalette.primaryForeground
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        textContainerView.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: textContainerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: textContainerView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: textContainerView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: textContainerView.bottomAnchor),
        ])

        host.addSubview(header)
        host.addSubview(textContainerView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: host.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),

            textContainerView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            textContainerView.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
            textContainerView.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
            textContainerView.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -12),
        ])

        // 若接口返回了 location 坐标，预置原图定位视图供一键切换
        if result.hasLocations {
            let container = NSView()
            container.wantsLayer = true
            container.layer?.cornerRadius = 11
            container.layer?.masksToBounds = true
            container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
            container.layer?.borderWidth = 0.75
            container.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            container.translatesAutoresizingMaskIntoConstraints = false
            container.isHidden = true

            let overlay = OCRImageOverlayView(
                image: sourceImage,
                lines: result.lines,
                onCopyLine: { [weak self] lineText in
                    self?.onCopyText(lineText)
                }
            )
            overlay.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                overlay.topAnchor.constraint(equalTo: container.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])

            host.addSubview(container)
            NSLayoutConstraint.activate([
                container.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
                container.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
                container.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
                container.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -12),
            ])
            overlayContainerView = container
        }

        let glass = LiquidGlassSurfaceView(
            cornerRadius: 16,
            isCapsule: false,
            style: .regular,
            isInteractive: false
        )
        glass.contentView = host

        let container = GlassPanelContainerView(
            frame: CGRect(origin: .zero, size: panelSize),
            surfaceView: glass,
            shadowPadding: Self.shadowPadding
        )
        container.autoresizingMask = [.width, .height]
        contentView = container
    }

    @objc private func handleToggleMode() {
        guard let overlayContainerView, let modeButton else { return }
        isShowingOverlay.toggle()
        overlayContainerView.isHidden = !isShowingOverlay
        textContainerView.isHidden = isShowingOverlay

        if isShowingOverlay {
            modeButton.updateContent(
                symbolName: "doc.plaintext",
                title: L10n.string(.ocrModeText),
                toolTip: L10n.string(.ocrModeTextTooltip)
            )
        } else {
            modeButton.updateContent(
                symbolName: "viewfinder",
                title: L10n.string(.ocrModeOverlay),
                toolTip: L10n.string(.ocrModeOverlayTooltip)
            )
        }
    }

    @objc private func handleCopyAll() {
        onCopyText(textView.string)
        copyButton.updateContent(
            symbolName: "checkmark",
            title: L10n.string(.ocrCopiedAll),
            toolTip: L10n.string(.ocrCopyAll)
        )
    }

    @objc private func closePanel() {
        orderOut(nil)
        close()
    }

    private static func computeFrame(near anchor: CGPoint, textLength: Int, hasLocations: Bool) -> CGRect {
        let width: CGFloat = hasLocations ? 480 : (textLength > 180 ? 460 : 380)
        let baseH: CGFloat = hasLocations ? 340 : 200
        let height: CGFloat = min(480, max(baseH, CGFloat(150 + (textLength / 28) * 20)))
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let margin: CGFloat = 20
        let x = min(max(anchor.x - width / 2, bounds.minX + margin), max(bounds.minX + margin, bounds.maxX - width - margin))
        let y = min(max(anchor.y - height / 2, bounds.minY + margin), max(bounds.minY + margin, bounds.maxY - height - margin))
        return CGRect(x: round(x), y: round(y), width: width, height: height)
    }
}
