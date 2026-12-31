import AppKit
import CoreGraphics
import Foundation
import os
import Testing
@testable import TeiCore

@Suite("BaiduOCRService Tests")
struct BaiduOCRServiceTests {
    private final class StubTransport: HTTPTransport, @unchecked Sendable {
        typealias Handler = @Sendable (URLRequest) -> Data
        private let lock = OSAllocatedUnfairLock<[Handler]>(initialState: [])
        private let recordedLock = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])

        init(handlers: [Handler]) {
            lock.withLock { $0 = handlers }
        }

        var recordedRequests: [URLRequest] {
            recordedLock.withLock { $0 }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            recordedLock.withLock { $0.append(request) }
            let handler = lock.withLock { queue -> Handler? in
                guard !queue.isEmpty else { return nil }
                return queue.removeFirst()
            }
            let data = handler?(request) ?? Data()
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (data, response)
        }
    }

    private static func makeSampleImage(width: Int, height: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(colorSpace: space, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(colorSpace: space, components: [0.1, 0.1, 0.1, 1])!)
        ctx.fill(CGRect(x: 2, y: 2, width: max(1, width - 4), height: max(1, height - 4)))
        return ctx.makeImage()!
    }

    @Test("FormURLEncoder 严格转义 Base64 中的 + / =，避免百度表单解析为 216201")
    func formEncoderEscapesBase64SpecialCharacters() {
        let encoded = FormURLEncoder.encodeValue("ab+cd/ef==")
        #expect(encoded == "ab%2Bcd%2Fef%3D%3D")

        let form = String(decoding: FormURLEncoder.encodeForm([("image", "a+b/c="), ("language_type", "auto_detect")]), as: UTF8.self)
        #expect(form == "image=a%2Bb%2Fc%3D&language_type=auto_detect")
    }

    @Test("小于 15px 的极小图片自动补齐尺寸，并精确逆映射 location 回原图坐标")
    func encoderPadsTinyImagesAndMapsLocationsBack() throws {
        let tiny = Self.makeSampleImage(width: 9, height: 11)
        let payload = try OCRImageEncoder.encodePayload(from: tiny)
        #expect(payload.encodedSize.width == 15)
        #expect(payload.encodedSize.height == 15)
        #expect(payload.padOffsetX == 3)
        #expect(payload.padOffsetY == 2)

        let mapped = payload.mapLocationToOriginal(CGRect(x: 4, y: 3, width: 6, height: 8))
        #expect(mapped == CGRect(x: 1, y: 1, width: 6, height: 8))
    }

    @Test("支持解析高精度含位置版 accurate（含 location 与段落）与纯文字版 accurate_basic")
    func parsesAccurateWithLocationsAndParagraphs() throws {
        let json = """
        {
          "log_id": 1390584857033179136,
          "words_result_num": 3,
          "words_result": [
            { "words": "第一行", "location": { "left": 54, "top": 19, "width": 119, "height": 46 } },
            { "words": "第二行", "location": { "left": 54, "top": 85, "width": 206, "height": 37 } },
            { "words": "第二段", "location": { "left": 54, "top": 160, "width": 180, "height": 37 } }
          ],
          "paragraphs_result": [
            { "words_result_idx": [0, 1] },
            { "words_result_idx": [2] }
          ]
        }
        """

        let withParagraphs = try BaiduOCRService.parseResponse(Data(json.utf8), useParagraphs: true)
        #expect(withParagraphs.text == "第一行\n第二行\n\n第二段")
        #expect(withParagraphs.lineCount == 3)
        #expect(withParagraphs.hasLocations == true)
        #expect(withParagraphs.lines[0].location == CGRect(x: 54, y: 19, width: 119, height: 46))

        let basicJson = """
        {
          "log_id": 1390582998516105216,
          "words_result_num": 2,
          "words_result": [
            { "words": "OCR" },
            { "words": "百度通用文字识别高精度版" }
          ]
        }
        """
        let basic = try BaiduOCRService.parseResponse(Data(basicJson.utf8), useParagraphs: false)
        #expect(basic.text == "OCR\n百度通用文字识别高精度版")
        #expect(basic.hasLocations == false)
    }

    @Test("自动换取并缓存 access_token，遇到 110 过期错误自动刷新重试一次")
    func fetchesCachesAndAutoRefreshesExpiredToken() async throws {
        let transport = StubTransport(handlers: [
            // 1. 首次换取 token
            { _ in Data(#"{"access_token":"tok_old","expires_in":2592000}"#.utf8) },
            // 2. 首次请求 OCR 遇到 110 token 失效
            { _ in Data(#"{"error_code":110,"error_msg":"Access token invalid"}"#.utf8) },
            // 3. 自动重新换取新 token
            { _ in Data(#"{"access_token":"tok_new","expires_in":2592000}"#.utf8) },
            // 4. 自动重试 OCR 成功
            { _ in Data(#"{"words_result":[{"words":"Tei OCR OK","location":{"left":10,"top":12,"width":80,"height":24}}]}"#.utf8) },
        ])

        let service = BaiduOCRService(transport: transport)
        let settings = OCRSettings(
            provider: .baidu,
            autoCopyResult: true,
            showResultPanel: true,
            baidu: BaiduOCRSettings(
                endpoint: .accurate,
                apiKey: "test_ak",
                secretKey: "test_sk"
            )
        )

        let image = Self.makeSampleImage(width: 120, height: 48)
        let result = try await service.recognize(image: image, settings: settings)

        #expect(result.text == "Tei OCR OK")
        #expect(result.hasLocations == true)
        #expect(transport.recordedRequests.count == 4)
        #expect(transport.recordedRequests[1].url?.path == "/rest/2.0/ocr/v1/accurate")
        #expect(transport.recordedRequests[1].url?.query?.contains("access_token=tok_old") == true)
        #expect(transport.recordedRequests[3].url?.query?.contains("access_token=tok_new") == true)
    }

    @Test("未配置任何凭证时直接抛出 missingCredentials 不发网络请求")
    func throwsMissingCredentialsWithoutNetworkCall() async {
        let transport = StubTransport(handlers: [])
        let service = BaiduOCRService(transport: transport)
        let image = Self.makeSampleImage(width: 40, height: 40)

        await #expect(throws: OCRError.missingCredentials) {
            _ = try await service.recognize(image: image, settings: .default)
        }
        #expect(transport.recordedRequests.isEmpty)
        #expect(OCRSettings.default.autoCopyResult == true)
        #expect(OCRSettings.default.showResultPanel == false)
    }

    @MainActor
    private static func allDescendants(of view: NSView) -> [NSView] {
        var result: [NSView] = [view]
        for child in view.subviews {
            result.append(contentsOf: allDescendants(of: child))
        }
        return result
    }

    /// 跳过 `NSTextView` 内部 TextKit 2 私有子视图（离屏首次显示前由系统延迟布局），其余全部节点严格检查零布局歧义。
    @MainActor
    private static func layoutCheckedDescendants(of view: NSView) -> [NSView] {
        var result: [NSView] = [view]
        if view is NSTextView {
            return result
        }
        for child in view.subviews {
            result.append(contentsOf: layoutCheckedDescendants(of: child))
        }
        return result
    }

    @Test("OCR 设置弹窗与结果浮窗均可正常初始化且无互斥 collectionBehavior")
    @MainActor
    func ocrPanelsInstantiateWithoutInvalidCollectionBehavior() {
        _ = NSApplication.shared

        let settingsPanel = OCRSettingsPanel(
            settings: .default,
            continuesOCR: false,
            onSave: { _ in },
            onClose: {}
        )
        #expect(settingsPanel.frame.width > 0)
        #expect(settingsPanel.frame.height > 0)
        #expect(settingsPanel.canBecomeKey)
        #expect(!(settingsPanel.collectionBehavior.contains(.canJoinAllSpaces)
                  && settingsPanel.collectionBehavior.contains(.moveToActiveSpace)))
        settingsPanel.close()

        let sample = Self.makeSampleImage(width: 80, height: 40)
        let result = OCRResult(
            text: "Hello Tei",
            lines: [OCRTextLine(words: "Hello Tei", location: CGRect(x: 4, y: 6, width: 60, height: 20))],
            imagePixelSize: CGSize(width: 80, height: 40)
        )
        let resultPanel = OCRResultPanel(
            image: sample,
            result: result,
            anchorPoint: CGPoint(x: 300, y: 300),
            onCopyText: { _ in }
        )
        #expect(resultPanel.frame.width > 0)
        #expect(resultPanel.frame.height > 0)
        #expect(!(resultPanel.collectionBehavior.contains(.canJoinAllSpaces)
                  && resultPanel.collectionBehavior.contains(.moveToActiveSpace)))
        resultPanel.close()
    }

    @Test("OCR 与长截屏液态玻璃面板关闭窗口阴影、使用留白穿透容器、无 NSSecureTextField 且无 Auto Layout 歧义")
    @MainActor
    func ocrAndScrollGlassPanelsHaveNoWindowShadowOrLayoutAmbiguity() throws {
        _ = NSApplication.shared

        let settingsPanel = OCRSettingsPanel(
            settings: .default,
            continuesOCR: false,
            onSave: { _ in },
            onClose: {}
        )
        defer { settingsPanel.close() }

        #expect(settingsPanel.hasShadow == false)
        let settingsContainer = try #require(settingsPanel.contentView as? GlassPanelContainerView)
        settingsContainer.layoutSubtreeIfNeeded()

        #expect(settingsContainer.shadowPadding == 24)
        #expect(settingsContainer.visibleSurfaceFrame.size == CGSize(width: 448, height: 392))
        #expect(settingsPanel.frame.size == CGSize(width: 448 + 48, height: 392 + 48))

        // 透明阴影留白区命中穿透，玻璃卡片内部正常命中
        let settingsBounds = settingsContainer.bounds
        #expect(settingsContainer.hitTest(NSPoint(x: 4, y: 4)) == nil)
        #expect(settingsContainer.hitTest(NSPoint(x: settingsBounds.maxX - 4, y: 4)) == nil)
        #expect(settingsContainer.hitTest(NSPoint(x: 4, y: settingsBounds.maxY - 4)) == nil)
        #expect(settingsContainer.hitTest(NSPoint(x: settingsBounds.maxX - 4, y: settingsBounds.maxY - 4)) == nil)
        #expect(settingsContainer.hitTest(NSPoint(x: settingsBounds.midX, y: settingsBounds.midY)) != nil)

        // 不含任何 NSSecureTextField，且所有子视图零 Auto Layout 歧义
        let settingsViews = Self.allDescendants(of: settingsContainer)
        #expect(settingsViews.allSatisfy { !($0 is NSSecureTextField) })
        let ambiguousSettingsViews = Self.layoutCheckedDescendants(of: settingsContainer).filter(\.hasAmbiguousLayout)
        #expect(ambiguousSettingsViews.isEmpty)

        // OCRResultPanel 验证
        let sample = Self.makeSampleImage(width: 120, height: 60)
        let result = OCRResult(
            text: "Hello Tei OCR",
            lines: [OCRTextLine(words: "Hello Tei OCR", location: CGRect(x: 8, y: 10, width: 90, height: 24))],
            imagePixelSize: CGSize(width: 120, height: 60)
        )
        let resultPanel = OCRResultPanel(
            image: sample,
            result: result,
            anchorPoint: CGPoint(x: 400, y: 400),
            onCopyText: { _ in }
        )
        defer { resultPanel.close() }

        #expect(resultPanel.hasShadow == false)
        let resultContainer = try #require(resultPanel.contentView as? GlassPanelContainerView)
        resultContainer.layoutSubtreeIfNeeded()
        #expect(resultContainer.shadowPadding == 24)
        #expect(resultContainer.hitTest(NSPoint(x: 4, y: 4)) == nil)
        #expect(resultContainer.hitTest(NSPoint(x: resultContainer.bounds.midX, y: resultContainer.bounds.midY)) != nil)
        let ambiguousResultViews = Self.layoutCheckedDescendants(of: resultContainer).filter(\.hasAmbiguousLayout)
        #expect(ambiguousResultViews.isEmpty)

        // ScrollPreviewPanel & ScrollControlBarPanel 验证
        let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let captureRect = CGRect(x: 200, y: 200, width: 400, height: 320)
        let previewPanel = ScrollPreviewPanel(captureRectInScreen: captureRect, screenFrame: screenFrame)
        defer { previewPanel.close() }
        #expect(previewPanel.hasShadow == false)
        let previewContainer = try #require(previewPanel.contentView as? GlassPanelContainerView)
        previewContainer.layoutSubtreeIfNeeded()
        #expect(previewContainer.shadowPadding == 20)
        #expect(previewContainer.hitTest(NSPoint(x: 4, y: 4)) == nil)
        #expect(previewContainer.hitTest(NSPoint(x: previewContainer.bounds.midX, y: previewContainer.bounds.midY)) != nil)

        let controlPanel = ScrollControlBarPanel(
            captureRectInScreen: captureRect,
            screenFrame: screenFrame,
            callbacks: .init(onToggleAutoScroll: {}, onPin: {}, onCopy: {}, onCancel: {})
        )
        defer { controlPanel.close() }
        #expect(controlPanel.hasShadow == false)
        let controlContainer = try #require(controlPanel.contentView as? GlassPanelContainerView)
        controlContainer.layoutSubtreeIfNeeded()
        #expect(controlContainer.shadowPadding == 12)
        #expect(controlContainer.hitTest(NSPoint(x: 2, y: 2)) == nil)
        #expect(controlContainer.hitTest(NSPoint(x: controlContainer.bounds.midX, y: controlContainer.bounds.midY)) != nil)
    }

    @Test("自定义脱敏密钥输入框完整保留真实原始 Secret Key，切换明暗文与保存均不失真")
    @MainActor
    func maskedSecretInputPreservesExactRawValue() throws {
        _ = NSApplication.shared

        let field = MaskedSecretTextField()
        let baseField: NSTextField = field
        #expect(!(baseField is NSSecureTextField))
        field.secretValue = "sk_initial_123"
        #expect(field.isSecretVisible == false)
        #expect(field.stringValue == String(repeating: "•", count: 14))
        #expect(field.secretValue == "sk_initial_123")

        // 脱敏态下局部替换（模拟选中替换或粘贴）
        let editResult = field.applyEdit(in: NSRange(location: 3, length: 7), replacement: "live")
        #expect(field.secretValue == "sk_live_123")
        #expect(field.stringValue == String(repeating: "•", count: 11))
        #expect(editResult.newCaretLocation == 7)

        // 切换明文与再隐藏，均保持原始值完整
        field.isSecretVisible = true
        #expect(field.stringValue == "sk_live_123")
        #expect(field.secretValue == "sk_live_123")
        field.isSecretVisible = false
        #expect(field.stringValue == String(repeating: "•", count: 11))
        #expect(field.secretValue == "sk_live_123")

        // 集成 OCRSettingsPanel：自定义 fieldEditor、眼标切换与保存输出真实 Secret Key
        var initial = OCRSettings.default
        initial.baidu.apiKey = "ak_demo"
        initial.baidu.secretKey = "raw_secret_key_xyz"

        var saved: OCRSettings?
        let panel = OCRSettingsPanel(
            settings: initial,
            continuesOCR: true,
            onSave: { saved = $0 },
            onClose: {}
        )
        defer { panel.close() }

        #expect(panel.secretKeyField.stringValue == String(repeating: "•", count: "raw_secret_key_xyz".count))
        #expect(panel.secretKeyField.secretValue == "raw_secret_key_xyz")

        let editor = try #require(panel.fieldEditor(true, for: panel.secretKeyField) as? MaskedSecretFieldEditor)
        editor.string = panel.secretKeyField.stringValue
        let handled = editor.shouldChangeText(
            inRanges: [NSValue(range: NSRange(location: 0, length: 3))],
            replacementStrings: ["new"]
        )
        #expect(handled == false)
        #expect(panel.secretKeyField.secretValue == "new_secret_key_xyz")
        #expect(editor.string == String(repeating: "•", count: "new_secret_key_xyz".count))

        // 反复切换可见性后保存，必须拿到真实未脱敏密钥
        panel.toggleSecretVisibility()
        #expect(panel.secretKeyField.stringValue == "new_secret_key_xyz")
        panel.toggleSecretVisibility()
        #expect(panel.secretKeyField.stringValue == String(repeating: "•", count: "new_secret_key_xyz".count))

        panel.saveOCRSettings()
        #expect(saved?.baidu.apiKey == "ak_demo")
        #expect(saved?.baidu.secretKey == "new_secret_key_xyz")
    }
}
