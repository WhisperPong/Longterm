import Foundation
import Security

enum CredentialStore {
    private static func query(_ account: String) -> [String: Any] {
        let service = Bundle.main.bundleIdentifier ?? "app.longterm"
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func read<T: Decodable>(_ account: String) throws -> T? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else {
            throw AppError(localized("无法访问钥匙串。"))
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func write(_ value: some Encodable, account: String) throws {
        let request = query(account)
        let data = try JSONEncoder().encode(value)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(request as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(request.merging(update) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AppError(localized("无法访问钥匙串。")) }
    }

    static func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AppError(localized("无法访问钥匙串。"))
        }
    }
}

struct CompatibleAPI: Codable {
    let base: URL
    // Older configurations and their saved model choices both have a nil ID.
    let serverID: UUID?
    let key: String
    let modelIDs: [String]

    func matchesAddress(_ address: String) -> Bool {
        address.trimmingCharacters(in: .whitespacesAndNewlines) == base.absoluteString
    }

    static func parseModelIDs(_ models: String) -> [String] {
        var seen = Set<String>()
        return models.split { $0 == "," || $0 == "，" || $0.isWhitespace }
            .map(String.init).filter { seen.insert($0).inserted }
    }

    private static func allowed(_ parts: URLComponents, host: String) -> Bool {
        #if os(macOS)
            if parts.scheme?.lowercased() == "http" {
                return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
            }
        #endif
        return parts.scheme?.lowercased() == "https"
    }

    init(address: String, key: String, models: String, existing: CompatibleAPI? = nil) throws {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
            let host = parts.host, !host.isEmpty, Self.allowed(parts, host: host),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            let url = parts.url
        else { throw AppError(localized("请填写不含密钥的 HTTPS 服务地址。")) }
        base = url
        serverID = existing?.base == url ? existing?.serverID : UUID()
        // Reuse a stored key for model list edits only at the same destination.
        if key.isBlank, let existing, existing.matchesAddress(address) {
            self.key = existing.key
        } else {
            self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !self.key.isEmpty else { throw AppError(localized("输入 API 密钥")) }
        modelIDs = Self.parseModelIDs(models)
    }
}

struct ModelCatalog: Decodable {
    struct Item: Decodable {
        let slug: String
        let displayName: String?
        let visibility: String

        var contextWindow: Int?

        enum CodingKeys: String, CodingKey {
            case slug, visibility
            case displayName = "display_name"
            case contextWindow = "context_window"
        }
    }
    let models: [Item]
    var visible: [Model] {
        var seen = Set<String>()
        return models.filter { $0.visibility == "list" && !$0.slug.isBlank && seen.insert($0.slug).inserted }
            .map { Model(provider: "chatgpt", id: $0.slug, name: $0.displayName, contextWindow: $0.contextWindow) }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum ServiceClient {
    static let api = URL(string: "https://api.openai.com/v1")!
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
    static let session = makeSession(resourceTimeout: 180)
    // A detailed course may stream for several minutes. Keep the same idle timeout for stalled requests.
    private static let streamingSession = makeSession(resourceTimeout: 600)

    private static func makeSession(resourceTimeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = resourceTimeout
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    static func request(
        url: URL, token: String, body: Data? = nil, provider: Provider = .compatible
    ) -> URLRequest {
        var request = URLRequest(url: url)
        if provider == .anthropic {
            request.setValue(token, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        }
        return request
    }

    static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        switch http.statusCode {
        case 200..<300: return
        case 401, 403: throw AppError(localized("无法访问此服务，请重新登录或检查密钥。"))
        case 429: throw AppError(localized("请求受限，请检查用量或稍后重试。"))
        case 500, 502, 503, 504:
            throw AppError(String(format: localized("模型服务暂时不可用（%d），请稍后重试。"), http.statusCode))
        default: throw AppError(String(format: localized("服务请求失败（%d）。"), http.statusCode))
        }
    }

    static func catalog(token: String) async throws -> [Model] {
        let (data, response) = try await session.data(
            for: request(url: api.appending(path: "models"), token: token))
        try check(response)
        return try JSONDecoder().decode(ModelCatalog.self, from: data).visible
    }

    @AgentActor
    static func stream(_ request: URLRequest, receive: @AgentActor (String) throws -> Bool) async throws {
        let (bytes, response) = try await streamingSession.bytes(for: request)
        try check(response)
        var count = 0
        for try await line in bytes.lines where line.hasPrefix("data:") {
            try Task.checkCancellation()
            let data = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { break }
            if data.isEmpty { continue }
            count += data.utf8.count
            guard count <= 8_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            if data.contains("subscription_sharing_usage_limit_exceeded")
                || data.contains("subscription_sharing_usage_unavailable")
            {
                throw AppError(localized("ChatGPT 额度暂时不可用，请查看用量。"))
            }
            if try receive(data) { return }
        }
        throw AppError(localized("模型回复不完整，请重试。"))
    }
}
