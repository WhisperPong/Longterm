import AppKit
import Combine
import Foundation

@MainActor
final class ChatStore: ObservableObject {
    enum Phase: Equatable {
        case offline, loading, ready, sending, streaming, stopping, signingIn, signingOut
    }

    let runtime: PiRuntime
    @Published private(set) var library = Library()
    @Published private(set) var models: [Model] = []
    @Published private(set) var phase = Phase.offline
    @Published private var preview: [StagePreview] = []
    @Published private var history: [UUID: [Message]] = [:]
    @Published private var catalogIssue: String?
    @Published var error: String?

    private let launch: (PiRuntime, UUID) throws -> Process
    private var client: PiClient?
    private var planID: UUID?
    private var connectedID: UUID?
    private var autosave: AnyCancellable?
    private var codexCatalog: (json: String, date: Date)?

    init(
        directory: URL,
        launch: @escaping (PiRuntime, UUID) throws -> Process = { runtime, plan in
            var keys = [String: String]()
            for provider in Provider.apiProviders { keys[provider.variable] = try provider.readKey() }
            return runtime.process(for: plan, keys: keys)
        }
    ) {
        runtime = PiRuntime(directory: directory)
        self.launch = launch
    }

    var current: PlanSession { library.current }
    var plan: Plan { library.plan }
    var messages: [Message] { history[current.id] ?? [] }
    var draft: String {
        get { current.draft }
        set { library.current.draft = newValue }
    }
    var selectedModel: Model? {
        let choice = current.model ?? library.lastModel
        if let choice { return models.first { $0 == choice } }
        guard current.title.isEmpty else { return nil }
        if models.count == 1 || models.allSatisfy({ $0.provider == Provider.codex.rawValue }) {
            return models.first
        }
        return nil
    }
    var busy: Bool { phase != .offline && phase != .ready }
    var codexConnected: Bool { catalogIssue != nil || models.contains { $0.provider == Provider.codex.rawValue } }
    var catalogWarning: String? {
        switch catalogIssue {
        case nil: nil
        case "401", "403": localized("无法访问 Codex 模型，请重新登录。")
        case "empty": localized("此账号暂时没有可用的 Codex 模型。")
        default: localized("无法获取 Codex 模型，请刷新重试。")
        }
    }
    var replying: UUID? {
        switch phase {
        case .sending, .streaming, .stopping: connectedID
        default: nil
        }
    }
    var canSend: Bool {
        phase == .ready && selectedModel != nil && !draft.isBlank
    }

    var liveStages: [StagePreview] { replying == current.id ? preview : [] }

    var generatingPlan: Bool {
        guard let replying else { return false }
        return library.sessions.first { $0.id == replying }?.readyToDraft == true
    }

    var canContinueInterview: Bool {
        phase == .ready && selectedModel != nil && plan.isDraft && current.proposal == nil && draft.isBlank
    }

    var canGeneratePlan: Bool {
        canContinueInterview && current.readyToDraft
    }

    var canExplainLesson: Bool {
        phase == .ready && selectedModel != nil && draft.isBlank && plan.route?.currentLesson != nil
    }

    func editBrief(_ brief: PlanBrief) {
        library.current.brief = brief
    }

    func editProposal(_ proposal: Proposal) {
        library.current.proposal = proposal
    }

    func start() {
        do {
            if autosave == nil {
                library = try Library.load(from: runtime.directory)
                autosave = $library.debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
                    .sink { [weak self] _ in self?.save() }
            }
            reload()
        } catch { self.error = error.localizedDescription }
    }

    func close() {
        if autosave != nil { save() }
        client?.close()
        client = nil
    }

    private func save() {
        do { try library.save(to: runtime.directory) } catch { self.error = error.localizedDescription }
    }

    func select(_ session: UUID) {
        library.select(session)
        activate()
    }

    func startPlan() {
        library.startPlan()
        activate()
    }

    func resume(_ id: UUID) {
        library.resume(id)
        activate()
    }

    func setSchedule(_ schedule: DailySchedule, for day: String) {
        library.setSchedule(schedule, for: day)
    }

