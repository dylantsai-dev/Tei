import Foundation

/// HTTP 传输抽象，便于单元测试注入离线桩响应而不发起真实外网请求。
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OCRError.invalidResponse
        }
        return (data, http)
    }
}

/// 百度 OAuth `access_token` 内存缓存管理器：
/// - 优先支持 `config.json` 中直接填写的 `accessToken`；
/// - 若填写 `apiKey` + `secretKey`，自动换取 token 并缓存至过期前 10 分钟，密钥变更或手动失效时自动重取。
public actor BaiduOCRTokenManager {
    private static let tokenEndpoint = "https://aip.baidubce.com/oauth/2.0/token"

    private struct CachedToken {
        let value: String
        let apiKey: String
        let secretKey: String
        let expiresAt: Date
    }

    private let transport: HTTPTransport
    private var cached: CachedToken?

    public init(transport: HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func resolveToken(for config: BaiduOCRSettings, forceRefresh: Bool = false) async throws -> String {
        let directToken = config.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let secretKey = config.secretKey.trimmingCharacters(in: .whitespacesAndNewlines)

        // 若用户显式配置了静态 accessToken 且非强制刷新（或未配置 key 对），直接使用
        if !directToken.isEmpty && (!forceRefresh || apiKey.isEmpty || secretKey.isEmpty) {
            return directToken
        }

        guard !apiKey.isEmpty, !secretKey.isEmpty else {
            throw OCRError.missingCredentials
        }

        if !forceRefresh,
           let cached,
           cached.apiKey == apiKey,
           cached.secretKey == secretKey,
           cached.expiresAt > Date().addingTimeInterval(600)
        {
            return cached.value
        }

        let fetched = try await fetchAccessToken(apiKey: apiKey, secretKey: secretKey)
        cached = fetched
        return fetched.value
    }

    public func invalidateCache() {
        cached = nil
    }

    private func fetchAccessToken(apiKey: String, secretKey: String) async throws -> CachedToken {
        guard let url = URL(string: Self.tokenEndpoint) else {
            throw OCRError.invalidEndpoint
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormURLEncoder.encodeForm([
            ("grant_type", "client_credentials"),
            ("client_id", apiKey),
            ("client_secret", secretKey),
        ])

        let data: Data
        do {
            let (respData, _) = try await transport.send(request)
            data = respData
        } catch let err as OCRError {
            throw err
        } catch {
            throw OCRError.networkError(error.localizedDescription)
        }

        struct TokenResponse: Decodable {
            let access_token: String?
            let expires_in: TimeInterval?
            let error: String?
            let error_description: String?
        }

        guard let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw OCRError.invalidResponse
        }

        if let token = decoded.access_token, !token.isEmpty {
            let ttl = max(60, decoded.expires_in ?? 2_592_000)
            return CachedToken(
                value: token,
                apiKey: apiKey,
                secretKey: secretKey,
                expiresAt: Date().addingTimeInterval(ttl)
            )
        }

        let msg = decoded.error_description ?? decoded.error ?? "Token request failed"
        throw OCRError.apiError(code: 110, message: msg)
    }
}
