import CoreGraphics
import Foundation

/// 单行文字识别结果（含可选图像像素坐标，左上原点，对应原始 CGImage 尺寸）。
public struct OCRTextLine: Sendable, Equatable {
    public let words: String
    /// 图像左上原点像素坐标（仅 `accurate` 含位置版返回，`accurate_basic` 为 nil）。
    public let location: CGRect?

    public init(words: String, location: CGRect? = nil) {
        self.words = words
        self.location = location
    }
}

public struct OCRResult: Sendable, Equatable {
    public let text: String
    public let lines: [OCRTextLine]
    public let imagePixelSize: CGSize

    public var lineCount: Int { lines.count }

    public var hasLocations: Bool {
        lines.contains { $0.location != nil }
    }

    public init(text: String, lines: [OCRTextLine], imagePixelSize: CGSize = .zero) {
        self.text = text
        self.lines = lines
        self.imagePixelSize = imagePixelSize
    }
}

public enum OCRError: LocalizedError, Sendable, Equatable {
    case missingCredentials
    case imageEncodingFailed
    case invalidEndpoint
    case networkError(String)
    case apiError(code: Int, message: String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return L10n.string(.errorOCRInvalidCredentials)
        case .imageEncodingFailed:
            return L10n.string(.errorOCRImageEncodingFailed)
        case .invalidEndpoint:
            return L10n.string(.errorOCRInvalidCredentials)
        case .networkError(let detail):
            return L10n.format(.errorOCRNetworkFailed, detail)
        case .apiError(let code, let message):
            return L10n.format(.errorOCRAPIError, code, message)
        case .invalidResponse:
            return L10n.format(.errorOCRNetworkFailed, "Invalid JSON")
        }
    }
}

/// 可扩展文字识别引擎协议：先接入百度高精度版（含位置/纯文字双模式），后续可平级扩展其他引擎。
public protocol OCRService: Sendable {
    func recognize(image: CGImage, settings: OCRSettings) async throws -> OCRResult
}

/// 严格遵循 RFC 3986 的 `application/x-www-form-urlencoded` 编码器。
/// 注意：Foundation 的 `.urlQueryAllowed` 不会转义 Base64 中的 `+`、`/`、`=`，直接用于表单提交会导致百度报 216201 图片格式错误。
public enum FormURLEncoder {
    private static let allowed: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return set
    }()

    public static func encodeValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    public static func encodeForm(_ items: [(String, String)]) -> Data {
        let body = items
            .map { "\(encodeValue($0.0))=\(encodeValue($0.1))" }
            .joined(separator: "&")
        return Data(body.utf8)
    }
}
