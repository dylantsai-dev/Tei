import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 剪贴板可贴图条目内容（图片、纯文本或 HTML 标记/富排版）。
public enum ClipboardPinContent: Sendable {
    case image(CGImage, fingerprint: Int)
    case text(String)
    case html(markup: String, fallbackText: String)

    public func isEquivalent(to other: ClipboardPinContent) -> Bool {
        switch (self, other) {
        case (.text(let lhs), .text(let rhs)):
            return lhs == rhs
        case (.html(let lhsMarkup, _), .html(let rhsMarkup, _)):
            return lhsMarkup == rhsMarkup
        case (.image(let lhsImg, let lhsFP), .image(let rhsImg, let rhsFP)):
            return lhsImg.width == rhsImg.width && lhsImg.height == rhsImg.height && lhsFP == rhsFP
        default:
            return false
        }
    }

    public var estimatedPixelCount: Int {
        switch self {
        case .image(let img, _):
            return img.width * img.height
        case .text, .html:
            return 0
        }
    }

    /// 极速确定性图像指纹（抽样读取少量像素，避免对 5K 大图全量扫描，耗时 < 0.1ms）。
    public static func computeImageFingerprint(_ image: CGImage) -> Int {
        var hasher = Hasher()
        hasher.combine(image.width)
        hasher.combine(image.height)
        hasher.combine(image.bitsPerPixel)
        hasher.combine(image.bytesPerRow)
        if let data = image.dataProvider?.data {
            let length = CFDataGetLength(data)
            hasher.combine(length)
            if let ptr = CFDataGetBytePtr(data), length > 0 {
                let sampleCount = min(64, length)
                let stride = max(1, length / sampleCount)
                var offset = 0
                var taken = 0
                while offset < length && taken < sampleCount {
                    hasher.combine(ptr[offset])
                    offset += stride
                    taken += 1
                }
                hasher.combine(ptr[length - 1])
            }
        }
        return hasher.finalize()
    }
}

/// 剪贴板历史队列中的单条记录。
public struct ClipboardPinEntry: Sendable, Identifiable {
    public let id: UUID
    public let content: ClipboardPinContent
    public let capturedAt: Date

    public init(
        id: UUID = UUID(),
        content: ClipboardPinContent,
        capturedAt: Date = Date()
    ) {
        self.id = id
        self.content = content
        self.capturedAt = capturedAt
    }
}

/// 单次按下 `F3` 时选中的剪贴板条目及其在历史顺序中的位置信息。
public struct ClipboardPinSelection: Sendable {
    public let entry: ClipboardPinEntry
    public let index: Int
    public let total: Int
    public let cascadeStep: Int

    public init(entry: ClipboardPinEntry, index: Int, total: Int, cascadeStep: Int) {
        self.entry = entry
        self.index = index
        self.total = total
        self.cascadeStep = cascadeStep
    }
}

/// `F3` 连续贴图纯数学屏幕排布计算器（支持大图自适应限幅与连续按 `F3` 自动阶梯错开，绝不完全重叠）。
public enum ClipboardPinLayoutCalculator {
    public static let cascadeOffsetX: CGFloat = 28
    public static let cascadeOffsetY: CGFloat = -28
    public static let cascadeWrapLength: Int = 8
    public static let screenMargin: CGFloat = 20

    public static func computePinFrame(
        contentLogicalSize: CGSize,
        anchorPoint: CGPoint,
        visibleFrame: CGRect,
        cascadeStep: Int
    ) -> CGRect {
        let maxW = max(160, visibleFrame.width * 0.72)
        let maxH = max(120, visibleFrame.height * 0.72)
        let rawW = max(1, contentLogicalSize.width)
        let rawH = max(1, contentLogicalSize.height)
        let fitScale = min(1.0, min(maxW / rawW, maxH / rawH))

        let w = max(24, (rawW * fitScale).rounded())
        let h = max(24, (rawH * fitScale).rounded())

        let step = max(0, cascadeStep)
        let localStep = step % cascadeWrapLength
        let wrapCycle = (step / cascadeWrapLength) % 4
        let offsetX = CGFloat(localStep) * cascadeOffsetX + CGFloat(wrapCycle) * 24
        let offsetY = CGFloat(localStep) * cascadeOffsetY

        let desiredX = anchorPoint.x - w / 2 + offsetX
        let desiredY = anchorPoint.y - h / 2 + offsetY

        let minX = visibleFrame.minX + screenMargin
        let maxX = max(minX, visibleFrame.maxX - w - screenMargin)
        let minY = visibleFrame.minY + screenMargin
        let maxY = max(minY, visibleFrame.maxY - h - screenMargin)

        let clampedX = round(min(max(desiredX, minX), maxX))
        let clampedY = round(min(max(desiredY, minY), maxY))
        return CGRect(x: clampedX, y: clampedY, width: w, height: h)
    }
}

