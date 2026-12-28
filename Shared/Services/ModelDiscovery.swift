import Foundation

private struct ModelPage: Decodable {
    struct Architecture: Decodable {
        let outputModalities: [String]?
    }
    struct TopProvider: Decodable {
        let maxCompletionTokens: Int?
    }
    struct Item: Decodable {
        let id: String?
        let name: String?
        let displayName: String?
        let created: Int?
        let contextWindow: Int?
        let maxOutputTokens: Int?
        let contextLength: Int?
        let maxInputTokens: Int?
        let maxTokens: Int?
        let inputTokenLimit: Int?
        let outputTokenLimit: Int?
        let supportedGenerationMethods: [String]?
        let supportedParameters: [String]?
        let outputModalities: [String]?
        let topProvider: TopProvider?
        let architecture: Architecture?

        func model(for provider: Provider) -> Model? {
            let google = provider == .google
            let identifier = google ? name?.replacing(/^models\//, with: "") : id
            guard let identifier, !identifier.isBlank else { return nil }
            if google, supportedGenerationMethods?.contains("generateContent") != true { return nil }
            if let formats = outputModalities ?? architecture?.outputModalities, !formats.contains("text") {
                return nil
            }
            if let supportedParameters, !supportedParameters.contains("tools") { return nil }

            // Several catalogs list images, speech, embedding and chat models together.
            let excluded = [
                "embedding", "moderation", "realtime", "image", "audio", "tts", "transcribe",
                "whisper", "sora", "davinci", "babbage", "rerank", "computer-use", "deep-research",
                "search-preview", "robotics", "-live-",
            ]
            let slug = identifier.lowercased()
            guard !excluded.contains(where: { slug.contains($0) }) else { return nil }
            let label = displayName ?? (google ? nil : name)
            let window = contextWindow ?? contextLength ?? maxInputTokens ?? inputTokenLimit
            let output = maxOutputTokens ?? maxTokens ?? outputTokenLimit ?? topProvider?.maxCompletionTokens
            return Model(
                provider: provider.rawValue, id: identifier, name: label,
                contextWindow: window, maxTokens: output)
        }
    }

    let data: [Item]?
    let models: [Item]?
    let hasMore: Bool?
    let lastId: String?
    let nextPageToken: String?

    func cursor(for provider: Provider) throws -> String? {
        if provider == .google { return nextPageToken }
        guard provider == .anthropic, hasMore == true else { return nil }
        guard let lastId, !lastId.isBlank else { throw URLError(.cannotParseResponse) }
        return lastId
    }
}

extension APIProviders {
    typealias Fetch = @Sendable (URLRequest) async throws -> Data

    func discover(_ provider: Provider, fetch: Fetch = ServiceClient.fetchCatalog) async throws -> [Model] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var models: [Model] = []
        var ids = Set<String>()
        var cursors = Set<String>()
        var cursor: String?
        repeat {
            try Task.checkCancellation()
            let request = try catalogRequest(provider, cursor: cursor)
            let page = try decoder.decode(ModelPage.self, from: await fetch(request))
            guard let items = provider == .google ? page.models : page.data else {
                throw URLError(.cannotParseResponse)
            }
            for item in items.sorted(by: { ($0.created ?? 0) > ($1.created ?? 0) }) {
                if let model = item.model(for: provider), ids.insert(model.id).inserted { models.append(model) }
            }
            cursor = try page.cursor(for: provider)
            if let cursor, !cursors.insert(cursor).inserted { throw URLError(.cannotParseResponse) }
        } while cursor != nil
        return models
    }

    private func catalogRequest(_ provider: Provider, cursor: String?) throws -> URLRequest {
        let endpoint: URL?
        switch provider {
        case .openai: endpoint = ServiceClient.api.appending(path: "models")
        case .deepseek: endpoint = URL(string: "https://api.deepseek.com/models")
        case .openrouter: endpoint = URL(string: "https://openrouter.ai/api/v1/models")
        case .anthropic: endpoint = URL(string: "https://api.anthropic.com/v1/models?limit=1000")
        case .google:
            endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000")
        case .compatible: endpoint = compatible?.base.appending(path: "models")
        case .codex: endpoint = nil
        }
        guard var url = endpoint, let key = provider == .compatible ? compatible?.key : keys[provider] else {
            throw AppError(localized("输入 API 密钥"))
        }
        if let cursor {
            url.append(queryItems: [
                URLQueryItem(name: provider == .google ? "pageToken" : "after_id", value: cursor)
            ])
        }
        if provider == .google {
            var request = URLRequest(url: url)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            return request
        }
        return ServiceClient.request(url: url, token: key, provider: provider)
    }
}

enum ModelListIssue: LocalizedError, Equatable {
    case accessDenied, unavailable, empty
    case other(String)

    var errorDescription: String? {
        switch self {
        case .accessDenied: localized("服务商拒绝读取模型列表。请检查 API 密钥和账号权限。")
        case .unavailable: localized("找不到模型列表，请检查服务地址。")
        case .empty: localized("服务商没有返回可用的对话模型。")
        case .other(let reason): reason
        }
    }

    var suggestsManualIDs: Bool { self == .unavailable || self == .empty }
}

extension ServiceClient {
    static func checkCatalog(_ response: URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 401, 403: throw ModelListIssue.accessDenied
        case 404, 405, 501: throw ModelListIssue.unavailable
        default: try check(response)
        }
    }

    static func fetchCatalog(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        try checkCatalog(response)
        return data
    }
}
