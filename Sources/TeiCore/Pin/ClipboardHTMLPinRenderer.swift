import AppKit
import CoreGraphics
import Foundation
import WebKit

/// 精准识别用户复制的 HTML 源码片段或带真实富排版结构的剪贴板 HTML（避免把普通代码泛型或 Chrome 单行纯文本 span 误判为 HTML）。
public enum ClipboardHTMLDetector {
    /// 合法 HTML5 / SVG 标签白名单（排除 `Array<String>`、`Result<Int, Error>` 等编程语言泛型）
    private static let knownHTMLTags: Set<String> = [
        "html", "head", "body", "div", "span", "p", "a", "img", "svg", "path",
        "h1", "h2", "h3", "h4", "h5", "h6",
        "table", "thead", "tbody", "tfoot", "tr", "td", "th", "caption",
        "ul", "ol", "li", "dl", "dt", "dd",
        "section", "article", "header", "footer", "nav", "main", "aside",
        "form", "button", "input", "label", "textarea", "select", "option",
        "strong", "b", "em", "i", "u", "s", "del", "ins", "mark", "small", "sub", "sup",
        "pre", "code", "blockquote", "hr", "br", "figure", "figcaption",
        "details", "summary", "style", "canvas", "video", "audio",
    ]

    /// 剪贴板 `public.html` 视为“具备真实富排版结构”的标签（忽略 Chrome 复制普通单句时包裹的 `<meta><span>...</span>`）
    private static let richStructureTags: Set<String> = [
        "table", "tr", "td", "th", "ul", "ol", "li",
        "h1", "h2", "h3", "h4", "h5", "h6",
        "img", "svg", "blockquote", "hr", "details", "figure",
    ]

    private static let codeLeadingKeywords = [
        "func ", "let ", "var ", "const ", "import ", "def ", "class ",
        "struct ", "enum ", "protocol ", "return ", "SELECT ", "INSERT ", "UPDATE ",
    ]

    /// 判断一段纯文本是否为需要按 HTML 解析渲染的标记源码。
    public static func isHTMLMarkup(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 5, trimmed.contains("<"), trimmed.contains(">") else {
            return false
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") || lower.hasPrefix("<svg") {
            return true
        }

        // 排除以常见编程语言关键字开头、仅在字符串字面量中夹带 `<div>` 的代码片段
        for kw in codeLeadingKeywords where trimmed.hasPrefix(kw) {
            return false
        }

        // 查找合法已知 HTML 标签的开闭配对（如 `<div ...>...</div>`、`<table>...</table>`、`<b>...</b>`）
        guard let pairRegex = try? NSRegularExpression(
            pattern: #"<([a-zA-Z][a-zA-Z0-9]*)\b[^>]*>[\s\S]*?</\1\s*>"#,
            options: [.caseInsensitive]
        ) else {
            return false
        }
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        let matches = pairRegex.matches(in: trimmed, range: nsRange)
        for match in matches {
            if let tagRange = Range(match.range(at: 1), in: trimmed) {
                let tag = trimmed[tagRange].lowercased()
                if knownHTMLTags.contains(tag) {
                    return true
                }
            }
        }

        // 也支持独立自闭合可视化标签（如 `<img src="...">`、`<hr ...>`）
        if trimmed.hasPrefix("<"),
           let voidRegex = try? NSRegularExpression(
               pattern: #"^<(img|hr|input|svg)\b[^>]*/?>$"#,
               options: [.caseInsensitive]
           ),
           voidRegex.firstMatch(in: trimmed, range: nsRange) != nil {
            return true
        }

        return false
    }

    /// 判断 macOS `public.html` 剪贴板数据是否包含表格/列表/标题/图文等真实富排版结构（而非浏览器单行纯文字的 `<span>` 包装）。
    public static func isRichPasteboardHTML(_ html: String) -> Bool {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else { return false }

        guard let tagRegex = try? NSRegularExpression(
            pattern: #"<([a-zA-Z][a-zA-Z0-9]*)\b"#,
            options: [.caseInsensitive]
        ) else {
            return false
        }
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        let matches = tagRegex.matches(in: trimmed, range: nsRange)
        for match in matches {
            if let tagRange = Range(match.range(at: 1), in: trimmed) {
                let tag = trimmed[tagRange].lowercased()
                if richStructureTags.contains(tag) {
                    return true
                }
            }
        }
        return false
    }

    /// 判断 HTML 自身是否已经声明了背景色/背景图/SVG/图片（若未声明则自动给裸 HTML 片段套用透明底高可读暗色排版默认样式）。
    public static func hasExplicitBackdropOrGraphic(_ html: String) -> Bool {
        let lower = html.lowercased()
        if lower.contains("<svg") || lower.contains("<img") || lower.contains("<canvas") {
            return true
        }
        if lower.contains("background:") || lower.contains("background :")
            || lower.contains("background-color") || lower.contains("bgcolor=") {
            return true
        }
        return false
    }

