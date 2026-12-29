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
        kind != nil && question.isBlank && !goal.isBlank && !baseline.isBlank && !evidence.isBlank
            && (kind == .practice || !constraints.isBlank)
    }
}

// The roadmap covers the whole goal. Only expanded levels have chapters, materials and a final task.
struct CourseLevel: Codable, Equatable {
    var title: String
    var scope: String
    var criterion: String
    var assessment: String?
    var resources: [String]?
}

struct Lesson: Codable, Equatable {
    var title = ""
    var objective = ""
    var example = ""
    var check = ""
    var id: UUID?
    var exercise: String?
    var minutes: Int?

    var complete: Bool { [title, objective, example, check].allSatisfy { !$0.isBlank } }
    var hasPractice: Bool { exercise?.isBlank == false && validMinutes != nil }

    var validMinutes: Int? {
        guard let minutes, (1...10_080).contains(minutes) else { return nil }
        return minutes
    }
}

struct PlanStage: Codable, Equatable {
    var title: String
    var outcome = ""
    var steps: [String] = []
    var checkpoint = ""
    var pace = ""
    var lessons: [Lesson] = []
    var id: UUID?
    var level: Int?
}

extension PlanStage {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            title: fields.decode(String.self, forKey: .title),
            outcome: fields.decode(String.self, forKey: .outcome),
            steps: fields.decodeIfPresent([String].self, forKey: .steps) ?? [],
            checkpoint: fields.decodeIfPresent(String.self, forKey: .checkpoint) ?? "",
            pace: fields.decode(String.self, forKey: .pace),
            lessons: fields.decodeIfPresent([Lesson].self, forKey: .lessons) ?? [],
            id: fields.decodeIfPresent(UUID.self, forKey: .id),
            level: fields.decodeIfPresent(Int.self, forKey: .level))
    }
}

struct Route: Codable, Equatable {
    var goal = ""
    var stages: [PlanStage] = []
    var stage = 1
    var next = ""
    var brief: PlanBrief?
    var lesson: Int?
    var levels: [CourseLevel]?
    var placement: String?

    var isCourse: Bool { lesson != nil }
    var currentLevel: Int? { currentStage?.level }
    var lessonCount: Int { stages.reduce(0) { $0 + $1.lessons.count } }

    // Plans use one-based numbers. An incomplete draft can point outside the current outline.
    var currentStage: PlanStage? {
        guard stage > 0, stage <= stages.count else { return nil }
        return stages[stage - 1]
    }

    var currentLesson: Lesson? {
        guard let chapter = currentStage, let lesson, lesson > 0, lesson <= chapter.lessons.count else {
            return nil
        }
        return chapter.lessons[lesson - 1]
    }

    var hasValidPosition: Bool { isCourse ? currentLesson != nil : currentStage != nil }

    func courseLevel(_ number: Int?) -> CourseLevel? {
        guard let levels, let number, number > 0, number <= levels.count else { return nil }
        return levels[number - 1]
    }

    func minutes(forLevel level: Int) -> Int? {
        var total = 0
        for chapter in stages where chapter.level == level {
            for lesson in chapter.lessons {
                guard let minutes = lesson.validMinutes else { return nil }
                total += minutes
            }
        }
        return total > 0 ? total : nil
    }

    var validRoadmap: Bool {
        guard let levels else { return stages.allSatisfy { $0.level == nil } }
        guard isCourse, !levels.isEmpty, placement?.isBlank == false,
            levels.allSatisfy({ !$0.title.isBlank && !$0.scope.isBlank && !$0.criterion.isBlank })
        else { return false }
        var lastLevel = 0
        for chapter in stages {
            guard let number = chapter.level, number >= lastLevel, let level = courseLevel(number),
                level.assessment?.isBlank == false, let resources = level.resources,
                !resources.isEmpty, resources.allSatisfy({ !$0.isBlank }),
                chapter.lessons.allSatisfy(\.hasPractice)
            else { return false }
            lastLevel = number
        }
        return true
    }

    var position: String? {
        guard let lesson, let currentLesson else { return currentStage?.title }
        return "\(stage).\(lesson)  \(currentLesson.title)"
    }

    var explanationRequest: String? {
        guard currentLesson != nil, let position else { return nil }
        return String(format: localized("请讲解「%@」，举个例子，再让我用自己的话解释。"), position)
    }

    var followingLesson: (chapter: Int, lesson: Int)? {
        guard let chapter = currentStage, let lesson, currentLesson != nil else { return nil }
        if lesson < chapter.lessons.count { return (stage, lesson + 1) }
        return stage < stages.count ? (stage + 1, 1) : nil
    }

