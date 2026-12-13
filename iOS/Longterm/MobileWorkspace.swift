import Foundation

struct PlanJournal: Codable {
    var entries: [ChatEntry] = []
    var memory = ""

    func verifies(_ quote: String, answer: String) -> Bool {
        guard !quote.isBlank else { return false }
        var pending = false
        for entry in entries {
            switch entry.role {
            case .assistant:
                pending = entry.diagnostic == true
            case .user:
                if pending && entry.text.contains(quote) { return true }
                pending = false
            case .note: break
            }
        }
        return pending && answer.contains(quote)
    }
}

// A turn, the user's answer and any resulting proposal commit together in one snapshot.
struct MobileWorkspace: Codable {
    private(set) var library = Library()
    private var journals: [UUID: PlanJournal] = [:]
    // Read only during migration from the first iOS build.
    private var examples: Set<UUID>?

    var plan: Plan { library.plan }
    var session: PlanSession { library.current }
    var journal: PlanJournal {
        get { journals[plan.id] ?? PlanJournal() }
        set { journals[plan.id] = newValue }
    }
    var draft: String {
        get { library.current.draft }
        set { library.current.draft = newValue }
    }

    mutating func startPlan() { library.startPlan() }
    mutating func resume(_ id: UUID) { library.resume(id) }

    mutating func setSchedule(_ schedule: DailySchedule, for day: String) {
        library.setSchedule(schedule, for: day)
    }

    mutating func choose(_ model: Model) {
        library.lastModel = model
        library.current.model = model
    }

    func turn(text: String, model: Model) -> AgentTurn {
        let prompt = PiPrompt(
            text: text, plan: plan.isDraft ? nil : plan.outline, brief: session.brief,
            proposal: session.proposal, previousProposal: session.previousProposal, generate: false)
        return AgentTurn(prompt: prompt, model: model, history: journal.entries, memory: journal.memory)
    }

    mutating func record(_ reply: AgentReply, for turn: AgentTurn) throws {
        let text = turn.prompt.text
        var chat = session
        if let brief = reply.brief {
            guard plan.isDraft, chat.proposal == nil,
                brief.evidence.isBlank || journal.verifies(brief.evidence, answer: text)
            else { throw AppError(localized("还需要用一个具体的回答确认起点。")) }
            chat.brief = brief
        }
        if var proposal = reply.proposal {
            guard proposal.complete,
                !plan.isDraft
                    || (chat.brief?.ready == true && proposal.route.isCourse == (chat.brief?.kind == .course))
            else { throw AppError(localized("请先通过对话生成计划草案。")) }
            proposal.route.brief = chat.brief ?? plan.route?.brief
            chat.proposal = proposal.trimmed()
        }
        if chat.title.isEmpty { chat.title = String(text.prefix(48)) }
        chat.draft = ""
        library.current = chat
        let position = turn.prompt.plan?.route.position
        journal.entries.append(ChatEntry(role: .user, text: text, position: position))
        journal.entries.append(
            ChatEntry(role: .assistant, text: reply.text, diagnostic: reply.diagnostic, position: position))
        choose(turn.model)
    }

    mutating func confirm(_ edited: Proposal) throws {
        guard let proposal = session.proposal, edited.complete, edited.route.isCourse == proposal.route.isCourse,
            !plan.isDraft || session.brief?.ready == true
        else { throw AppError(localized("请补全目标、下一步和各阶段的内容。")) }
        library.confirm(edited.trimmed())
    }

    mutating func discardProposal() {
        if plan.isDraft { library.current.revisitStart() } else { library.current.proposal = nil }
    }

    mutating func editProposal(_ proposal: Proposal) {
        guard proposal.complete, session.proposal != nil else { return }
        library.current.proposal = proposal.trimmed()
    }

    mutating func editPlan(_ proposal: Proposal) throws {
        guard !plan.isDraft, session.proposal == nil, proposal.complete,
            proposal.route.isCourse == plan.route?.isCourse
        else { throw AppError(localized("请补全目标、下一步和各阶段的内容。")) }
        library.confirm(proposal.trimmed(), acceptingSuggestion: false)
    }

    mutating func move(to stage: Int, lesson: Int = 1) {
        var outline = plan.outline
        outline.route.move(to: stage, lesson: lesson)
        guard outline.complete else { return }
        library.confirm(outline, acceptingSuggestion: false)
    }

    mutating func note(_ text: String) {
        guard !text.isBlank else { return }
        journal.entries.append(ChatEntry(role: .note, text: text, position: plan.route?.position))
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

    private mutating func retireExamples() {
        guard let examples else { return }
        self.examples = nil
        for item in library.active where examples.contains(item.id) {
            let journal = journals[item.id] ?? PlanJournal()
            let untouched = library.sessions.filter { $0.planID == item.id }.allSatisfy {
                $0.title.isEmpty && $0.draft.isEmpty && $0.proposal == nil && $0.brief == nil
            }
            if untouched, journal.entries.isEmpty, journal.memory.isEmpty,
                item.route?.stage == 1, (item.route?.lesson ?? 1) == 1
            {
                removePlan(item.id)
            }
        }
    }

    static func load(_ url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        var workspace = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard workspace.library.sessions.contains(where: { $0.id == workspace.library.selection }),
            workspace.library.sessions.allSatisfy({ chat in
                workspace.library.plans.contains { $0.id == chat.planID }
            })
        else { throw CocoaError(.fileReadCorruptFile) }
        workspace.retireExamples()
        return workspace
    }

    func save(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }
}
