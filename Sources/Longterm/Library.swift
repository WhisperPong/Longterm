import Foundation

enum PlanKind: String, Codable {
    case course, practice
}

struct PlanBrief: Codable, Equatable {
    var goal: String
    var baseline = ""
    var evidence = ""
    var constraints = ""
    var question = ""
    var choices: [String] = []
    var kind: PlanKind?

    var ready: Bool {
        kind != nil && question.isBlank && [goal, baseline, evidence, constraints].allSatisfy { !$0.isBlank }
    }
}

struct Lesson: Codable, Equatable {
    var title = ""
    var objective = ""
    var example = ""
    var check = ""

    var complete: Bool { [title, objective, example, check].allSatisfy { !$0.isBlank } }
}

struct PlanStage: Codable, Equatable {
    var title: String
    var outcome = ""
    var steps: [String] = []
    var checkpoint = ""
    var pace = ""
    var lessons: [Lesson] = []
}

extension PlanStage {
    init(from decoder: Decoder) throws {
        // Early plans and Pi transcripts stored only the stage title.
        if let title = try? decoder.singleValueContainer().decode(String.self) {
            self.init(title: title)
            return
        }
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            title: fields.decode(String.self, forKey: .title),
            outcome: fields.decode(String.self, forKey: .outcome),
            steps: fields.decodeIfPresent([String].self, forKey: .steps) ?? [],
            checkpoint: fields.decodeIfPresent(String.self, forKey: .checkpoint) ?? "",
            pace: fields.decode(String.self, forKey: .pace),
            lessons: fields.decodeIfPresent([Lesson].self, forKey: .lessons) ?? [])
    }
}

struct Route: Codable, Equatable {
    var goal = ""
    var stages: [PlanStage] = []
    var stage = 1
    var next = ""
    var brief: PlanBrief?
    var lesson: Int?

    var isCourse: Bool { lesson != nil }
    var lessonCount: Int { stages.reduce(0) { $0 + $1.lessons.count } }
    var current: String? {
        stages.indices.contains(stage - 1) ? stages[stage - 1].title : nil
    }

    var currentLesson: Lesson? {
        guard let lesson, current != nil, stages[stage - 1].lessons.indices.contains(lesson - 1) else {
            return nil
        }
        return stages[stage - 1].lessons[lesson - 1]
    }

    var position: String? {
        guard let lesson, let currentLesson else { return current }
        return "\(stage).\(lesson)  \(currentLesson.title)"
    }

    var explanationRequest: String? {
        guard currentLesson != nil, let position else { return nil }
        return String(format: localized("请讲解「%@」，举个例子，再让我用自己的话解释。"), position)
    }

    var followingLesson: (chapter: Int, lesson: Int)? {
        guard let lesson, currentLesson != nil else { return nil }
        if lesson < stages[stage - 1].lessons.count { return (stage, lesson + 1) }
        return stage < stages.count ? (stage + 1, 1) : nil
    }

    mutating func move(to number: Int, lesson: Int = 1) {
        stage = max(1, number)
        if isCourse {
            self.lesson = lesson
            next = currentLesson?.objective ?? ""
        } else {
            next = current == nil ? "" : stages[stage - 1].steps.first ?? ""
        }
    }

    mutating func removeStage(at index: Int) {
        stages.remove(at: index)
        if index + 1 < stage {
            stage -= 1
        } else if index + 1 == stage {
            move(to: min(stage, stages.count))
        }
    }

    mutating func removeLesson(at index: Int, from chapter: Int) {
        stages[chapter - 1].lessons.remove(at: index)
        guard chapter == stage, let lesson else { return }
        if index + 1 < lesson {
            self.lesson = lesson - 1
        } else if index + 1 == lesson {
            move(to: chapter, lesson: max(1, min(lesson, stages[chapter - 1].lessons.count)))
        }
    }
}

struct Proposal: Codable, Equatable {
    var name = ""
    var route = Route()

    var canSave: Bool {
        !name.isBlank && route.stages.allSatisfy { !$0.title.isBlank }
    }

    var complete: Bool {
        guard canSave, route.current != nil, !route.goal.isBlank, !route.next.isBlank else { return false }
        if route.isCourse && route.currentLesson == nil { return false }
        return route.stages.allSatisfy { stage in
            guard !stage.outcome.isBlank && !stage.pace.isBlank else { return false }
            if route.isCourse {
                return !stage.lessons.isEmpty && stage.lessons.allSatisfy(\.complete)
            }
            return !stage.checkpoint.isBlank && stage.steps.contains { !$0.isBlank }
        }
    }

    var editablePlanValid: Bool { route.isCourse ? complete : canSave }

    func trimmed() -> Proposal {
        var result = self
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.route.stages = route.stages.map { stage in
            var clean = stage
            clean.title = stage.title.trimmingCharacters(in: .whitespacesAndNewlines)
            clean.steps = stage.steps.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return clean
        }
        return result
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

struct Plan: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var route: Route?

    var isDraft: Bool { name.isEmpty }
    var outline: Proposal { Proposal(name: name, route: route ?? Route()) }
}

// Changing providers can start a separate context within the same plan.
struct PlanSession: Identifiable, Codable {
    var id = UUID()
    let planID: UUID
    var title = ""
    var draft = ""
    var model: Model?
    var brief: PlanBrief?
    var proposal: Proposal?
    var previousProposal: Proposal?

