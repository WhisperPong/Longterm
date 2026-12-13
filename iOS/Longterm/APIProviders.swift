import Foundation

extension Provider {
    // The mobile session and its saved model choices predate the shared Provider enum.
    var modelKey: String { self == .codex ? "chatgpt" : rawValue }

    var inferenceURL: URL? {
        switch self {
        case .codex, .openai: ServiceClient.api.appending(path: "responses")
        case .anthropic: URL(string: "https://api.anthropic.com/v1/messages")
        case .google: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        case .deepseek: URL(string: "https://api.deepseek.com/chat/completions")
        case .openrouter: URL(string: "https://openrouter.ai/api/v1/chat/completions")
        case .compatible: nil
        }
    }
}

extension Model {
    var service: Provider? { provider == "chatgpt" ? .codex : Provider(rawValue: provider) }
}

struct APIProviders {
    var keys: [Provider: String] = [:]
    var compatible: CompatibleAPI?
    private var catalog: [Model] = []

    mutating func loadCatalog(bundle: Bundle = .main) throws {
        guard let url = bundle.url(forResource: "ProviderModels", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        catalog = try JSONDecoder().decode([Model].self, from: Data(contentsOf: url))
    }

    var models: [Model] {
        let presets = catalog.filter { model in model.service.map { keys[$0] != nil } == true }
        let custom = compatible?.modelIDs.map { Model(provider: Provider.compatible.rawValue, id: $0) } ?? []
        return presets + custom
    }

    func connected(_ provider: Provider) -> Bool {
        provider == .compatible ? compatible != nil : keys[provider] != nil
    }

    func request(for model: Model, body: Data) throws -> URLRequest {
        guard let provider = model.service else { throw AppError(localized("选择模型")) }
        if provider == .compatible, let compatible {
            return ServiceClient.request(
                url: compatible.base.appending(path: "chat/completions"), token: compatible.key, body: body)
        }
        guard let url = provider.inferenceURL, let key = keys[provider] else {
            throw AppError(localized("选择模型"))
        }
        return ServiceClient.request(url: url, token: key, body: body, provider: provider)
    }
}
