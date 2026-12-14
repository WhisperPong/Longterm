import Combine
import Foundation

@MainActor
final class ChatStore: ObservableObject {
    struct PendingSend {
        let session: UUID
        let model: Model
        let text: String
        let generate: Bool
    }

    enum SyncStatus: Equatable {
        case idle, syncing, waitingForDrive
        case ready(Date)
        case failed(String)
    }

    @Published private(set) var syncStatus: SyncStatus = .idle
    @Published private(set) var workspace = Workspace() {
        didSet { workspaceVersion &+= 1 }
    }
    private var workspaceVersion = 0
    private var scheduledSync: Task<Void, Never>?
    private var syncPending = false
    private var localEditors = 0
    @Published private(set) var replying: UUID?
    @Published private(set) var outgoing: String?
    @Published private(set) var reply = ""
    @Published private(set) var preview: [StagePreview] = []
    @Published var pending: PendingSend?
    @Published var error: String?
    @Published var showDetails = false

    let providers = ModelProviders()
    let url: URL
    private var canSave = false
    private var autosave: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var providerChanges: AnyCancellable?
    private var requestID = UUID()
    private var replyID = UUID()

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Longterm/workspace.json")) {
        self.url = url
        do {
            workspace = try Workspace.load(url)
            canSave = true
        } catch { self.error = error.localizedDescription }
        providerChanges = providers.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var library: Library { workspace.library }
    var plan: Plan { workspace.plan }
    var current: PlanSession { workspace.session }
    var busy: Bool { replying != nil }
    var selectedModel: Model? { providers.selected(in: library) }
    var canSend: Bool { canSave && !busy && !providers.busy && selectedModel != nil && !draft.isBlank }
    var generatingPlan: Bool {
        guard let replying else { return false }
        return library.sessions.first { $0.id == replying }?.readyToDraft == true
    }
    var liveStages: [StagePreview] { replying == current.id ? preview : [] }
    var canContinueInterview: Bool {
        !busy && !providers.busy && plan.isDraft && current.proposal == nil && selectedModel != nil
            && draft.isBlank
    }
    var canGeneratePlan: Bool { canContinueInterview && current.readyToDraft }
    var canExplainLesson: Bool {
        !busy && !providers.busy && selectedModel != nil && draft.isBlank && plan.route?.currentLesson != nil
            && current.proposal == nil
    }