    /// 将完整 HTML 文档或片段组装为适合离屏 `WKWebView` 透明无框渲染的安全 HTML 文档。
    public static func buildRenderableDocument(from rawHTML: String) -> (document: String, isFragment: Bool) {
        let trimmed = rawHTML.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = stripScriptTags(trimmed)
        let lower = sanitized.lowercased()
        let isFullDoc = lower.contains("<html") || lower.contains("<body") || lower.contains("<!doctype")

        if isFullDoc {
            let injectedStyle = """
            <style id="__tei_base_reset">
              html, body { margin: 0; padding: 0; }
            </style>
            """
            if let headEnd = sanitized.range(of: "</head>", options: .caseInsensitive) {
                var doc = sanitized
                doc.insert(contentsOf: injectedStyle, at: headEnd.lowerBound)
                return (doc, false)
            }
            return (injectedStyle + sanitized, false)
        }

        let hasOwnBackdrop = hasExplicitBackdropOrGraphic(sanitized)
        let defaultThemeCSS: String
        if hasOwnBackdrop {
            // HTML 自身定义了背景卡片 / SVG / 图片：保持透明外部背景与中性默认深字，完全忠实还原原样式
            defaultThemeCSS = """
              html, body {
                margin: 0;
                padding: 0;
                background: transparent !important;
                color: #1d1d1f;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
                font-size: 15px;
                line-height: 1.5;
                -webkit-font-smoothing: antialiased;
              }
            """
        } else {
            // 裸 HTML 片段（无底色，如 <h1>/<ul>/<table>/<p>）：零背景零外框、纯透明悬浮高可读排版
            defaultThemeCSS = """
              html, body {
                margin: 0;
                padding: 0;
                background: transparent !important;
                color: #f5f7fa;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
                font-size: 15px;
                line-height: 1.52;
                text-shadow: 0 1px 3px rgba(0, 0, 0, 0.78);
                -webkit-font-smoothing: antialiased;
              }
              a { color: #60a5fa; text-decoration: none; }
              h1, h2, h3, h4, h5, h6 { margin: 0 0 8px 0; line-height: 1.3; }
              p { margin: 0 0 6px 0; }
              p:last-child, ul:last-child, ol:last-child, table:last-child, blockquote:last-child { margin-bottom: 0; }
              ul, ol { margin: 0 0 6px 0; padding-left: 20px; }
              code, pre {
                font-family: ui-monospace, "SF Mono", Menlo, monospace;
                background: rgba(255, 255, 255, 0.12);
                border-radius: 5px;
              }
              code { padding: 1px 5px; font-size: 0.92em; }
              pre { padding: 10px 12px; overflow: hidden; margin: 4px 0; }
              blockquote {
                margin: 4px 0;
                padding: 4px 12px;
                border-left: 3px solid rgba(96, 165, 250, 0.85);
                background: rgba(255, 255, 255, 0.07);
                border-radius: 0 6px 6px 0;
              }
              table {
                border-collapse: collapse;
                border-spacing: 0;
                background: rgba(20, 22, 28, 0.72);
                border-radius: 8px;
                overflow: hidden;
              }
              th, td {
                border: 1px solid rgba(255, 255, 255, 0.20);
                padding: 6px 11px;
                text-align: left;
                text-shadow: none;
              }
              th {
                background: rgba(255, 255, 255, 0.12);
                font-weight: 600;
              }
              hr { border: none; border-top: 1px solid rgba(255, 255, 255, 0.25); margin: 8px 0; }
            """
        }

        let document = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
        \(defaultThemeCSS)
        #__tei_html_root {
          display: inline-block;
          max-width: 880px;
          padding: 8px;
          box-sizing: border-box;
        }
        </style>
        </head>
        <body><div id="__tei_html_root">\(sanitized)</div></body>
        </html>
        """
        return (document, true)
    }

    private static func stripScriptTags(_ html: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"<script\b[^>]*>[\s\S]*?</script>"#,
            options: [.caseInsensitive]
        ) else {
            return html
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        return regex.stringByReplacingMatches(in: html, range: range, withTemplate: "")
    }
}

/// 原生 `WebKit` 离屏 HTML 高清透明渲染器（零第三方依赖）：
/// - 完整支持 HTML5 / CSS3 / Flexbox / Grid / 表格 / SVG / 富文本排版；
/// - 禁用页面脚本并禁止外部跳转确保 100% 沙箱安全，自动精准测算内容边界并输出 2× Retina 透明 `CGImage`。
@MainActor
public final class ClipboardHTMLPinRenderer: NSObject, WKNavigationDelegate {
    public struct RenderedHTML: Sendable {
        public let image: CGImage
        public let logicalSize: CGSize
    }

    private static let initialViewportWidth: CGFloat = 920
    private static let initialViewportHeight: CGFloat = 760
    private static let maxRenderWidth: CGFloat = 920
    private static let maxRenderHeight: CGFloat = 760
    private static let minRenderWidth: CGFloat = 32
    private static let minRenderHeight: CGFloat = 24
    private static let loadTimeoutSeconds: Double = 3.0

    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Bool, Never>?
    private var isInitialLoadAllowed = false

    public override init() {
        super.init()
    }

    public func render(
        html: String,
        scaleFactor: CGFloat = 2.0
    ) async -> RenderedHTML? {
        let (document, isFragment) = ClipboardHTMLDetector.buildRenderableDocument(from: html)

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.suppressesIncrementalRendering = true

        let wv = WKWebView(
            frame: CGRect(x: 0, y: 0, width: Self.initialViewportWidth, height: Self.initialViewportHeight),
            configuration: config
        )
        wv.navigationDelegate = self
        wv.setValue(false, forKey: "drawsBackground")
        self.webView = wv
        self.isInitialLoadAllowed = true

        defer {
            wv.navigationDelegate = nil
            wv.stopLoading()
            self.webView = nil
        }

        let loaded = await loadHTML(document, in: wv)
        guard loaded else { return nil }

        let measuredSize = await measureContentSize(in: wv, isFragment: isFragment)
        let targetW = min(max(ceil(measuredSize.width), Self.minRenderWidth), Self.maxRenderWidth)
        let targetH = min(max(ceil(measuredSize.height), Self.minRenderHeight), Self.maxRenderHeight)
        let logicalSize = CGSize(width: targetW, height: targetH)

        wv.frame = CGRect(origin: .zero, size: logicalSize)
        wv.layoutSubtreeIfNeeded()
        // 给 WebKit 合成器留出一帧重排，确保裁剪尺寸与阴影/圆角渲染就位
        try? await Task.sleep(for: .milliseconds(35))

        let renderScale = max(2.0, min(scaleFactor, 3.0))
        let snapConfig = WKSnapshotConfiguration()
        snapConfig.rect = CGRect(origin: .zero, size: logicalSize)
        snapConfig.snapshotWidth = NSNumber(value: Double(logicalSize.width * renderScale))

        guard let nsImage = try? await wv.takeSnapshot(configuration: snapConfig) else {
            return nil
        }
        var proposed = CGRect(origin: .zero, size: CGSize(
            width: logicalSize.width * renderScale,
            height: logicalSize.height * renderScale
        ))
        guard let cgImage = nsImage.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            return nil
        }
        return RenderedHTML(image: cgImage, logicalSize: logicalSize)
    }

    private func loadHTML(_ document: String, in webView: WKWebView) async -> Bool {
        await withCheckedContinuation { continuation in
            self.loadContinuation = continuation
            webView.loadHTMLString(document, baseURL: nil)

            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.loadTimeoutSeconds))
                guard let self, let pending = self.loadContinuation else { return }
                self.loadContinuation = nil
                pending.resume(returning: false)
            }
        }
    }

    private func measureContentSize(in webView: WKWebView, isFragment: Bool) async -> CGSize {
        let js: String
        if isFragment {
            js = """
            const el = document.getElementById('__tei_html_root');
            if (!el) { return [320, 120]; }
            const r = el.getBoundingClientRect();
            return [Math.ceil(Math.max(r.width, el.scrollWidth)), Math.ceil(Math.max(r.height, el.scrollHeight))];
            """
        } else {
            js = """
            const body = document.body;
            const docEl = document.documentElement;
            const r = body ? body.getBoundingClientRect() : { width: 640, height: 400 };
            const w = Math.max(r.width, body ? body.scrollWidth : 0, docEl ? docEl.scrollWidth : 0);
            const h = Math.max(r.height, body ? body.scrollHeight : 0, docEl ? docEl.scrollHeight : 0);
            return [Math.ceil(w || 640), Math.ceil(h || 400)];
            """
        }

        let rawResult: Any? = try? await webView.callAsyncJavaScript(
            js,
            arguments: [:],
            in: nil,
            contentWorld: .defaultClient
        )
        if let arr = rawResult as? [NSNumber], arr.count == 2 {
            let w = CGFloat(arr[0].doubleValue)
            let h = CGFloat(arr[1].doubleValue)
            if w >= 4 && h >= 4 {
                return CGSize(width: w, height: h)
            }
        }
        return CGSize(width: 480, height: 240)
    }

    // MARK: - WKNavigationDelegate

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if isInitialLoadAllowed,
           navigationAction.navigationType == .other,
           navigationAction.request.url?.absoluteString == "about:blank" {
            isInitialLoadAllowed = false
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let pending = loadContinuation else { return }
        loadContinuation = nil
        pending.resume(returning: true)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let pending = loadContinuation else { return }
        loadContinuation = nil
        pending.resume(returning: false)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard let pending = loadContinuation else { return }
        loadContinuation = nil
        pending.resume(returning: false)
    }
}
