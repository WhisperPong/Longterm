import Combine
import Foundation

@MainActor
final class ModelProviders: ObservableObject {
    struct LoginPage: Identifiable {
        let id = UUID()
        let url: URL
    }

    @Published private(set) var api = APIProviders() {
        didSet { models = catalog + api.models }
    }
    @Published private(set) var registration = ChatGPTRegistration()
    @Published private(set) var catalog: [Model] = [] {
        didSet { models = catalog + api.models }
    }
    // Both inputs publish changes. Combine the lists when they change, not on each keystroke.
    private(set) var models: [Model] = []
    @Published private(set) var browser: LoginPage?
    @Published private(set) var busy = false
    @Published private(set) var allowed: [UUID: Set<String>] = [:]
    @Published var error: String?

    @Published private(set) var catalogErrors: [Provider: ModelListIssue] = [:]
    @Published private var catalogRequests: [Provider: UUID] = [:]
    private let catalogDirectory: URL
    private let fetch: APIProviders.Fetch
    private var lastRequest: [Provider: Date] = [:]

    init(
        catalogDirectory: URL = URL.cachesDirectory.appending(path: "Longterm/Models"),
        fetch: @escaping APIProviders.Fetch = ServiceClient.fetchCatalog
    ) {
        self.catalogDirectory = catalogDirectory
        self.fetch = fetch
    }

    private var login: Task<Void, Never>?
    private var refreshing: Task<ChatGPTRegistration, Error>?

    var connected: Bool { registration.session != nil }
    var canInfer: Bool { registration.session?.canInfer == true }
    var setupTitle: String { models.isEmpty ? localized("连接模型") : localized("选择模型") }
    var setupHint: String {
        if !models.isEmpty { return localized("选好模型后就能发送，输入的内容会保留。") }
        if refreshingModels { return localized("正在获取模型…") }
        if let error { return error }
        if connected || !catalogErrors.isEmpty {
            return localized("暂无可用模型，请检查服务商设置。")
        }
        return localized("发送前需要登录 ChatGPT 或填写 API 密钥。")
    }

    func load() async {
        do {
            var loaded = APIProviders()
            try loaded.loadCatalog()
            for provider in Provider.apiProviders where provider != .compatible {
                loaded.keys[provider] = try CredentialStore.read(provider.rawValue)
            }
            loaded.compatible = try CredentialStore.read(Provider.compatible.rawValue)
            restoreAPI(loaded)
            if let saved: ChatGPTRegistration = try CredentialStore.read("chatgpt") { registration = saved }
            if canInfer { catalog = cached(.codex) ?? [] }
            await refreshModels()
        } catch { self.error = error.localizedDescription }
    }

    func selected(in library: Library) -> Model? {
        Model.selected(in: library, from: models, account: Provider.codex.rawValue)
    }

    func destination(_ model: Model) -> String {
        switch model.service {
        case .codex: "OpenAI · ChatGPT"
        case .compatible: api.compatible?.base.absoluteString ?? Provider.compatible.name
        case .some(let service): service.name
        case nil: model.provider
        }
    }

    func allow(_ model: Model, in plan: UUID) {
        guard requiresSendConfirmation(for: model, in: plan) else { return }
        allowed[plan, default: []].insert(destination(model))
    }

    func requiresSendConfirmation(for model: Model, in plan: UUID) -> Bool {
        // Only these two services use the built-in OpenAI endpoint. A compatible
        // server can offer the same model IDs at a different destination.
        switch model.service {
        case .codex, .openai: false
        default: allowed[plan]?.contains(destination(model)) != true
        }
    }

    func revokePermissions() { allowed.removeAll() }
    func revokePermissions(for plan: UUID) { allowed[plan] = nil }

    func saveAPI(_ provider: Provider, address: String, key: String, models: String) throws {
        if provider == .compatible {
            let config = try CompatibleAPI(address: address, key: key, models: models, existing: api.compatible)
            try CredentialStore.write(config, account: provider.rawValue)
            if api.compatible?.base != config.base || api.compatible?.key != config.key { forgetModels(provider) }
            api.compatible = config
        } else {
            let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, provider != .codex else { throw AppError(localized("输入 API 密钥")) }
            try CredentialStore.write(key, account: provider.rawValue)
            if api.keys[provider] != key { forgetModels(provider) }
            api.keys[provider] = key
        }
        revokePermissions()
        error = nil
        Task { await refreshModels(provider) }
    }

    func removeAPI(_ provider: Provider) throws {
        guard provider != .codex else { return }
        try CredentialStore.delete(provider.rawValue)
        forgetModels(provider)
        if provider == .compatible {
            api.compatible = nil
        } else {
            api.keys[provider] = nil
        }
        revokePermissions()
        error = nil
    }

    private func save(_ next: ChatGPTRegistration) throws {
        try CredentialStore.write(next, account: "chatgpt")
        registration = next
    }

