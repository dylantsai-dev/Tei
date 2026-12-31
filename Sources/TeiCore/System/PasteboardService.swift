import AppKit
import ImageIO
import os
import UniformTypeIdentifiers

@MainActor
public struct PasteboardService {
    public init() {}

    /// 异步预编码 + `NSPasteboardItemDataProvider` 延迟交付：
    /// 主线程毫秒级返回（彻底消除 5K/长截图同步 PNG 压缩导致的 200-1500ms 卡顿），
    /// 后台 `.userInitiated` 线程经 ImageIO `CGImageDestination` 完成编码后即刻释放大体积 `CGImage`；
    /// 外部应用 `⌘V` 或即时读取 `.png` 时无缝交付完整 PNG 字节流。
    public func writeImage(_ cgImage: CGImage) {
        ActiveImageProviderStore.current?.cancel()
        ActiveImageProviderStore.current = nil

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let provider = LazyPNGPasteboardProvider(image: cgImage) { finishedProvider in
            Task { @MainActor in
                if ActiveImageProviderStore.current === finishedProvider {
                    ActiveImageProviderStore.current = nil
                }
            }
        }
        ActiveImageProviderStore.current = provider

        let item = NSPasteboardItem()
        let registered = item.setDataProvider(provider, forTypes: [.png])
        if !registered || !pasteboard.writeObjects([item]) {
            provider.cancel()
            ActiveImageProviderStore.current = nil
        }
    }

    public func writeString(_ text: String) {
        ActiveImageProviderStore.current?.cancel()
        ActiveImageProviderStore.current = nil

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// 将本地文件 URL（如刚录好的 `.mp4`）写入系统剪贴板，支持直接在微信、飞书、Finder 等按 `⌘V` 粘贴发送。
    public func writeFileURL(_ fileURL: URL) {
        ActiveImageProviderStore.current?.cancel()
        ActiveImageProviderStore.current = nil

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([fileURL as NSURL])
    }
}

@MainActor
private enum ActiveImageProviderStore {
    static var current: LazyPNGPasteboardProvider?
}

private final class LazyPNGPasteboardProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private struct State: Sendable {
        var image: CGImage?
        var pngData: Data?
        var isFinished = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let encodeGroup = DispatchGroup()
    private let onFinished: @Sendable (LazyPNGPasteboardProvider) -> Void

    init(
        image: CGImage,
        onFinished: @escaping @Sendable (LazyPNGPasteboardProvider) -> Void
    ) {
        self.state = OSAllocatedUnfairLock(initialState: State(image: image))
        self.onFinished = onFinished
        super.init()
        startBackgroundEncoding()
    }

    func cancel() {
        state.withLock {
            $0.isFinished = true
            $0.image = nil
            $0.pngData = nil
        }
    }

    private func startBackgroundEncoding() {
        let group = encodeGroup
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { group.leave() }
            guard let self else { return }

            let imageToEncode: CGImage? = self.state.withLock { state in
                guard !state.isFinished else { return nil }
                return state.image
            }
            guard let cgImage = imageToEncode else { return }

            let encoded = Self.encodePNG(cgImage)
            self.state.withLock { state in
                guard !state.isFinished else { return }
                state.pngData = encoded
                state.image = nil
            }
        }
    }

    func pasteboard(
        _ pasteboard: NSPasteboard?,
        item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {
        guard type == .png else { return }

        if let readyData = state.withLock({ $0.pngData }) {
            _ = item.setData(readyData, forType: .png)
            return
        }

        encodeGroup.wait()

        if let readyData = state.withLock({ $0.pngData }) {
            _ = item.setData(readyData, forType: .png)
        }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        cancel()
        onFinished(self)
    }

    private static func encodePNG(_ cgImage: CGImage) -> Data? {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return buffer as Data
    }
}
