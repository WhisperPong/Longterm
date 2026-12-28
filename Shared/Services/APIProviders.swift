import Foundation

extension Provider {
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
    var service: Provider? { Provider(rawValue: provider) }
}

struct APIProviders {
    var keys: [Provider: String] = [:]
    var compatible: CompatibleAPI?
    private var catalog: [Model] = []
    private var live: [Provider: [Model]] = [:]

    mutating func setCatalog(_ models: [Model]?, for provider: Provider) {
        let metadata = Dictionary(
            uniqueKeysWithValues: catalog.filter { $0.service == provider }.map { ($0.id, $0) })
        live[provider] = models?.map { model in
            guard let known = metadata[model.id] else { return model }
            var result = model
            result.contextWindow = model.contextWindow ?? known.contextWindow
            result.maxTokens = model.maxTokens ?? known.maxTokens
            result.name = model.name ?? known.name
            return result
        }
    }

    mutating func loadCatalog(bundle: Bundle = .appResources) throws {
        guard let url = bundle.url(forResource: "ProviderModels", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        catalog = try JSONDecoder().decode([Model].self, from: Data(contentsOf: url))
    }

    var models: [Model] {
        Provider.apiProviders.filter(connected).flatMap { provider in
            var models = live[provider] ?? catalog.filter { $0.service == provider }
            guard provider == .compatible, let compatible else { return models }
            let discovered = Set(models.map(\.id))
            for id in compatible.modelIDs where !discovered.contains(id) {
                models.append(Model(provider: provider.rawValue, id: id))
            }
            for i in models.indices { models[i].serverID = compatible.serverID }
            return models
        }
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