    func confirm(_ proposal: Proposal, memory: String? = nil, acceptingSuggestion: Bool = true) throws {
        guard !plan.isDraft || (current.proposal != nil && current.brief?.ready == true && acceptingSuggestion)
        else {
            throw AppError(localized("请先通过对话生成计划草案。"))
        }
        guard acceptingSuggestion ? proposal.complete : proposal.editablePlanValid else {
            throw AppError(localized("请补全目标、下一步和各阶段的内容。"))
        }
        if let memory {
            try runtime.prepare(plan.id)
            try memory.write(to: runtime.memory(for: plan.id), atomically: true, encoding: .utf8)
        }
        library.confirm(proposal, acceptingSuggestion: acceptingSuggestion)
        save()
        if memory != nil { reload() }
    }

    func moveTo(_ stage: Int, lesson: Int = 1) {
        var updated = plan.outline
        updated.route.move(to: stage, lesson: lesson)
        do { try confirm(updated, acceptingSuggestion: false) } catch { self.error = error.localizedDescription }
    }

    func explainLesson() {
        guard canExplainLesson, let position = plan.route?.position else { return }
        submit(String(format: localized("请讲解「%@」，举个例子，再让我用自己的话解释。"), position), generate: false)
    }

    func dismissProposal() {
        if plan.isDraft {
            library.current.revisitStart()
        } else {
            library.current.proposal = nil
        }
    }

    func useOnlyPlan(with model: Model) {
        let pending = draft
        draft = ""
        library.startSession(in: plan.id)
        draft = pending
        choose(model)
        activate()
    }

    func choose(_ model: Model) {
        library.current.model = model
        library.lastModel = model
    }

    func connectCodex(signIn: Bool, open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        guard !busy else { return }
        codexCatalog = nil
        client?.close()
        connectedID = nil
        error = nil
        phase = signIn ? .signingIn : .signingOut
        do {
            let pi = try PiClient(runtime.codexProcess(signIn: signIn))
            client = pi
            pi.onDisconnect = { [weak self] in self?.disconnected($0) }
            pi.onEvent = { [weak self] event in
                guard let self, event.type == "extension_ui_request" else { return }
                switch event.statusKey {
                case "codex.login":
                    guard signIn, let value = event.statusText, let url = URL(string: value),
                        url.scheme == "https", url.host == "auth.openai.com",
                        url.path == "/oauth/authorize", open(url)
                    else {
                        reload()
                        error = localized("无法打开登录页，请重试。")
                        return
                    }
                case "codex.result":
                    reload()
                    if event.statusText != "ok" {
                        error = localized("Codex 账号操作未完成，请重试。")
                    } else if signIn {
                        NSApp?.activate()
                    }
                default: break
                }
            }
        } catch { disconnected(error) }
    }

    func refreshModels() {
        codexCatalog = nil
        reload()
    }

    func reload() {
        client?.close()
        client = nil
        connectedID = nil
        phase = .offline
        activate()
    }

    // One Pi process serves the open plan. During a reply, selection changes only the view.
    private func activate() {
        guard !busy, connectedID != current.id else { return }
        phase = .loading
        error = nil
        Task {
            do {
                while connectedID != current.id {
                    let chat = current
                    let pi = try await connect(to: chat.planID)
                    let file = runtime.folder(for: chat.planID).appending(path: chat.id.uuidString + ".jsonl")
                    try await pi.request("switch_session", ["sessionPath": file.path])
                    let reply = try await pi.request("get_messages")
                    history[chat.id] = reply.messages?.compactMap(\.displayed) ?? []
                    connectedID = chat.id
                }
                phase = .ready
            } catch {
                disconnected(error)
            }
        }
    }

    private func connect(to id: UUID) async throws -> PiClient {
        if let client, planID == id { return client }
        client?.close()
        try runtime.prepare(id)
        let process = try launch(runtime, id)
        catalogIssue = nil
        if let codexCatalog, Date().timeIntervalSince(codexCatalog.date) < 900 {
            process.environment?["LONGTERM_CODEX_CATALOG"] = codexCatalog.json
        }
        let pi = try PiClient(process)
        client = pi
        planID = id
        pi.onEvent = { [weak self] in self?.receive($0) }
        pi.onDisconnect = { [weak self] in self?.disconnected($0) }
        let reply = try await pi.request("get_available_models")
        models = (reply.models ?? []).sorted {
            if $0.provider != $1.provider { return $0.provider < $1.provider }
            return $0.provider != Provider.codex.rawValue && $0.id < $1.id
        }
        return pi
    }

    private func disconnected(_ failure: Error) {
        client?.close()
        client = nil
        connectedID = nil
        preview = []
        phase = .offline
        if !(failure is CancellationError) { error = failure.localizedDescription }
    }

