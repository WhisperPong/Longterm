import Combine
import Foundation

@MainActor
final class MobileProviders: ObservableObject {
    struct LoginPage: Identifiable {
        let id = UUID()
        let url: URL
    }

    @Published private(set) var compatible: CompatibleAPI?
    @Published private(set) var registration = ChatGPTRegistration()
    @Published private(set) var catalog: [Model] = []
    @Published private(set) var browser: LoginPage?
    @Published private(set) var busy = false
    @Published private(set) var allowed: [UUID: Set<String>] = [:]
    @Published var error: String?

    private var login: Task<Void, Never>?
    private var refreshing: Task<ChatGPTRegistration, Error>?

    var connected: Bool { registration.session != nil }
    var canInfer: Bool { registration.session?.canInfer == true }
    var models: [Model] {
        catalog + (compatible?.modelIDs.map { Model(provider: "compatible", id: $0) } ?? [])
    }

    func load() async {
        do {
            compatible = try CredentialStore.read("compatible")
            if let saved: ChatGPTRegistration = try CredentialStore.read("chatgpt") { registration = saved }
            if canInfer { await reloadCatalog() }
        } catch { self.error = error.localizedDescription }
    }

    func selected(in library: Library) -> Model? {
        if let selected = library.current.model ?? library.lastModel {
            return models.first { $0 == selected }
        }
        return models.first
    }

    func destination(_ model: Model) -> String {
        model.provider == "chatgpt" ? "OpenAI · ChatGPT" : compatible?.base.absoluteString ?? ""
    }

    func allow(_ model: Model, in plan: UUID) {
        allowed[plan, default: []].insert(destination(model))
    }

    func canSend(_ model: Model, in plan: UUID) -> Bool {
        allowed[plan]?.contains(destination(model)) == true
    }

    func revokePermissions() { allowed.removeAll() }

    func saveAPI(address: String, key: String, models: String) throws {
        let provider = try CompatibleAPI(address: address, key: key, models: models)
        try CredentialStore.write(provider, account: "compatible")
        compatible = provider
        allowed.removeAll()
        error = nil
    }

    func removeAPI() {
        do {
            try CredentialStore.delete("compatible")
            compatible = nil
            allowed.removeAll()
        } catch { self.error = error.localizedDescription }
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
                catalog = []
                if canInfer { catalog = try await ServiceClient.catalog(token: accessToken()) }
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
            catalog = []
            allowed.removeAll()
        } catch { self.error = error.localizedDescription }
    }

    func reloadCatalog() async {
        guard canInfer, !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            catalog = try await ServiceClient.catalog(token: accessToken())
            if catalog.isEmpty { error = localized("此账号暂无可用模型。") }
        } catch { self.error = error.localizedDescription }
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
        guard canSend(model, in: plan), models.contains(model) else {
            throw AppError(localized("请先选择模型并允许发送。"))
        }
        let token: String
        let url: URL
        if model.provider == "chatgpt" {
            token = try await accessToken()
            url = ServiceClient.api.appending(path: "responses")
        } else if let compatible, model.provider == "compatible" {
            token = compatible.key
            url = compatible.base.appending(path: "chat/completions")
        } else {
            throw AppError(localized("选择模型"))
        }
        return { body, receive in
            try Task.checkCancellation()
            guard self.canSend(model, in: plan) else { throw CancellationError() }
            let request = ServiceClient.request(url: url, token: token, body: body)
            try await ServiceClient.stream(request, receive: receive)
        }
    }
}
