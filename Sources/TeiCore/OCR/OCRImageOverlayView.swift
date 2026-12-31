import AppKit
import CoreGraphics
import QuartzCore

/// 原图交互式文字框视图（适配百度 `accurate` 含位置版）：
/// 静态原图由独立 GPU `CALayer` 承载（零 CPU 重采样），悬停与复制高亮仅局部重绘轻量文字框层。
@MainActor
public final class OCRImageOverlayView: NSView {
    private let image: CGImage
    private let lines: [OCRTextLine]
    private let onCopyLine: (String) -> Void

    private let imageHostView = PassthroughLayerHostView()
    private let imageLayer = CALayer()
    private let boxesView: OCRTextBoxesOverlayView

    private var hoveredIndex: Int?
    private var copiedIndex: Int?
    private var trackingAreaRef: NSTrackingArea?
    private var copiedResetTask: DispatchWorkItem?
    private var lastImageDisplayRect: CGRect = .zero
    private var lastBackingScale: CGFloat = 0

    public init(
        image: CGImage,
        lines: [OCRTextLine],
        onCopyLine: @escaping (String) -> Void
    ) {
        self.image = image
        self.lines = lines
        self.onCopyLine = onCopyLine
        self.boxesView = OCRTextBoxesOverlayView(
            imagePixelSize: CGSize(width: image.width, height: image.height),
            lines: lines
        )
        super.init(frame: .zero)
        wantsLayer = true

        imageHostView.translatesAutoresizingMaskIntoConstraints = false
        boxesView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageHostView)
        addSubview(boxesView)
        NSLayoutConstraint.activate([
            imageHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageHostView.topAnchor.constraint(equalTo: topAnchor),
            imageHostView.bottomAnchor.constraint(equalTo: bottomAnchor),

            boxesView.leadingAnchor.constraint(equalTo: leadingAnchor),
            boxesView.trailingAnchor.constraint(equalTo: trailingAnchor),
            boxesView.topAnchor.constraint(equalTo: topAnchor),
            boxesView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        imageLayer.contents = image
        imageLayer.contentsGravity = .resize
        imageLayer.cornerRadius = 8
        imageLayer.masksToBounds = true
        imageLayer.minificationFilter = .trilinear
        imageLayer.magnificationFilter = .linear
        imageHostView.layer?.addSublayer(imageLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isOpaque: Bool { false }

    public override func layout() {
        super.layout()
        syncImageLayerGeometry()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncImageLayerGeometry()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let next = hitTestLineIndex(at: pt)
        if next != hoveredIndex {
            let previous = hoveredIndex
            hoveredIndex = next
            toolTip = next.map { lines[$0].words }
            let targetCursor: NSCursor = (next != nil) ? .pointingHand : .arrow
            if NSCursor.current != targetCursor {
                targetCursor.set()
            }
            boxesView.updateHighlight(hoveredIndex: hoveredIndex, copiedIndex: copiedIndex, changedIndices: [previous, next])
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if let previous = hoveredIndex {
            hoveredIndex = nil
            toolTip = nil
            if NSCursor.current != .arrow {
                NSCursor.arrow.set()
            }
            boxesView.updateHighlight(hoveredIndex: nil, copiedIndex: copiedIndex, changedIndices: [previous])
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = hitTestLineIndex(at: pt) else { return }
        onCopyLine(lines[idx].words)
        let previousCopied = copiedIndex
        copiedIndex = idx
        boxesView.updateHighlight(hoveredIndex: hoveredIndex, copiedIndex: copiedIndex, changedIndices: [previousCopied, idx])

        copiedResetTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let old = self.copiedIndex
                self.copiedIndex = nil
                self.boxesView.updateHighlight(
                    hoveredIndex: self.hoveredIndex,
                    copiedIndex: nil,
                    changedIndices: [old]
                )
            }
        }
        copiedResetTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: task)
    }

    private func syncImageLayerGeometry() {
        let drawRect = fittedImageRect()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        guard drawRect != lastImageDisplayRect || abs(scale - lastBackingScale) > 0.01 else {
            return
        }
        lastImageDisplayRect = drawRect
        lastBackingScale = scale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = drawRect
        imageLayer.contentsScale = scale
        CATransaction.commit()

        boxesView.updateImageDisplayRect(drawRect)
    }

    private func fittedImageRect() -> CGRect {
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        guard imgW > 0, imgH > 0, bounds.width > 0, bounds.height > 0 else { return .zero }

        let insetBounds = bounds.insetBy(dx: 8, dy: 8)
        let scale = min(insetBounds.width / imgW, insetBounds.height / imgH)
        let w = (imgW * scale).rounded()
        let h = (imgH * scale).rounded()
        return CGRect(
            x: insetBounds.midX - w / 2,
            y: insetBounds.midY - h / 2,
            width: w,
            height: h
        )
    }

    private func hitTestLineIndex(at point: CGPoint) -> Int? {
        let drawRect = lastImageDisplayRect.isEmpty ? fittedImageRect() : lastImageDisplayRect
        guard drawRect.contains(point) else { return nil }
        let pixelSize = CGSize(width: image.width, height: image.height)
        for (idx, line) in lines.enumerated() {
            if let box = Self.viewRect(for: line.location, imagePixelSize: pixelSize, in: drawRect),
               box.insetBy(dx: -2, dy: -2).contains(point)
            {
                return idx
            }
        }
        return nil
    }

    /// 将百度左上原点像素坐标映射到 AppKit 视图左下原点坐标。
    fileprivate static func viewRect(
        for pixelRect: CGRect?,
        imagePixelSize: CGSize,
        in drawRect: CGRect
    ) -> CGRect? {
        guard let pixelRect, imagePixelSize.width > 0, imagePixelSize.height > 0 else { return nil }
        let sx = drawRect.width / imagePixelSize.width
        let sy = drawRect.height / imagePixelSize.height
        let x = drawRect.minX + pixelRect.minX * sx
        let y = drawRect.maxY - pixelRect.maxY * sy
        let w = max(4, pixelRect.width * sx)
        let h = max(4, pixelRect.height * sy)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

@MainActor
private final class PassthroughLayerHostView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
private final class OCRTextBoxesOverlayView: NSView {
    private let imagePixelSize: CGSize
    private let lines: [OCRTextLine]
    private var imageDisplayRect: CGRect = .zero
    private var hoveredIndex: Int?
    private var copiedIndex: Int?

    init(imagePixelSize: CGSize, lines: [OCRTextLine]) {
        self.imagePixelSize = imagePixelSize
        self.lines = lines
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func updateImageDisplayRect(_ rect: CGRect) {
        guard rect != imageDisplayRect else { return }
        imageDisplayRect = rect
        needsDisplay = true
    }

    func updateHighlight(hoveredIndex: Int?, copiedIndex: Int?, changedIndices: [Int?]) {
        self.hoveredIndex = hoveredIndex
        self.copiedIndex = copiedIndex

        guard !imageDisplayRect.isEmpty else {
            needsDisplay = true
            return
        }

        var dirty: CGRect = .null
        for idx in changedIndices.compactMap({ $0 }) where idx >= 0 && idx < lines.count {
            if let box = OCRImageOverlayView.viewRect(
                for: lines[idx].location,
                imagePixelSize: imagePixelSize,
                in: imageDisplayRect
            ) {
                dirty = dirty.union(box.insetBy(dx: -4, dy: -4))
            }
        }
        if dirty.isNull || dirty.isEmpty {
            needsDisplay = true
        } else {
            setNeedsDisplay(dirty)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let drawRect = imageDisplayRect
        guard !drawRect.isEmpty else { return }

        ctx.saveGState()
        let clipPath = CGPath(roundedRect: drawRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        for (idx, line) in lines.enumerated() {
            guard let box = OCRImageOverlayView.viewRect(
                for: line.location,
                imagePixelSize: imagePixelSize,
                in: drawRect
            ) else { continue }
            guard box.insetBy(dx: -3, dy: -3).intersects(dirtyRect) else { continue }

            let isCopied = (idx == copiedIndex)
            let isHovered = (idx == hoveredIndex)

            let fill: NSColor
            let stroke: NSColor
            if isCopied {
                fill = NSColor(srgbRed: 0.20, green: 0.82, blue: 0.48, alpha: 0.34)
                stroke = NSColor(srgbRed: 0.35, green: 0.96, blue: 0.62, alpha: 0.95)
            } else if isHovered {
                fill = NSColor(srgbRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.30)
                stroke = NSColor(srgbRed: 0.55, green: 0.84, blue: 1.0, alpha: 0.95)
            } else {
                fill = NSColor(srgbRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.12)
                stroke = NSColor(srgbRed: 0.55, green: 0.84, blue: 1.0, alpha: 0.50)
            }

            let radius = min(4.0, min(box.width, box.height) * 0.25)
            let path = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
            fill.setFill()
            path.fill()
            path.lineWidth = isHovered || isCopied ? 1.5 : 1.0
            stroke.setStroke()
            path.stroke()
        }
        ctx.restoreGState()
    }
}
