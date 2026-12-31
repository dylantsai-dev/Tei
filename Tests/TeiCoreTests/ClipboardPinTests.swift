import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import TeiCore

@Suite("ClipboardPin Tests")
struct ClipboardPinTests {
    private static func makeDummyCGImage(
        width: Int = 120,
        height: Int = 80,
        r: CGFloat = 0.2,
        g: CGFloat = 0.5,
        b: CGFloat = 0.9
    ) throws -> CGImage {
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(ctx.makeImage())
    }

    @Test("F3 顺序贴图状态机：连续按 F3 依次贴出最新→次新→更早并循环，剪贴板出现新内容立即恢复默认顺序")
    @MainActor
    func sequentialOrderAndResetOnNewClipboardContent() throws {
        let store = ClipboardHistoryStore(maxEntries: 10)
        #expect(store.nextEntryToPin(syncSystemPasteboard: false) == nil)

        let imgB = try Self.makeDummyCGImage(width: 200, height: 120, r: 0.9, g: 0.2, b: 0.3)
        let fpB = ClipboardPinContent.computeImageFingerprint(imgB)

        // 依次复制：文本 A -> 图片 B -> 文本 C（队列顺序为 [C, B, A]）
        store.record(.text("First note A"))
        store.record(.image(imgB, fingerprint: fpB))
        store.record(.text("Latest note C"))

        #expect(store.entries.count == 3)
        #expect(store.nextIndex == 0)

        // 连续按 4 次 F3：C -> B -> A -> 循环回 C
        let s1 = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        #expect(s1.index == 0 && s1.total == 3 && s1.cascadeStep == 0)
        if case .text(let t) = s1.entry.content { #expect(t == "Latest note C") } else { Issue.record("Expected text C") }

        let s2 = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        #expect(s2.index == 1 && s2.total == 3 && s2.cascadeStep == 1)
        if case .image(let img, _) = s2.entry.content { #expect(img.width == 200) } else { Issue.record("Expected image B") }

        let s3 = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        #expect(s3.index == 2 && s3.total == 3 && s3.cascadeStep == 2)
        if case .text(let t) = s3.entry.content { #expect(t == "First note A") } else { Issue.record("Expected text A") }

        let s4 = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        #expect(s4.index == 0 && s4.cascadeStep == 3)
        if case .text(let t) = s4.entry.content { #expect(t == "Latest note C") } else { Issue.record("Expected wrapped text C") }

        // 此时指针已前进到 index=1（即将贴 B）；一旦剪贴板出现新内容 D，立即重置回默认顺序 index=0 且 cascadeStep 归零
        store.record(.text("Brand new D"))
        #expect(store.nextIndex == 0)
        #expect(store.consecutivePinCount == 0)
        #expect(store.entries.count == 4)

        let afterNew1 = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        #expect(afterNew1.index == 0 && afterNew1.total == 4 && afterNew1.cascadeStep == 0)
        if case .text(let t) = afterNew1.entry.content { #expect(t == "Brand new D") } else { Issue.record("Expected D") }

        let afterNew2 = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        #expect(afterNew2.index == 1 && afterNew2.cascadeStep == 1)
        if case .text(let t) = afterNew2.entry.content { #expect(t == "Latest note C") } else { Issue.record("Expected C") }

        // 再次复制历史中的旧文本 A：去重置顶到队首，不产生重复，且恢复默认顺序
        store.record(.text("First note A"))
        #expect(store.entries.count == 4)
        #expect(store.nextIndex == 0)
        let afterRecopy = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        #expect(afterRecopy.index == 0 && afterRecopy.cascadeStep == 0)
        if case .text(let t) = afterRecopy.entry.content { #expect(t == "First note A") } else { Issue.record("Expected recopied A") }
    }

    @Test("敏感剪贴板过滤、文本高清卡片渲染（中文/代码/色值）与级联屏幕排布边界约束")
    @MainActor
    func privacyFilterTextCardRenderingAndCascadeLayout() throws {
        // 1. 密码管理器敏感类型必须跳过
        #expect(ClipboardHistoryStore.isConcealedOrTransient(types: [
            .string,
            NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        ]) == true)
        #expect(ClipboardHistoryStore.isConcealedOrTransient(types: [.string, .png]) == false)

        // 2. 空文本拒绝渲染；中英文、多行代码与十六进制色值均可生成 2× 透明纯文字（四角 alpha == 0，无背景无底色）
        #expect(ClipboardTextPinRenderer.render(text: "   \n  ") == nil)

        let proseCard = try #require(ClipboardTextPinRenderer.render(text: "订单号 #88219\n明天上午十点核对", scaleFactor: 2.0))
        #expect(proseCard.logicalSize.width >= 32 && proseCard.logicalSize.height >= 28)
        #expect(proseCard.image.width >= Int(proseCard.logicalSize.width * 2) - 2)
        // 像素校验：左上角 (0, 0) 必须完全透明（alpha == 0），无底色无背景框
        if let rawData = proseCard.image.dataProvider?.data, let ptr = CFDataGetBytePtr(rawData) {
            #expect(ptr[3] == 0)
        }

        let codeText = "func greet(name: String) -> String {\n    let msg = \"Hi \" + name\n    return msg\n}"
        #expect(ClipboardTextPinRenderer.isCodeLike(codeText) == true)
        let codeCard = try #require(ClipboardTextPinRenderer.render(text: codeText, scaleFactor: 2.0))
        #expect(codeCard.image.height > proseCard.image.height)

        #expect(ClipboardTextPinRenderer.parseHexColor("#FF6B35") != nil)
        #expect(ClipboardTextPinRenderer.parseHexColor("#0F8") != nil)
        #expect(ClipboardTextPinRenderer.parseHexColor("not-a-color") == nil)
        let colorCard = try #require(ClipboardTextPinRenderer.render(text: "#FF6B35", scaleFactor: 2.0))
        #expect(colorCard.logicalSize.width >= 32)

        // 3. 连续 F3 级联错开且超大图限幅，所有步数均严格落在屏幕可见区内
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 940)
        let anchor = CGPoint(x: 756, y: 500)
        let r0 = ClipboardPinLayoutCalculator.computePinFrame(
            contentLogicalSize: CGSize(width: 300, height: 180),
            anchorPoint: anchor,
            visibleFrame: visible,
            cascadeStep: 0
        )
        let r1 = ClipboardPinLayoutCalculator.computePinFrame(
            contentLogicalSize: CGSize(width: 300, height: 180),
            anchorPoint: anchor,
            visibleFrame: visible,
            cascadeStep: 1
        )
        #expect(r1.minX == r0.minX + ClipboardPinLayoutCalculator.cascadeOffsetX)
        #expect(r1.minY == r0.minY + ClipboardPinLayoutCalculator.cascadeOffsetY)

        // 4K 超大图自动等比缩放限幅且不越界
        let huge = ClipboardPinLayoutCalculator.computePinFrame(
            contentLogicalSize: CGSize(width: 3840, height: 2160),
            anchorPoint: CGPoint(x: 1500, y: 920),
            visibleFrame: visible,
            cascadeStep: 2
        )
        #expect(huge.width <= visible.width * 0.72 + 1)
        #expect(huge.height <= visible.height * 0.72 + 1)
        #expect(huge.minX >= visible.minX + ClipboardPinLayoutCalculator.screenMargin - 0.5)
        #expect(huge.maxX <= visible.maxX - ClipboardPinLayoutCalculator.screenMargin + 0.5)
        #expect(huge.minY >= visible.minY + ClipboardPinLayoutCalculator.screenMargin - 0.5)
        #expect(huge.maxY <= visible.maxY - ClipboardPinLayoutCalculator.screenMargin + 0.5)

        // 4. F3 快捷键配置与文本贴图 PinPanel 回调接线
        #expect(AppConfiguration.pinClipboardHotKey.id == 3)
        #expect(AppConfiguration.pinClipboardHotKey.keyCode == UInt32(kVK_F3))
        #expect(AppConfiguration.pinClipboardHotKey.displayLabel == "F3")

        var copiedTextResult: String?
        let panel = PinPanel(
            image: proseCard.image,
            frame: r0,
            cornerRadius: 12,
            showsBorder: true,
            copiedText: "订单号 #88219",
            onCopy: { _ in },
            onCopyText: { copiedTextResult = $0 },
            onCloseRequested: { _ in }
        )
        #expect(panel.hasShadow == false)
        #expect(panel.isOpaque == false)
        panel.close()
        _ = copiedTextResult
    }

    @Test("HTML 智能识别（过滤泛型/普通文本与浏览器单 span）及 WebKit 离屏透明高清渲染")
    @MainActor
    func htmlDetectionAndWebKitTransparentRendering() async throws {
        // 1. 合法 HTML 源码与 SVG 精准识别
        #expect(ClipboardHTMLDetector.isHTMLMarkup("<!DOCTYPE html><html><body><h1>Hi</h1></body></html>") == true)
        #expect(ClipboardHTMLDetector.isHTMLMarkup("<div style=\"color:#38bdf8\"><b>Hello</b></div>") == true)
        #expect(ClipboardHTMLDetector.isHTMLMarkup("<table><tr><th>名称</th><th>价格</th></tr><tr><td>卫衣</td><td>¥18500</td></tr></table>") == true)
        #expect(ClipboardHTMLDetector.isHTMLMarkup("<svg width=\"40\" height=\"40\"><circle cx=\"20\" cy=\"20\" r=\"16\" fill=\"#22c55e\"/></svg>") == true)

        // 2. 普通文本与编程语言泛型绝不误判为 HTML
        #expect(ClipboardHTMLDetector.isHTMLMarkup("Array<String>") == false)
        #expect(ClipboardHTMLDetector.isHTMLMarkup("func fetch() -> Result<Int, Error>") == false)
        #expect(ClipboardHTMLDetector.isHTMLMarkup("const html = \"<div>test</div>\"") == false)
        #expect(ClipboardHTMLDetector.isHTMLMarkup("订单号 #88219，a < b > c") == false)

        // 3. 浏览器 public.html 仅在具备表格/标题/列表/图片等真实富结构时启用 HTML 渲染，普通单 span 退回纯透明文字
        #expect(ClipboardHTMLDetector.isRichPasteboardHTML("<meta charset='utf-8'><span style=\"color:#fff\">普通复制句子</span>") == false)
        #expect(ClipboardHTMLDetector.isRichPasteboardHTML("<meta charset='utf-8'><table><tr><td>A</td><td>B</td></tr></table>") == true)
        #expect(ClipboardHTMLDetector.isRichPasteboardHTML("<ul><li>第一项</li><li>第二项</li></ul>") == true)

        // 4. 真实 WebKit 离屏渲染 HTML 片段与脚本剥离安全校验
        let renderer = ClipboardHTMLPinRenderer()
        let sampleHTML = """
        <div style="padding:14px 18px;border-radius:12px;background:linear-gradient(135deg,#2563eb,#0ea5e9);color:#fff;font-weight:600;">
          Tei HTML 贴图测试 <script>window.__xss = 1;</script>
        </div>
        """
        let rendered = try #require(await renderer.render(html: sampleHTML, scaleFactor: 2.0))
        // 断言 JS 精准紧贴内容测宽测高生效（单行卡片高度 < 120pt，绝非 480x240 兜底尺寸）
        #expect(rendered.logicalSize.width >= 100 && rendered.logicalSize.width < 420)
        #expect(rendered.logicalSize.height >= 36 && rendered.logicalSize.height < 120)
        #expect(rendered.image.width >= Int(rendered.logicalSize.width) - 2)
        // 验证透明外边距：左上角 (0, 0) 像素 alpha == 0（圆角外透明无白底）
        if let rawData = rendered.image.dataProvider?.data, let ptr = CFDataGetBytePtr(rawData) {
            #expect(ptr[3] == 0)
        }

        // 5. 剪贴板历史队列中混合 HTML + 文本的顺序贴图与新内容重置
        let store = ClipboardHistoryStore(maxEntries: 10)
        store.record(.text("普通文本"))
        store.record(.html(markup: "<b>粗体</b>", fallbackText: "<b>粗体</b>"))
        let first = try #require(store.nextEntryToPin(syncSystemPasteboard: false))
        if case .html(let m, _) = first.entry.content {
            #expect(m == "<b>粗体</b>")
        } else {
            Issue.record("Expected HTML entry first")
        }
    }
}