    func send() {
        guard canSend else { return }
        submit(draft.trimmingCharacters(in: .whitespacesAndNewlines), generate: false)
    }

    func generatePlan() {
        guard canGeneratePlan else { return }
        let prompt =
            current.brief?.kind == .course
            ? localized("请根据当前起点生成完整的章、节课程草案。")
            : localized("请根据当前起点生成详细的实践计划草案。")
        submit(prompt, generate: true)
    }

    func continueInterview() {
        guard canContinueInterview else { return }
        submit(localized("先帮我核实当前的起点，从一个具体问题开始吧。"), generate: false)
    }

    private func submit(_ text: String, generate: Bool) {
        guard let client, let model = selectedModel else { return }
        let prompt = PiPrompt(
            text: text, plan: plan.isDraft ? nil : plan.outline,
            brief: current.brief, proposal: current.proposal,
            previousProposal: current.previousProposal, generate: generate)
        let id = current.id
        let title = current.title
        if title.isEmpty {
            library.current.title = String(text.prefix(32)).replacingOccurrences(of: "\n", with: " ")
        }
        choose(model)
        draft = ""
        error = nil
        history[id, default: []] += [Message(isUser: true, text: text), Message(isUser: false, text: "")]
        phase = .sending
        Task {
            do {
                try await client.request("set_model", ["provider": model.provider, "modelId": model.id])
                let payload = try JSONEncoder().encode(prompt)
                try await client.request("prompt", ["message": String(decoding: payload, as: UTF8.self)])
                save()
            } catch {
                history[id]?.removeLast(2)
                if let i = library.sessions.firstIndex(where: { $0.id == id }) {
                    library.sessions[i].title = title
                    if !generate { library.sessions[i].draft = text + library.sessions[i].draft }
                }
                self.error = error.localizedDescription
                if phase != .offline { finish() }
            }
        }
    }

    func stop() {
        guard phase == .streaming else { return }
        phase = .stopping
        Task {
            do { try await client?.request("abort") } catch { self.error = error.localizedDescription }
        }
    }

    private func receive(_ event: PiRecord) {
        if event.type == "extension_ui_request" {
            if event.statusKey == "plan.stages", replying != nil, let json = event.statusText {
                preview = (try? JSONDecoder().decode([StagePreview].self, from: Data(json.utf8))) ?? []
            } else if event.statusKey == "codex.catalog", let json = event.statusText {
                if json == "[]" { catalogIssue = "empty" } else { codexCatalog = (json, Date()) }
            } else if event.statusKey == "codex.catalog-error" {
                catalogIssue = event.statusText
            }
            return
        }
        guard let id = replying, let index = history[id]?.indices.last else { return }
        switch event.type {
        case "agent_start":
            phase = .streaming
        case "message_update":
            if let delta = event.assistantMessageEvent, delta.type == "text_delta" {
                history[id]?[index].text += delta.delta ?? ""
            }
        case "message_end":
            guard let received = event.message else { return }
            if received.role == "toolResult", let i = library.sessions.firstIndex(where: { $0.id == id }) {
                let chat = library.sessions[i]
                let owner = library.plans.first { $0.id == chat.planID }
                if let brief = received.details?.brief, owner?.isDraft == true, chat.proposal == nil {
                    library.sessions[i].brief = brief
                } else if var proposal = received.details?.proposal,
                    owner?.isDraft == false || chat.proposal != nil
                        || (chat.readyToDraft && proposal.route.isCourse == (chat.brief?.kind == .course))
                {
                    proposal.route.brief = chat.brief ?? owner?.route?.brief
                    library.sessions[i].proposal = proposal
                    library.sessions[i].previousProposal = nil
                    preview = []
                }
            } else if let message = received.displayed, !message.isUser {
                history[id]?[index] = message
                if received.stopReason == "toolUse" {
                    history[id]?.append(Message(isUser: false, text: ""))
                }
            }
        case "agent_settled":
            finish()
        default:
            break
        }
    }

    private func finish() {
        if let id = replying, let last = history[id]?.last, !last.isUser, last.error == nil, !last.stopped {
            if generatingPlan && phase == .streaming, let index = history[id]?.indices.last {
                history[id]?[index].error = localized("未收到完整草案。起点已保留，可以从右栏重新生成。")
            } else if last.text.isEmpty {
                history[id]?.removeLast()
            }
        }
        preview = []
        phase = .ready
        activate()
    }
}