/// 剪贴板历史监听器与 `F3` 顺序贴图状态机：
/// - 轻量轮询 `NSPasteboard.general.changeCount`（0.45s 间隔，零常驻重开销），并在按下 `F3` 瞬间立刻同步一次防漏采；
/// - 连续按 `F3` 按「最新 → 次新 → 更早 → 循环」顺序依次贴出图片与文字；
/// - 一旦剪贴板写入任何新内容，立即把新内容压到队首并将顺序指针重置为 `0`（恢复默认最新优先顺序）；
/// - 自动跳过密码管理器的敏感/临时类型（`ConcealedType` / `TransientType`）。
@MainActor
public final class ClipboardHistoryStore {
    private static let pollIntervalSeconds: TimeInterval = 0.45
    private static let maxTextCharacters: Int = 16_000
    private static let maxHTMLCharacters: Int = 120_000
    private static let maxTotalImagePixels: Int = 64_000_000
    private static let concealedTypeNames: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "PasswordPboardType",
    ]
    private static let directImagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png,
        NSPasteboard.PasteboardType("public.jpeg"),
        .tiff,
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("org.webmproject.webp"),
    ]

    public let maxEntries: Int
    public private(set) var entries: [ClipboardPinEntry] = []
    public private(set) var nextIndex: Int = 0
    public private(set) var consecutivePinCount: Int = 0

    private var pollTimer: Timer?
    private var lastObservedChangeCount: Int = -1

    public init(maxEntries: Int = 30) {
        self.maxEntries = max(1, maxEntries)
    }

    public func start() {
        stop()
        syncFromSystemPasteboard(force: true)

        let timer = Timer(timeInterval: Self.pollIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncFromSystemPasteboard(force: false)
            }
        }
        timer.tolerance = 0.12
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    public func clear() {
        entries.removeAll()
        nextIndex = 0
        consecutivePinCount = 0
    }

    /// 主动记录 Tei 自身刚写入剪贴板的图片，避免后续轮询重复触发 PNG 编码再解码。
    public func recordSelfCopiedImage(_ image: CGImage) {
        lastObservedChangeCount = NSPasteboard.general.changeCount
        let fp = ClipboardPinContent.computeImageFingerprint(image)
        record(.image(image, fingerprint: fp))
    }

    /// 主动记录 Tei 自身刚写入剪贴板的文本（若是 HTML 源码则保留为 `.html`）。
    public func recordSelfCopiedText(_ text: String) {
        lastObservedChangeCount = NSPasteboard.general.changeCount
        guard let normalized = Self.normalizeText(text) else { return }
        if ClipboardHTMLDetector.isHTMLMarkup(normalized) {
            record(.html(markup: normalized, fallbackText: normalized))
        } else {
            record(.text(normalized))
        }
    }

    /// 记录一条新的剪贴板内容到队首（去重并置顶），并立刻重置顺序指针为 `0`（恢复默认顺序）。
    public func record(_ content: ClipboardPinContent) {
        entries.removeAll { $0.content.isEquivalent(to: content) }
        entries.insert(ClipboardPinEntry(content: content), at: 0)

        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
        enforceImageMemoryBudget()

        // 一旦剪贴板出现新内容，立刻恢复默认顺序（下次 F3 必先贴最新条目）
        nextIndex = 0
        consecutivePinCount = 0
    }

    /// 取出下一条待贴出的剪贴板条目并推进顺序指针；连续调用将按 `0 → 1 → 2 → …` 顺序依次输出。
    public func nextEntryToPin(syncSystemPasteboard: Bool = true) -> ClipboardPinSelection? {
        if syncSystemPasteboard {
            syncFromSystemPasteboard(force: false)
        }
        guard !entries.isEmpty else { return nil }

        let idx = nextIndex % entries.count
        let selection = ClipboardPinSelection(
            entry: entries[idx],
            index: idx,
            total: entries.count,
            cascadeStep: consecutivePinCount
        )
        nextIndex = (idx + 1) % entries.count
        consecutivePinCount += 1
        return selection
    }

    /// 检查系统剪贴板 `changeCount` 是否变化；若有新内容则读取并置顶重置顺序。
    @discardableResult
    public func syncFromSystemPasteboard(force: Bool = false) -> Bool {
        let pasteboard = NSPasteboard.general
        let currentCount = pasteboard.changeCount
        guard force || currentCount != lastObservedChangeCount else {
            return false
        }
        lastObservedChangeCount = currentCount

        guard let content = Self.readContent(from: pasteboard) else {
            return false
        }
        record(content)
        return true
    }

    /// 判断剪贴板类型列表是否包含密码管理器敏感/临时标记。
    public static func isConcealedOrTransient(types: [NSPasteboard.PasteboardType]) -> Bool {
        types.contains { concealedTypeNames.contains($0.rawValue) }
    }

    // MARK: - 剪贴板读取与内存治理

    private func enforceImageMemoryBudget() {
        var totalPixels = entries.reduce(0) { $0 + $1.content.estimatedPixelCount }
        guard totalPixels > Self.maxTotalImagePixels else { return }

        // 始终保留最新的前 3 条记录，从最旧的图片条目开始回收以控制常驻内存
        var idx = entries.count - 1
        while totalPixels > Self.maxTotalImagePixels && idx >= 3 {
            let pixels = entries[idx].content.estimatedPixelCount
            if pixels > 0 {
                entries.remove(at: idx)
                totalPixels -= pixels
            }
            idx -= 1
        }
    }

    private static func readContent(from pasteboard: NSPasteboard) -> ClipboardPinContent? {
        let allTypes = pasteboard.types ?? []
        guard !allTypes.isEmpty, !isConcealedOrTransient(types: allTypes) else {
            return nil
        }

        // 1. 若剪贴板包含本地文件 URL：图片文件直接解码原图；非图片文件忽略 Finder 自动附带的缩略图标 TIFF
        let fileURLs = (pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL]) ?? []

        if !fileURLs.isEmpty {
            for url in fileURLs where url.isFileURL {
                if let img = loadImageFileIfSupported(url) {
                    let fp = ClipboardPinContent.computeImageFingerprint(img)
                    return .image(img, fingerprint: fp)
                }
            }
            if let text = extractText(from: pasteboard) {
                return .text(text)
            }
            return nil
        }

        // 2. 直接图像数据（截图 / 网页复制图片 / 设计工具复制图像）
        for type in directImagePasteboardTypes {
            if let data = pasteboard.data(forType: type),
               let img = decodeCGImage(from: data) {
                let fp = ClipboardPinContent.computeImageFingerprint(img)
                return .image(img, fingerprint: fp)
            }
        }

        // 3. HTML 源码 / 含真实富排版结构的剪贴板 HTML / 纯文本
        let plainText = extractText(from: pasteboard)
        if let plainText, ClipboardHTMLDetector.isHTMLMarkup(plainText) {
            return .html(markup: plainText, fallbackText: plainText)
        }
        if let richHTML = extractHTML(from: pasteboard),
           ClipboardHTMLDetector.isRichPasteboardHTML(richHTML) {
            return .html(markup: richHTML, fallbackText: plainText ?? richHTML)
        }
        if let plainText {
            return .text(plainText)
        }
        return nil
    }

    private static func extractHTML(from pasteboard: NSPasteboard) -> String? {
        let raw: String?
        if let str = pasteboard.string(forType: .html) {
            raw = str
        } else if let data = pasteboard.data(forType: .html) {
            raw = String(data: data, encoding: .utf8)
        } else {
            raw = nil
        }
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if raw.count <= maxHTMLCharacters {
            return raw
        }
        return String(raw.prefix(maxHTMLCharacters))
    }

    private static func loadImageFileIfSupported(_ url: URL) -> CGImage? {
        guard let utType = UTType(filenameExtension: url.pathExtension),
              utType.conforms(to: .image),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func decodeCGImage(from data: Data) -> CGImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func extractText(from pasteboard: NSPasteboard) -> String? {
        if let raw = pasteboard.string(forType: .string), let normalized = normalizeText(raw) {
            return normalized
        }
        if let rtfData = pasteboard.data(forType: .rtf),
           let attr = try? NSAttributedString(
               data: rtfData,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ),
           let normalized = normalizeText(attr.string) {
            return normalized
        }
        return nil
    }

    private static func normalizeText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if raw.count <= maxTextCharacters {
            return raw
        }
        return String(raw.prefix(maxTextCharacters))
    }
}
