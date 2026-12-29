import Foundation

struct ChatEntry: Codable, Identifiable, Equatable {
    enum Role: String, Codable { case user, assistant, note }

    var id = UUID()
    let role: Role
    let text: String
    var diagnostic: Bool?
    // A reply to a diagnostic can be a scheduling preference instead of an answer.
    var answeredDiagnostic: Bool?
    var date = Date()
    var position: String?
    var branchID: UUID?
    var topicID: UUID?
    var replyTo: UUID?
}

struct ConversationDigest: Codable, Equatable {
    let through: UUID
    let text: String
}

struct PlanJournal: Codable {
    var entries: [ChatEntry] = []
    var memory = ""

    static func answers(in entries: [ChatEntry], current: String) -> [String] {
        var answers: [String] = []
        var pending = false
        for entry in entries {
            switch entry.role {
            case .assistant: pending = entry.diagnostic == true
            case .user:
                if pending && entry.answeredDiagnostic != false { answers.append(entry.text) }
                pending = false
            case .note: break
            }
        }
        if pending { answers.append(current) }
        return answers
    }
}

// A reply, its progress evidence and any draft or compaction checkpoint commit together.
struct Workspace: Codable {
    var library = Library()
    var syncIndex: SyncIndex?
    var syncFolder: SyncFolder?
    var journals: [UUID: PlanJournal] = [:]

    var plan: Plan { library.plan }
    var session: PlanSession { library.current }
    var journal: PlanJournal {
        get { journals[plan.id] ?? PlanJournal() }
        set { journals[plan.id] = newValue }
    }
    var entries: [ChatEntry] {
        let branch = session.branchID
        return journal.entries.filter { $0.branchID == branch }
    }
    var lastEntry: ChatEntry? {
        let branch = session.branchID
        return journal.entries.last { $0.branchID == branch }
    }
    var draft: String {
        get { session.draft }
        set { library.current.draft = newValue }
    }

    mutating func startPlan() { library.startPlan() }
    mutating func resume(_ id: UUID) { library.resume(id) }

    mutating func setSchedule(_ schedule: DailySchedule, for day: String) {
        library.setSchedule(schedule, for: day)
    }

    mutating func choose(_ model: Model, carryingHistory: Bool = true) {
        if !carryingHistory {
            let pending = draft
            draft = ""
            library.startSession(in: plan.id)
            library.current.omitPreviousHistory = true
            draft = pending
        }
        library.lastModel = model
        library.current.model = model
    }

    func turn(text: String, model: Model, generate: Bool = false, automaticSummaries: Bool = true) -> AgentTurn {
        var outline = plan.isDraft ? nil : plan.outline
        if session.branchID != nil { outline?.route.brief = nil }
        let prompt = PiPrompt(
            text: text, plan: outline, brief: session.brief, proposal: session.proposal,
            previousProposal: session.previousProposal, generate: generate)
        return AgentTurn(
            prompt: prompt, model: model, history: entries, memory: journal.memory, session: session,
            progress: progressForAgent, automaticSummaries: automaticSummaries)
    }

    func progressRecord(for id: UUID) -> ProgressRecord {
        let archive = plan.progress
        var record = archive.record(for: id, session: session.id) ?? ProgressRecord()
        record.state = archive[id].state
        return record
    }

    private var progressForAgent: [String: ProgressRecord] {
        guard let route = plan.route, let archive = plan.archive else { return [:] }
        let chat = session.id
        var result = [String: ProgressRecord]()
        func include(_ id: UUID?, at key: String) {
            guard var record = archive.record(for: id, session: chat) else { return }
            record.source = nil
            record.sessionID = nil
            record.updatedAt = nil
            result[key] = record
        }
        for (i, stage) in route.stages.enumerated() {
            include(stage.id, at: "\(i + 1)")
            for (j, lesson) in stage.lessons.enumerated() {
                include(lesson.id, at: "\(i + 1).\(j + 1)")
            }
        }
        return result
    }

    mutating func record(_ reply: AgentReply, for turn: AgentTurn) throws {
        // A reply belongs to the conversation that sent the request, even if the user has moved on.
        let selected = library.selection
        if let id = turn.sessionID {
            guard library.sessions.contains(where: { $0.id == id }) else { throw CancellationError() }
            library.selection = id
        }
        defer { library.selection = selected }

        let chat = try updatedSession(for: turn, reply: reply)
        library.current = chat
        if selected == chat.id { library.lastModel = turn.model }

        let route = turn.prompt.plan?.route
        let user = ChatEntry(
            role: .user, text: turn.prompt.text, answeredDiagnostic: reply.answeredDiagnostic,
            position: route?.position, branchID: chat.branchID, topicID: route?.topicID)
        let assistant = ChatEntry(
            role: .assistant, text: reply.text, diagnostic: reply.diagnostic, position: user.position,
            branchID: user.branchID, topicID: user.topicID, replyTo: user.id)
        journal.entries.append(contentsOf: [user, assistant])

        if let route, reply.proposal == nil, turn.prompt.proposal == nil, turn.activity == nil {
            recordProgress(reply.progress, for: user, in: route)
        }
    }