    mutating func move(to number: Int, lesson: Int = 1) {
        stage = max(1, number)
        if isCourse {
            self.lesson = lesson
            next = currentLesson?.objective ?? ""
        } else {
            next = currentStage?.steps.first ?? ""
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
        guard canSave, !route.goal.isBlank, !route.next.isBlank, route.hasValidPosition, route.validRoadmap
        else { return false }
        return route.stages.allSatisfy { stage in
            guard !stage.outcome.isBlank && !stage.pace.isBlank else { return false }
            if route.isCourse {
                return !stage.lessons.isEmpty && stage.lessons.allSatisfy(\.complete)
            }
            return !stage.checkpoint.isBlank && stage.steps.contains { !$0.isBlank }
        }
    }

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
    var archive: ProgressArchive?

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
    var digest: ConversationDigest?
    var omitPreviousHistory: Bool?

    // Every plan has a main conversation. Only an explicit private fork gets a branch.
    var branchID: UUID? { omitPreviousHistory == true ? id : nil }

    var readyToDraft: Bool { proposal == nil && brief?.ready == true }
    var hasPlanContent: Bool {
        !title.isEmpty || !draft.isBlank || brief != nil || proposal != nil || previousProposal != nil
    }

    var draftTitle: String {
        if let name = [proposal?.name, brief?.goal, title].compactMap({ $0 }).first(where: { !$0.isBlank }) {
            return name
        }
        // This local preview must never be copied into the shared conversation title.
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return localized("计划草案") }
        return String(
            format: localized("未发送 · %@"), String(text.prefix(48)).replacingOccurrences(of: "\n", with: " "))
    }

    mutating func revisitStart() {
        guard let proposal else { return }
        previousProposal = proposal
        brief = brief ?? PlanBrief(goal: proposal.route.goal)
        self.proposal = nil
    }

    enum CodingKeys: String, CodingKey {
        case id
        case planID = "workspaceID"
        case title, draft, model, brief, proposal, previousProposal, digest, omitPreviousHistory
    }
}

struct Library: Codable {
    var plans: [Plan]
    var sessions: [PlanSession]
    var selection: UUID
    var lastModel: Model?
    private(set) var schedules: [String: DailySchedule]?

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
    var isEmpty: Bool {
        plans.allSatisfy(\.isDraft) && !sessions.contains(where: \.hasPlanContent)
    }

    struct Draft: Identifiable {
        let plan: Plan
        let title: String
        let hasProposal: Bool
        var id: UUID { plan.id }
    }

    // Session order reflects the user's most recent choice. An empty private branch
    // stays in history, but should never hide a conversation listed in the sidebar.
    private var draftSessions: [UUID: PlanSession] {
        var result: [UUID: PlanSession] = [:]
        for session in sessions where result[session.planID] == nil && session.hasPlanContent {
            result[session.planID] = session
        }
        return result
    }

    var drafts: [Draft] {
        let indexed = draftSessions
        return plans.compactMap { plan in
            guard plan.isDraft, let chat = indexed[plan.id] else { return nil }
            return Draft(plan: plan, title: chat.draftTitle, hasProposal: chat.proposal != nil)
        }
    }

    func drafts(matching search: String) -> [Draft] {
        drafts.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
    }

    var current: PlanSession {
        get { sessions.first { $0.id == selection }! }
        set { sessions[sessions.firstIndex { $0.id == selection }!] = newValue }
    }
    var plan: Plan {
        let id = current.planID
        return plans.first { $0.id == id }!
    }

    var currentPlanSessions: [PlanSession] {
        let id = current.planID
        return sessions.filter { $0.planID == id }
    }

    var hasHistory: Bool { currentPlanSessions.count > 1 }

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
        // Opening New Plan repeatedly can reuse a blank page, never a conversation or unsent idea.
        let occupied = draftSessions
        if let draft = plans.first(where: { $0.isDraft && occupied[$0.id] == nil }),
            let blank = sessions.first(where: { $0.planID == draft.id })
        {
            selection = blank.id
        } else {
            let draft = Plan()
            plans.append(draft)
            startSession(in: draft.id)
        }
    }

    mutating func resume(_ planID: UUID) {
        if plans.first(where: { $0.id == planID })?.isDraft == true, let chat = draftSessions[planID] {
            selection = chat.id
        } else if current.planID != planID, let chat = sessions.first(where: { $0.planID == planID }) {
            selection = chat.id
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
        let index = plans.firstIndex { $0.id == id }!
        plans[index].name = proposal.name
        plans[index].route = proposal.route
        if acceptingSuggestion {
            current.brief = nil
            current.proposal = nil
            current.previousProposal = nil
        }
    }
}

struct Model: Hashable, Codable {
    let provider: String
    let id: String
    var name: String?
    var contextWindow: Int?
    var maxTokens: Int?
    var serverID: UUID?

    var service: Provider? { Provider(rawValue: provider) }
    var label: String { name ?? id }

    static func selected(in library: Library, from models: [Model], account: String) -> Model? {
        // A synced conversation may have history but no local provider choice.
        let session = library.current
        guard session.model != nil || session.title.isEmpty else { return nil }
        if let choice = session.model ?? library.lastModel {
            return models.first { $0 == choice }
        }
        if models.count == 1 || models.allSatisfy({ $0.provider == account }) { return models.first }
        return nil
    }

    func hasSameProvider(as other: Model?) -> Bool {
        provider == other?.provider && serverID == other?.serverID
    }

    static func == (lhs: Model, rhs: Model) -> Bool {
        lhs.hasSameProvider(as: rhs) && lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(provider)
        hasher.combine(serverID)
        hasher.combine(id)
    }
}
