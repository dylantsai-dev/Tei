import AppKit

@MainActor
public final class PinWindowManager {
    private let pasteboardService: PasteboardService
    private var panels: [PinPanel] = []
    public private(set) var arePinsHidden = false
    public var onOCRRequest: ((CGImage, CGPoint) -> Void)?
    public var onDidCopyImage: ((CGImage) -> Void)?
    public var onDidCopyText: ((String) -> Void)?

    public var count: Int { panels.count }

    public init(pasteboardService: PasteboardService = PasteboardService()) {
        self.pasteboardService = pasteboardService
    }

    public func pin(
        image: CGImage,
        at screenRect: CGRect,
        cornerRadius: CGFloat = 0,
        showsBorder: Bool = true,
        copiedText: String? = nil
    ) {
        let panel = PinPanel(
            image: image,
            frame: screenRect,
            cornerRadius: cornerRadius,
            showsBorder: showsBorder,
            copiedText: copiedText,
            onCopy: { [weak self] img in
                guard let self else { return }
                self.pasteboardService.writeImage(img)
                self.onDidCopyImage?(img)
            },
            onCopyText: { [weak self] text in
                guard let self else { return }
                self.pasteboardService.writeString(text)
                self.onDidCopyText?(text)
            },
            onOCR: { [weak self] img, anchor in
                self?.onOCRRequest?(img, anchor)
            },
            onCloseRequested: { [weak self] target in
                self?.close(target)
            }
        )
        panels.append(panel)
        arePinsHidden = false
        panel.orderFrontRegardless()
    }

    public func toggleVisibility() {
        guard !panels.isEmpty else { return }
        arePinsHidden.toggle()
        for panel in panels {
            if arePinsHidden {
                panel.pauseInteractiveActivity()
                panel.orderOut(nil)
            } else {
                panel.orderFrontRegardless()
            }
        }
    }

    public func refreshLocalizedStrings() {
        for panel in panels {
            panel.refreshLocalizedStrings()
        }
    }

    public func closeAll() {
        let current = panels
        panels.removeAll()
        arePinsHidden = false
        for panel in current {
            panel.orderOut(nil)
            panel.close()
        }
    }

    private func close(_ panel: PinPanel) {
        panels.removeAll { $0 === panel }
        panel.orderOut(nil)
        panel.close()
        if panels.isEmpty {
            arePinsHidden = false
        }
    }
}