    private func updatedSession(for turn: AgentTurn, reply: AgentReply) throws -> PlanSession {
        let text = turn.prompt.text
        var chat = session
        if let brief = reply.brief {
            let verified =
                brief.kind == .practice
                ? text.contains(brief.evidence) || brief.evidence == turn.practiceEvidence
                : turn.answers.contains(where: { $0.contains(brief.evidence) })
            guard plan.isDraft, chat.proposal == nil, brief.evidence.isBlank || verified
            else { throw AppError(localized("还需要用一个具体的回答确认起点。")) }
            chat.brief = brief
        }
        if var proposal = reply.proposal {
            let matchesPlan: Bool
            if plan.isDraft {
                let kind: PlanKind = proposal.route.isCourse ? .course : .practice
                matchesPlan = chat.brief?.ready == true && chat.brief?.kind == kind
            } else {
                matchesPlan = proposal.route.isCourse == plan.route?.isCourse
            }
            guard proposal.complete, matchesPlan else { throw AppError(localized("请补全目标、下一步和各阶段的内容。")) }
            proposal.route.brief = chat.brief ?? turn.prompt.plan?.route.brief
            proposal.route.identify(preserving: plan.route)
            chat.proposal = proposal.trimmed()
            chat.previousProposal = nil
        }
        if chat.title.isEmpty { chat.title = String(text.prefix(48)) }
        if chat.draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { chat.draft = "" }
        chat.model = turn.model
        if let digest = reply.digest { chat.digest = digest }
        return chat
    }

    private mutating func recordProgress(_ update: ProgressUpdate?, for user: ChatEntry, in route: Route) {
        guard let id = user.topicID else { return }
        let prior = progressRecord(for: id)
        guard user.text != route.explanationRequest, let update,
            let record = update.applying(to: prior, user: user, course: route.isCourse)
        else {
            if prior.state == .notStarted {
                saveProgress(ProgressRecord(state: .inProgress, source: user.id), for: id)
            }
            return
        }
        saveProgress(record, for: id)
        if route.isCourse, let chapter = route.currentStage?.id,
            let summary = update.chapterSummary, !summary.isBlank
        {
            saveProgress(ProgressRecord(learned: summary, source: user.id), for: chapter)
        }
    }

    mutating func saveProgress(_ update: ProgressRecord, for id: UUID) {
        guard let index = library.plans.firstIndex(where: { $0.id == session.planID }),
            library.plans[index].route?.contains(id) == true
        else { return }
        var archive = library.plans[index].progress
        var record = update
        record.sessionID = session.id
        record.updatedAt = Date()
        archive[id] = record
        library.plans[index].archive = archive
    }

    mutating func confirm(_ edited: Proposal) throws {
        guard let proposal = session.proposal, edited.complete, edited.route.isCourse == proposal.route.isCourse,
            !plan.isDraft || session.brief?.ready == true
        else { throw AppError(localized("请补全目标、下一步和各阶段的内容。")) }
        var result = edited.trimmed()
        result.route.brief = plan.route?.brief ?? session.brief
        result.route.identify(preserving: plan.route)
        applyOutline(result, acceptingSuggestion: true)
    }

    mutating func discardProposal() {
        if plan.isDraft { library.current.revisitStart() } else { library.current.proposal = nil }
    }

    mutating func editProposal(_ proposal: Proposal) {
        guard session.proposal != nil else { return }
        library.current.proposal = proposal
    }

    mutating func editPlan(_ proposal: Proposal) throws {
        guard !plan.isDraft, proposal.complete, proposal.route.isCourse == plan.route?.isCourse
        else { throw AppError(localized("请补全目标、下一步和各阶段的内容。")) }
        var updated = proposal.trimmed()
        updated.route.identify(preserving: plan.route)
        applyOutline(updated, acceptingSuggestion: false)
    }

    private mutating func applyOutline(_ updated: Proposal, acceptingSuggestion: Bool) {
        var result = updated
        if let route = plan.route, let topic = route.topicID, updated.route.topicID == topic,
            !plan.progress[topic].next.isBlank
        {
            // A rename must not promote a session's suggestion into the shared outline.
            let previous = acceptingSuggestion ? route.next : plan.nextStep
            if updated.route.next == previous {
                result.route.next = route.next
            } else {
                var record = progressRecord(for: topic)
                record.next = updated.route.next
                saveProgress(record, for: topic)
            }
        }
        library.confirm(result, acceptingSuggestion: acceptingSuggestion)
    }

    mutating func move(to stage: Int, lesson: Int = 1) {
        guard stage > 0 else { return }
        var outline = plan.outline
        outline.route.move(to: stage, lesson: lesson)
        guard outline.route.hasValidPosition else { return }
        library.confirm(outline, acceptingSuggestion: false)
    }

    mutating func note(_ text: String) {
        guard !text.isBlank else { return }
        let route = plan.route
        let entry = ChatEntry(
            role: .note, text: text, position: route?.position, branchID: session.branchID, topicID: route?.topicID
        )
        journal.entries.append(entry)
    }

    mutating func removePlan(_ id: UUID) {
        guard library.plans.contains(where: { $0.id == id }) else { return }
        let removingCurrent = plan.id == id
        journals[id] = nil
        library.clearSchedule(forPlan: id)
        library.plans.removeAll { $0.id == id }
        library.sessions.removeAll { $0.planID == id }
        if removingCurrent {
            if let first = library.sessions.first { library.selection = first.id } else { library = Library() }
        }
    }

    static func load(_ url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        var workspace = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        let library = workspace.library
        guard library.sessions.contains(where: { $0.id == library.selection }),
            library.sessions.allSatisfy({ chat in library.plans.contains { $0.id == chat.planID } })
        else { throw CocoaError(.fileReadCorruptFile) }
        for index in library.plans.indices {
            workspace.library.plans[index].route?.identify()
        }
        return workspace
    }

    func save(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }
}
