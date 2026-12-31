import AppKit

/// 长截屏侧边液态玻璃实时预览面板：展示当前拼接像素尺寸、实时提示与底部跟随的缩略图长条。
@MainActor
public final class ScrollPreviewPanel: NSPanel {
    private static let panelWidth: CGFloat = 176
    private static let gapFromRegion: CGFloat = 14
    private static let screenMargin: CGFloat = 12
    private static let shadowPadding: CGFloat = 20

    private let sizeLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let previewImageView = NSImageView()
    private let previewDocView = FlippedDocumentView()

    public init(captureRectInScreen: CGRect, screenFrame: CGRect) {
        let visibleRect = Self.computeFrame(
            captureRect: captureRectInScreen,
            screenFrame: screenFrame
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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)

        buildContent(visibleSize: visibleRect.size, panelSize: panelRect.size)
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func update(
        pixelWidth: Int,
        pixelHeight: Int,
        previewImage: CGImage?,
        hint: String,
        isWarning: Bool = false
    ) {
        sizeLabel.stringValue = "\(pixelWidth) × \(pixelHeight) px"
        hintLabel.stringValue = hint
        hintLabel.textColor = isWarning
            ? NSColor(srgbRed: 1.0, green: 0.78, blue: 0.34, alpha: 0.96)
            : LiquidGlassPalette.secondaryForeground

        if let previewImage {
            updatePreviewBitmap(previewImage)
        }
    }

    private func buildContent(visibleSize: CGSize, panelSize: CGSize) {
        let host = NSView(frame: CGRect(origin: .zero, size: visibleSize))
        host.wantsLayer = true
        host.appearance = NSAppearance(named: .darkAqua)

        sizeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        sizeLabel.textColor = LiquidGlassPalette.primaryForeground
        sizeLabel.alignment = .center
        sizeLabel.lineBreakMode = .byTruncatingTail
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        hintLabel.textColor = LiquidGlassPalette.secondaryForeground
        hintLabel.alignment = .center
        hintLabel.maximumNumberOfLines = 2
        hintLabel.lineBreakMode = .byWordWrapping
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        let previewContainer = NSView()
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = 10
        previewContainer.layer?.masksToBounds = true
        previewContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.28).cgColor
        previewContainer.layer?.borderWidth = 0.75
        previewContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.imageAlignment = .alignTop
        previewDocView.addSubview(previewImageView)
        scrollView.documentView = previewDocView

        previewContainer.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
        ])

        host.addSubview(sizeLabel)
        host.addSubview(hintLabel)
        host.addSubview(previewContainer)

        NSLayoutConstraint.activate([
            sizeLabel.topAnchor.constraint(equalTo: host.topAnchor, constant: 10),
            sizeLabel.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 10),
            sizeLabel.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -10),

            hintLabel.topAnchor.constraint(equalTo: sizeLabel.bottomAnchor, constant: 3),
            hintLabel.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 10),
            hintLabel.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -10),

            previewContainer.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 8),
            previewContainer.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 10),
            previewContainer.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -10),
            previewContainer.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -10),
        ])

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

    private func updatePreviewBitmap(_ cgImage: CGImage) {
        let contentW = max(60, scrollView.contentSize.width)
        let aspect = CGFloat(cgImage.height) / CGFloat(max(1, cgImage.width))
        let displayH = max(1, (contentW * aspect).rounded())

        previewDocView.frame = CGRect(x: 0, y: 0, width: contentW, height: displayH)
        previewImageView.frame = previewDocView.bounds
        previewImageView.image = NSImage(cgImage: cgImage, size: NSSize(width: contentW, height: displayH))

        // 自动滚动到最新拼接的底部区域，便于实时核对拼接流畅度
        let visibleH = scrollView.contentView.bounds.height
        if displayH > visibleH {
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: displayH - visibleH))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private static func computeFrame(captureRect: CGRect, screenFrame: CGRect) -> CGRect {
        let width = panelWidth
        let maxHeight = max(220, min(520, screenFrame.height - 96))
        let height = min(max(captureRect.height, 240), maxHeight)

        let rightX = captureRect.maxX + gapFromRegion
        let leftX = captureRect.minX - gapFromRegion - width

        let x: CGFloat
        if rightX + width <= screenFrame.maxX - screenMargin {
            x = rightX
        } else if leftX >= screenFrame.minX + screenMargin {
            x = leftX
        } else {
            x = screenFrame.maxX - width - screenMargin
        }

        let idealY = captureRect.maxY - height
        let minY = screenFrame.minY + screenMargin
        let maxY = max(minY, screenFrame.maxY - height - screenMargin)
        let y = min(max(idealY, minY), maxY)

        return CGRect(x: round(x), y: round(y), width: width, height: round(height))
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}
