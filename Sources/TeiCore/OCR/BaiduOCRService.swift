import CoreGraphics
import Foundation

/// 百度通用文字识别高精度客户端：
/// 同时支持 `accurate`（高精度含位置版，返回每行 `location` 坐标）与 `accurate_basic`（高精度纯文字版），
/// 内置 token 缓存、过期（110/111）自动刷新重试一次、坐标逆映射与可选段落重组。
public struct BaiduOCRService: OCRService {
    private static let accurateEndpoint = "https://aip.baidubce.com/rest/2.0/ocr/v1/accurate"
    private static let accurateBasicEndpoint = "https://aip.baidubce.com/rest/2.0/ocr/v1/accurate_basic"
    private static let tokenExpiredCodes: Set<Int> = [110, 111]

    private let transport: HTTPTransport
    private let tokenManager: BaiduOCRTokenManager

    public init(
        transport: HTTPTransport = URLSessionHTTPTransport(),
        tokenManager: BaiduOCRTokenManager? = nil
    ) {
        self.transport = transport
        self.tokenManager = tokenManager ?? BaiduOCRTokenManager(transport: transport)
    }

    public func recognize(image: CGImage, settings: OCRSettings) async throws -> OCRResult {
        let baidu = settings.baidu
        let payload = try await Task.detached(priority: .userInitiated) {
            try OCRImageEncoder.encodePayload(from: image)
        }.value

        let token = try await tokenManager.resolveToken(for: baidu, forceRefresh: false)
        do {
            return try await performOCRRequest(
                payload: payload,
                token: token,
                config: baidu
            )
        } catch OCRError.apiError(let code, _)
            where Self.tokenExpiredCodes.contains(code)
            && !baidu.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baidu.secretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            await tokenManager.invalidateCache()
            let refreshed = try await tokenManager.resolveToken(for: baidu, forceRefresh: true)
            return try await performOCRRequest(
                payload: payload,
                token: refreshed,
                config: baidu
            )
        }
    }

    private func performOCRRequest(
        payload: EncodedOCRImage,
        token: String,
        config: BaiduOCRSettings
    ) async throws -> OCRResult {
        let baseURL = config.endpoint == .accurateBasic
            ? Self.accurateBasicEndpoint
            : Self.accurateEndpoint
        var components = URLComponents(string: baseURL)
        components?.queryItems = [URLQueryItem(name: "access_token", value: token)]
        guard let url = components?.url else {
            throw OCRError.invalidEndpoint
        }

        var formItems: [(String, String)] = [
            ("image", payload.base64),
            ("language_type", config.languageType.isEmpty ? "auto_detect" : config.languageType),
        ]
        if config.detectDirection {
            formItems.append(("detect_direction", "true"))
        }
        if config.paragraph {
            formItems.append(("paragraph", "true"))
        }
        if config.multidirectionalRecognize {
            formItems.append(("multidirectional_recognize", "true"))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormURLEncoder.encodeForm(formItems)

        let data: Data
        do {
            let (respData, _) = try await transport.send(request)
            data = respData
        } catch let err as OCRError {
            throw err
        } catch {
            throw OCRError.networkError(error.localizedDescription)
        }

        return try Self.parseResponse(
            data,
            useParagraphs: config.paragraph,
            payload: payload
        )
    }

    public static func parseResponse(
        _ data: Data,
        useParagraphs: Bool = false,
        payload: EncodedOCRImage? = nil
    ) throws -> OCRResult {
        struct LocationBox: Decodable {
            let left: Double
            let top: Double
            let width: Double
            let height: Double
        }
        struct WordItem: Decodable {
            let words: String?
            let location: LocationBox?
        }
        struct ParagraphItem: Decodable {
            let words_result_idx: [Int]?
        }
        struct BaiduResponse: Decodable {
            let error_code: Int?
            let error_msg: String?
            let words_result: [WordItem]?
            let paragraphs_result: [ParagraphItem]?
        }

        guard let decoded = try? JSONDecoder().decode(BaiduResponse.self, from: data) else {
            throw OCRError.invalidResponse
        }

        if let errorCode = decoded.error_code {
            throw OCRError.apiError(code: errorCode, message: decoded.error_msg ?? "Unknown API error")
        }

        let parsedLines: [OCRTextLine] = (decoded.words_result ?? []).compactMap { item in
            guard let words = item.words else { return nil }
            let mappedRect: CGRect?
            if let loc = item.location {
                let raw = CGRect(x: loc.left, y: loc.top, width: loc.width, height: loc.height)
                mappedRect = payload?.mapLocationToOriginal(raw) ?? raw
            } else {
                mappedRect = nil
            }
            return OCRTextLine(words: words, location: mappedRect)
        }

        let imageSize = payload?.originalSize ?? .zero
        guard !parsedLines.isEmpty else {
            return OCRResult(text: "", lines: [], imagePixelSize: imageSize)
        }

        if useParagraphs, let paragraphs = decoded.paragraphs_result, !paragraphs.isEmpty {
            var grouped: [String] = []
            for p in paragraphs {
                let idxs = p.words_result_idx ?? []
                let chunk = idxs.compactMap { idx in
                    (idx >= 0 && idx < parsedLines.count) ? parsedLines[idx].words : nil
                }
                if !chunk.isEmpty {
                    grouped.append(chunk.joined(separator: "\n"))
                }
            }
            if !grouped.isEmpty {
                return OCRResult(
                    text: grouped.joined(separator: "\n\n"),
                    lines: parsedLines,
                    imagePixelSize: imageSize
                )
            }
        }

        return OCRResult(
            text: parsedLines.map(\.words).joined(separator: "\n"),
            lines: parsedLines,
            imagePixelSize: imageSize
        )
    }
}