    var draft: String {
        get { workspace.draft }
        set {
            workspace.draft = newValue
            autosave?.cancel()
            autosave = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { save() }
            }
        }
    }

    var messages: [ChatEntry] {
        var entries = workspace.entries
        if replying == current.id, let outgoing {
            entries.append(ChatEntry(id: requestID, role: .user, text: outgoing))
            entries.append(ChatEntry(id: replyID, role: .assistant, text: reply))
        }
        return entries
    }

    func save() {
        guard canSave else { return }
        do { try workspace.save(url) } catch { self.error = error.localizedDescription }
    }

    @discardableResult
    func update(_ change: (inout Workspace) throws -> Void) -> Bool {
        guard canSave else {
            error = localized("本机数据读取失败，已停止写入。")
            return false
        }
        do {
            var next = workspace
            try change(&next)
            let changed = workspace.syncIndex != nil && next.syncIndex != nil && next.trackChanges(from: workspace)
            try commit(next)
            if changed { scheduleSync() }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func commit(_ next: Workspace) throws {
        try next.save(url)
        if next.session.id != current.id {
            pending = nil
            showDetails = false
        }
        if let replying, !next.library.sessions.contains(where: { $0.id == replying }) { stop() }
        workspace = next
    }

    func select(_ id: UUID) { update { $0.library.select(id) } }
    func startPlan() { update { $0.startPlan() } }
    func resume(_ id: UUID) { update { $0.resume(id) } }
    func removePlan(_ id: UUID) -> Bool {
        guard library.plans.contains(where: { $0.id == id }), update({ $0.removePlan(id) }) else { return false }
        providers.revokePermissions(for: id)
        return true
    }

    func shouldAskAboutHistory(_ model: Model) -> Bool {
        current.model?.provider != model.provider && workspace.entries.contains { $0.role != .note }
    }

    func choose(_ model: Model) { update { $0.choose(model) } }
    func useOnlyPlan(with model: Model) { update { $0.choose(model, carryingHistory: false) } }
    func moveTo(_ stage: Int, lesson: Int = 1) { update { $0.move(to: stage, lesson: lesson) } }
    func editBrief(_ brief: PlanBrief) { update { $0.library.current.brief = brief } }
    func editProposal(_ proposal: Proposal) { update { $0.editProposal(proposal) } }
    func dismissProposal() { update { $0.discardProposal() } }

    func generatePlan() {
        guard canGeneratePlan else { return }
        let course = current.brief?.kind == .course
        request(
            course ? localized("请根据当前起点生成完整的章、节课程草案。") : localized("请根据当前起点生成详细的实践计划草案。"),
            generate: true)
    }

    func continueInterview() {
        guard canContinueInterview else { return }
        request(localized("先帮我核实当前的起点，从一个具体问题开始吧。"))
    }

    func explainLesson() {
        guard canExplainLesson, let question = plan.route?.explanationRequest else { return }
        request(question)
    }

    func startActivity(_ activity: StudyActivity) {
        guard canExplainLesson, let route = plan.route else { return }
        request(activity.request(in: route))
    }

    var levelAction: ((Int) -> Void)? {
        guard canExplainLesson else { return nil }
        return { [weak self] level in self?.expandLevel(level) }
    }

    private func expandLevel(_ level: Int) {
        guard canExplainLesson, let route = plan.route, let levels = route.levels,
            level > 0, level <= levels.count, !route.stages.contains(where: { $0.level == level })
        else { return }
        request(String(format: localized("请结合我的进度和还没弄懂的地方，展开第 %d 级，生成本级课程草案。"), level))
    }

    func send() { request(draft) }

    func request(_ message: String, generate: Bool = false) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !providers.busy, !text.isBlank, canSave, let model = selectedModel else { return }
        let item = PendingSend(session: current.id, model: model, text: text, generate: generate)
        guard providers.canSend(model, in: plan.id) else {
            pending = item
            return
        }
        begin(item)
    }

    func allow(_ item: PendingSend) {
        guard item.session == current.id, item.model == selectedModel else { return }
        providers.allow(item.model, in: plan.id)
        begin(item)
    }

    private func begin(_ item: PendingSend) {
        guard !busy else { return }
        let turn = workspace.turn(
            text: item.text, model: item.model, generate: item.generate,
            automaticSummaries: !UserDefaults.standard.bool(forKey: "disableSummaries"))
        let planID = plan.id
        error = nil
        requestID = UUID()
        replyID = UUID()
        outgoing = item.text
        replying = item.session
        save()
        sending = Task {
            defer { if !Task.isCancelled { clearLiveReply() } }
            do {
                let transport = try await providers.transport(for: item.model, in: planID)
                try Task.checkCancellation()
                let answer = try await AgentBridge().run(turn, transport: transport) { text, stages in
                    self.reply = text
                    self.preview = stages
                }
                try Task.checkCancellation()
                if update({ try $0.record(answer, for: turn) }),
                    answer.proposal != nil && current.id == item.session
                {
                    showDetails = true
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stop() {
        sending?.cancel()
        clearLiveReply()
    }

    private func clearLiveReply() {
        sending = nil
        replying = nil
        outgoing = nil
        reply = ""
        preview = []
        if syncPending { scheduleSync() }
    }
}

extension ChatStore {
    var syncFolder: SyncFolder? { workspace.syncFolder }
    private var postponeSync: Bool { busy || pending != nil || localEditors > 0 }

    func beginLocalEdit() { localEditors += 1 }
    func endLocalEdit() {
        localEditors -= 1
        if syncPending && !postponeSync { scheduleSync() }
    }

    func connectSync(to url: URL) async {
        guard
            update({ next in
                next.syncFolder = try SyncFolder(selected: url)
                if next.syncIndex == nil { next.trackChanges() }
            })
        else { return }
        await syncNow()
    }

    @discardableResult
    func disconnectSync() -> Bool {
        guard update({ $0.syncFolder = nil }) else { return false }
        resetSync()
        return true
    }

    func clearLocalWorkspace() -> Bool {
        guard !busy, update({ $0 = Workspace() }) else { return false }
        resetSync()
        providers.revokePermissions()
        return true
    }

    private func resetSync() {
        scheduledSync?.cancel()
        syncPending = false
        syncStatus = .idle
    }

    private func scheduleSync() {
        guard syncFolder != nil else { return }
        scheduledSync?.cancel()
        scheduledSync = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self?.scheduledSync = nil
            await self?.syncNow()
        }
    }

    func syncNow() async {
        guard let folder = syncFolder, canSave else { return }
        guard !postponeSync, syncStatus != .syncing else {
            syncPending = true
            return
        }
        scheduledSync?.cancel()
        syncStatus = .syncing
        syncPending = false
        let version = workspaceVersion
        defer {
            if syncPending && !postponeSync { scheduleSync() }
        }
        do {
            let result = try await folder.exchange(workspace)
            guard folder == syncFolder else { return }
            // No delayed read can overwrite a new edit, selection, private draft or in-flight reply.
            guard version == workspaceVersion, !postponeSync else {
                syncStatus = .idle
                syncPending = true
                return
            }
            if result.changed || result.refreshedFolder != nil {
                var next = result.workspace
                next.syncFolder = result.refreshedFolder ?? folder
                try commit(next)
            }
            syncStatus = result.waitingForDrive ? .waitingForDrive : .ready(.now)
        } catch {
            guard folder == syncFolder else { return }
            syncStatus = Task.isCancelled ? .idle : .failed(error.localizedDescription)
        }
    }
}