    var readyToDraft: Bool { proposal == nil && brief?.ready == true }

    mutating func revisitStart() {
        guard let proposal else { return }
        previousProposal = proposal
        brief = brief ?? PlanBrief(goal: proposal.route.goal)
        self.proposal = nil
    }

    enum CodingKeys: String, CodingKey {
        case id
        case planID = "workspaceID"
        case title, draft, model, brief, proposal, previousProposal
    }
}

struct Library: Codable {
    var plans: [Plan]
    var sessions: [PlanSession]
    var selection: UUID
    var lastModel: Model?
    private var schedules: [String: DailySchedule]?

    // Keep the on-disk identifiers from the first local build.
    enum CodingKeys: String, CodingKey {
        case plans = "workspaces"
        case sessions = "conversations"
        case selection, lastModel, schedules
    }

    init() {
        let draft = Plan()
        let session = PlanSession(planID: draft.id)
        plans = [draft]
        sessions = [session]
        selection = session.id
    }

    var active: [Plan] { plans.filter { !$0.isDraft } }
    var current: PlanSession {
        get { sessions.first { $0.id == selection }! }
        set { sessions[sessions.firstIndex { $0.id == selection }!] = newValue }
    }
    var plan: Plan { plans.first { $0.id == current.planID }! }

    func schedule(for day: String) -> DailySchedule {
        var schedule = schedules?[day] ?? DailySchedule()
        schedule.include(active)
        return schedule
    }

    mutating func setSchedule(_ schedule: DailySchedule, for day: String) {
        if schedules == nil { schedules = [:] }
        schedules?[day] = schedule
    }

    mutating func clearSchedule(forPlan id: UUID) {
        guard let days = schedules?.keys else { return }
        for day in days { schedules?[day]?.removePlan(id) }
    }

    mutating func startPlan() {
        if let draft = plans.first(where: \.isDraft) {
            resume(draft.id)
        } else {
            let draft = Plan()
            plans.append(draft)
            startSession(in: draft.id)
        }
    }

    mutating func resume(_ planID: UUID) {
        if current.planID != planID, let session = sessions.first(where: { $0.planID == planID }) {
            selection = session.id
        }
    }

    mutating func select(_ session: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == session }) else { return }
        let selected = sessions.remove(at: index)
        sessions.insert(selected, at: 0)
        selection = session
    }

    mutating func startSession(in planID: UUID) {
        let session = PlanSession(planID: planID, model: lastModel)
        sessions.insert(session, at: 0)
        selection = session.id
    }

    mutating func confirm(_ proposal: Proposal, acceptingSuggestion: Bool = true) {
        let id = current.planID
        plans[plans.firstIndex { $0.id == id }!] = Plan(id: id, name: proposal.name, route: proposal.route)
        if acceptingSuggestion {
            current.brief = nil
            current.proposal = nil
            current.previousProposal = nil
        }
    }

    static func load(from directory: URL) throws -> Library {
        let url = directory.appending(path: "library.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return Library() }
        var library = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard library.sessions.contains(where: { $0.id == library.selection }),
            library.sessions.allSatisfy({ item in library.plans.contains { $0.id == item.planID } })
        else { throw CocoaError(.fileReadCorruptFile) }
        if library.plans.count == 1, library.plan.name == "个人空间", library.plan.route == nil,
            library.sessions.count == 1, library.current.title.isEmpty
        {
            library.plans[0].name = ""
        }
        // Pre-interview drafts are useful context, but never evidence of the user's ability.
        if let draft = library.plans.first(where: \.isDraft) {
            for index in library.sessions.indices
            where library.sessions[index].planID == draft.id
                && library.sessions[index].brief == nil
            {
                library.sessions[index].revisitStart()
            }
        }
        return library
    }

    func save(to directory: URL) throws {
        try JSONEncoder().encode(self).write(to: directory.appending(path: "library.json"), options: .atomic)
    }
}

struct Model: Hashable, Codable {
    let provider: String
    let id: String
    var name: String?

    var label: String { name ?? id }

    static func selected(in library: Library, from models: [Model], account: String) -> Model? {
        if let choice = library.current.model ?? library.lastModel {
            return models.first { $0 == choice }
        }
        guard library.current.title.isEmpty else { return nil }
        if models.count == 1 || models.allSatisfy({ $0.provider == account }) { return models.first }
        return nil
    }

    static func == (lhs: Model, rhs: Model) -> Bool {
        lhs.provider == rhs.provider && lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(provider)
        hasher.combine(id)
    }
}

struct Message: Identifiable, Equatable {
    let id = UUID()
    let isUser: Bool
    var text: String
    var error: String?
    var stopped = false
}
