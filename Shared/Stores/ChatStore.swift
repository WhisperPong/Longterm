import Combine
import Foundation

@MainActor
final class ChatStore: ObservableObject {
    struct PendingSend: Equatable {
        let session: UUID
        let model: Model
        let destination: String
        let text: String
        let generate: Bool
        let draft: String
        let topic: UUID?
        let lastEntry: UUID?
    }

    private struct SendFailure {
        let item: PendingSend
        let message: String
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
    @Published private var activeReply: LiveReply?
    @Published var pending: PendingSend?
    @Published private(set) var localError: String?
    @Published private var failures: [UUID: SendFailure] = [:]
    @Published var showDetails = false
    @Published private(set) var confirmation: String?
    var error: String? {
        get { localError ?? currentFailure?.message }
        set {
            localError = newValue
            if failures[current.id] != nil { failures[current.id] = nil }
        }
    }

    let providers: ModelProviders
    let url: URL
    private var canSave = false
    private var autosave: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var providerChanges: AnyCancellable?

    init(
        url: URL = URL.applicationSupportDirectory.appending(path: "Longterm/workspace.json"),
        providers: ModelProviders = ModelProviders()
    ) {
        self.providers = providers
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
    var replying: UUID? { activeReply?.session }
    var replyingPlanID: UUID? {
        guard let replying else { return nil }
        return library.sessions.first { $0.id == replying }?.planID
    }
    var liveReply: LiveReply? { replying == current.id ? activeReply : nil }
    var busy: Bool { activeReply != nil }
    var selectedModel: Model? { providers.selected(in: library) }
    var preferredAPIProvider: Provider {
        // The current model can be missing from a failed or incomplete catalog.
        if let service = (current.model ?? library.lastModel)?.service, providers.api.connected(service) {
            return service
        }
        return Provider.apiProviders.first(where: providers.api.connected) ?? .openai
    }

    private var canRequest: Bool { canSave && !busy && !providers.busy }
    var canSubmit: Bool { canRequest && !draft.isBlank }
    var canSend: Bool { canSubmit && selectedModel != nil }

    private func isCurrent(_ item: PendingSend) -> Bool {
        item.session == current.id && item.model == selectedModel
            && item.destination == providers.destination(item.model)
            && item.draft == draft && item.topic == plan.route?.topicID
            && item.lastEntry == workspace.lastEntry?.id
            && (!item.generate || canGeneratePlan)
    }

    private var currentFailure: SendFailure? {
        guard let failure = failures[current.id], isCurrent(failure.item) else { return nil }
        return failure
    }

    var retryAction: (() -> Void)? {
        guard localError == nil, canRequest, let item = currentFailure?.item else { return nil }
        // iOS may dismiss its alert before invoking the action. Keep the original command
        // and validate it again, including when the input field was empty.
        return { [weak self] in
            guard let self, self.isCurrent(item) else { return }
            self.request(item.text, generate: item.generate)
        }
    }

    var generatingPlan: Bool {
        guard let replying else { return false }
        return library.sessions.first { $0.id == replying }?.readyToDraft == true
    }
    var liveStages: [StagePreview] { liveReply?.stages ?? [] }
    var canContinueInterview: Bool {
        canRequest && plan.isDraft && current.proposal == nil && selectedModel != nil && draft.isBlank
    }
    var canGeneratePlan: Bool { canContinueInterview && current.readyToDraft }
    var canUseLessonControls: Bool {
        canRequest && draft.isBlank && plan.route?.currentLesson != nil && current.proposal == nil
    }
    var canExplainLesson: Bool { canUseLessonControls && selectedModel != nil }

    var draft: String {
        get { workspace.draft }
        set {
            guard workspace.draft != newValue else { return }
            if failures[current.id] != nil { failures[current.id] = nil }
            workspace.draft = newValue
            autosave?.cancel()
            autosave = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { self?.save() }
            }
        }
    }

    var messages: [ChatEntry] {
        var entries = workspace.entries
        if let liveReply { entries.append(liveReply.question) }
        return entries
    }

    @discardableResult
    func save() -> Bool {
        guard canSave else { return false }
        do {
            try persist(workspace)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func persist(_ next: Workspace) throws {
        try next.save(url)
        autosave?.cancel()
        autosave = nil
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
        try persist(next)
        if confirmation != nil && (next.plan != plan || next.lastEntry?.id != workspace.lastEntry?.id) {
            confirmation = nil
        }
        if next.session.id != current.id {
            pending = nil
            confirmation = nil
            showDetails = false
        }
        if let replying, !next.library.sessions.contains(where: { $0.id == replying }) { stop() }
        if !failures.isEmpty {
            let sessions = Set(next.library.sessions.map(\.id))
            failures = failures.filter { sessions.contains($0.key) }
        }
        workspace = next
    }

    func select(_ id: UUID) { update { $0.library.select(id) } }
    @discardableResult
    func startPlan(goal: String = "") -> Bool {
        update {
            $0.startPlan()
            if !goal.isBlank { $0.draft = goal }
        }
    }
    @discardableResult
    func resume(_ id: UUID, stage: Int? = nil, lesson: Int = 1) -> Bool {
        guard library.sessions.contains(where: { $0.planID == id }) else { return false }
        return update { workspace in
            workspace.resume(id)
            let route = workspace.plan.route
            if let stage, stage != route?.stage || lesson != (route?.lesson ?? 1) {
                workspace.move(to: stage, lesson: lesson)
            }
        }
    }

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

    func confirm(_ proposal: Proposal) {
        let creating = plan.isDraft
        guard update({ try $0.confirm(proposal) }) else { return }
        showDetails = false
        if creating {
            confirmation =
                plan.route?.isCourse == true
                ? localized("课程已加入「今日」。点「讲解本节」就能开始第一课。")
                : localized("计划已加入「今日」。先试试上面的第一步，再点「记录进展」。")
        } else {
            confirmation = localized("已采纳调整。")
        }
    }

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

    private func request(_ message: String, generate: Bool = false) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canRequest, !text.isBlank, let model = selectedModel else { return }
        let item = PendingSend(
            session: current.id, model: model, destination: providers.destination(model),
            text: text, generate: generate, draft: draft, topic: plan.route?.topicID,
            lastEntry: workspace.lastEntry?.id)
        if providers.requiresSendConfirmation(for: model, in: plan.id) {
            pending = item
            return
        }
        begin(item)
    }

    func allow(_ item: PendingSend) {
        guard canRequest, isCurrent(item) else { return }
        providers.allow(item.model, in: plan.id)
        begin(item)
    }

    private func begin(_ item: PendingSend) {
        guard !busy, save() else { return }
        let turn = workspace.turn(
            text: item.text, model: item.model, generate: item.generate,
            automaticSummaries: !UserDefaults.standard.bool(forKey: "disableSummaries"))
        let planID = plan.id
        error = nil
        confirmation = nil
        let live = LiveReply(session: item.session, text: item.text)
        activeReply = live
        sending = Task {
            defer { if !Task.isCancelled { clearLiveReply() } }
            do {
                try Task.checkCancellation()
                let transport = try await providers.transport(for: item.model, in: planID)
                try Task.checkCancellation()
                let answer = try await live.run(turn, transport: transport)
                try Task.checkCancellation()
                if update({ try $0.record(answer, for: turn) }),
                    answer.proposal != nil && current.id == item.session
                {
                    showDetails = true
                }
            } catch {
                if !Task.isCancelled {
                    failures[item.session] = SendFailure(item: item, message: error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        sending?.cancel()
        clearLiveReply()
    }

    private func clearLiveReply() {
        sending = nil
        activeReply = nil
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