    func connect() {
        guard !busy else { return }
        busy = true
        error = nil
        login = Task {
            defer {
                busy = false
                browser = nil
                login = nil
            }
            do {
                try save(registration)
                let listener = try LoginListener()
                let (flow, grant) = try await listener.authorize(registration: registration) { url in
                    self.browser = LoginPage(url: url)
                }
                browser = nil
                let authorized = try await flow.exchange(grant)
                try Task.checkCancellation()
                try save(authorized)
                allowed.removeAll()
                forgetModels(.codex)
                if canInfer { try await fetchCodex() }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func cancelLogin() {
        login?.cancel()
        browser = nil
    }

    func disconnect(forget: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        do { try await ChatGPTAuth.revoke(registration) } catch {
            self.error = localized("已尝试退出，请在 ChatGPT 设置中检查授权。")
        }
        do {
            var next = registration
            next.session = nil
            if forget {
                next.clientID = nil
                next.subject = nil
            }
            try save(next)
            forgetModels(.codex)
            allowed.removeAll()
        } catch { self.error = error.localizedDescription }
    }

    func reloadCatalog() async {
        guard canInfer, !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try await fetchCodex() } catch { self.error = error.localizedDescription }
    }

    private func accessToken() async throws -> String {
        guard let session = registration.session, session.canInfer else { throw ChatGPTAuth.invalid }
        if session.expires.timeIntervalSinceNow > 90 { return session.accessToken }
        // A rotating refresh token is consumed once, including concurrent catalog and chat requests.
        if let refreshing {
            let refreshed = try await refreshing.value
            guard let session = refreshed.session, session.canInfer else { throw ChatGPTAuth.invalid }
            return session.accessToken
        }
        let task = Task { try await ChatGPTAuth.refresh(registration) }
        refreshing = task
        defer { refreshing = nil }
        let result = try await task.value
        guard registration.session?.refreshToken == session.refreshToken else { throw CancellationError() }
        try save(result)
        guard let updated = result.session, updated.canInfer else { throw ChatGPTAuth.invalid }
        return updated.accessToken
    }

    func transport(for model: Model, in plan: UUID) async throws -> AgentBridge.Transport {
        guard models.contains(model) else { throw AppError(localized("选择模型")) }
        guard !requiresSendConfirmation(for: model, in: plan) else {
            throw AppError(localized("请先选择模型并允许发送。"))
        }
        let accessToken = model.service == .codex ? try await accessToken() : nil
        return { body, receive in
            try Task.checkCancellation()
            let request = try await MainActor.run {
                guard self.models.contains(model), !self.requiresSendConfirmation(for: model, in: plan)
                else { throw CancellationError() }
                if let accessToken {
                    return ServiceClient.request(
                        url: ServiceClient.api.appending(path: "responses"), token: accessToken, body: body)
                }
                return try self.api.request(for: model, body: body)
            }
            try await ServiceClient.stream(request, receive: receive)
        }
    }
}

extension ModelProviders {
    func restoreAPI(_ loaded: APIProviders) {
        var restored = loaded
        for provider in Provider.apiProviders where loaded.connected(provider) {
            restored.setCatalog(cached(provider), for: provider)
        }
        api = restored
    }

    func isRefreshing(_ provider: Provider) -> Bool {
        provider == .codex ? busy : catalogRequests[provider] != nil
    }

    var refreshingModels: Bool { !catalogRequests.isEmpty || busy }

    func refreshModels(_ only: Provider? = nil, ifStale: Bool = false) async {
        await withTaskGroup(of: Void.self) { group in
            for provider in Provider.allCases where only == nil || provider == only {
                guard provider == .codex ? canInfer : api.connected(provider) else { continue }
                if ifStale, let last = lastRequest[provider], last.timeIntervalSinceNow > -1800 { continue }
                group.addTask { await self.refresh(provider) }
            }
        }
    }

    private func refresh(_ provider: Provider) async {
        if provider == .codex {
            await reloadCatalog()
            return
        }
        guard api.connected(provider), !isRefreshing(provider) else { return }
        let request = UUID()
        catalogRequests[provider] = request
        catalogErrors[provider] = nil
        lastRequest[provider] = .now
        defer {
            if catalogRequests[provider] == request { catalogRequests[provider] = nil }
        }
        do {
            let models = try await api.discover(provider, fetch: fetch)
            guard catalogRequests[provider] == request else { return }
            api.setCatalog(models, for: provider)
            cache(models, for: provider)
            if models.isEmpty { catalogErrors[provider] = .empty }
        } catch {
            guard catalogRequests[provider] == request, !Task.isCancelled else { return }
            catalogErrors[provider] = error as? ModelListIssue ?? .other(error.localizedDescription)
        }
    }

    private func fetchCodex() async throws {
        lastRequest[.codex] = .now
        catalog = try await ServiceClient.catalog(token: accessToken())
        cache(catalog, for: .codex)
        if catalog.isEmpty { error = localized("此账号暂无可用模型。") }
    }

    private func cacheURL(_ provider: Provider) -> URL {
        catalogDirectory.appending(path: provider.rawValue + ".json")
    }

    private func cached(_ provider: Provider) -> [Model]? {
        guard let data = try? Data(contentsOf: cacheURL(provider)),
            let models = try? JSONDecoder().decode([Model].self, from: data),
            models.allSatisfy({ $0.service == provider })
        else { return nil }
        return models
    }

    private func cache(_ models: [Model], for provider: Provider) {
        try? FileManager.default.createDirectory(at: catalogDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(models).write(
            to: cacheURL(provider), options: [.atomic, .completeFileProtection])
    }

    private func forgetModels(_ provider: Provider) {
        catalogRequests[provider] = nil
        catalogErrors[provider] = nil
        lastRequest[provider] = nil
        if provider == .codex { catalog = [] } else { api.setCatalog(nil, for: provider) }
        try? FileManager.default.removeItem(at: cacheURL(provider))
    }
}
