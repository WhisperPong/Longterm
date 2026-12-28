import Foundation

enum StudyActivity: String, CaseIterable, Encodable {
    case quiz, feynman, sheet, project, exam

    var title: String {
        switch self {
        case .quiz: localized("本节测验")
        case .feynman: localized("复述补漏")
        case .sheet: localized("速查表")
        case .project: localized("综合项目")
        case .exam: localized("阶段考试")
        }
    }

    func request(in route: Route) -> String {
        let focus: String
        switch self {
        case .quiz, .feynman:
            focus = route.position ?? route.goal
        case .sheet, .project, .exam:
            if let number = route.currentLevel, let levels = route.levels, number > 0, number <= levels.count {
                focus = levels[number - 1].title
            } else {
                focus = route.goal
            }
        }
        return String(format: localized("请围绕「%@」开始「%@」。"), focus, title)
    }
}

enum ProgressState: String, Codable, CaseIterable {
    case notStarted, inProgress, completed

    var title: String {
        switch self {
        case .notStarted: localized("未开始")
        case .inProgress: localized("进行中")
        case .completed: localized("已完成")
        }
    }

    var symbol: String {
        switch self {
        case .notStarted: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .completed: "checkmark.circle.fill"
        }
    }
}

struct ProgressRecord: Codable, Equatable {
    var state: ProgressState = .notStarted
    var learned = ""
    var mastered = ""
    var remaining = ""
    var next = ""
    var evidence = ""
    var source: UUID?
    var sessionID: UUID?
    var updatedAt: Date?
}

struct ProgressCount: Equatable {
    let completed: Int
    let total: Int

    var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }

    var label: String {
        String(format: localized("已完成 %d / %d"), completed, total)
    }
}

// A plan owns the records. Chapter and plan completion always come from the leaves.
struct ProgressArchive: Codable, Equatable {
    // One record per topic and conversation. The latest state drives the local overview.
    private(set) var records: [UUID: [ProgressRecord]] = [:]

    subscript(_ id: UUID?) -> ProgressRecord {
        get { id.flatMap { records[$0]?.last } ?? ProgressRecord() }
        set {
            guard let id else { return }
            records[id]?.removeAll { $0.sessionID == newValue.sessionID }
            records[id, default: []].append(newValue)
        }
    }

    mutating func merge(_ record: ProgressRecord, for id: UUID) {
        self[id] = record
        records[id]?.sort {
            if $0.updatedAt == $1.updatedAt {
                return ($0.sessionID?.uuidString ?? "") < ($1.sessionID?.uuidString ?? "")
            }
            return ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast)
        }
    }

    func record(for id: UUID?, session: UUID) -> ProgressRecord? {
        guard let id else { return nil }
        return records[id]?.first { $0.sessionID == session }
    }

    func count(_ stage: PlanStage, course: Bool) -> ProgressCount {
        let ids = course ? stage.lessons.map(\.id) : [stage.id]
        return ProgressCount(completed: ids.filter { self[$0].state == .completed }.count, total: ids.count)
    }
}

extension Plan {
    var progress: ProgressArchive { archive ?? ProgressArchive() }

    var nextStep: String {
        guard let route else { return "" }
        let suggestion = progress[route.topicID].next
        if !suggestion.isBlank { return suggestion }
        return route.next.isBlank ? route.goal : route.next
    }

    // The local editor starts from the same step as Today. Agent prompts keep
    // the saved outline and obtain progress from their own session separately.
    var editableOutline: Proposal {
        var proposal = outline
        proposal.route.next = nextStep
        return proposal
    }

    var completion: ProgressCount {
        guard let route else { return ProgressCount(completed: 0, total: 0) }
        let totals = route.stages.map { progress.count($0, course: route.isCourse) }
        return ProgressCount(
            completed: totals.reduce(0) { $0 + $1.completed }, total: totals.reduce(0) { $0 + $1.total })
    }
}

extension Route {
    var currentStage: PlanStage? { current != nil ? stages[stage - 1] : nil }

    var topicID: UUID? { isCourse ? currentLesson?.id : currentStage?.id }

    func contains(_ id: UUID) -> Bool {
        stages.contains { $0.id == id || $0.lessons.contains { $0.id == id } }
    }

    // The agent may omit IDs. Reuse only an unambiguous match from this plan.
    // Never guess a correspondence using the array index after a reorder.
    mutating func identify(preserving old: Route? = nil) {
        var assigned = Set<UUID>()
        let oldStages = old?.stages ?? []
        let oldLessons = oldStages.flatMap(\.lessons)
        let referenced = Set(stages.flatMap { [$0.id] + $0.lessons.map(\.id) }.compactMap { $0 })
        func available(_ id: UUID?) -> Bool {
            guard let id else { return false }
            return !referenced.contains(id) && !assigned.contains(id)
        }
        func unique<T>(_ pool: [T], match: (T) -> Bool) -> T? {
            let matches = pool.filter(match)
            return matches.count == 1 ? matches.first : nil
        }
        func allocate(_ candidate: UUID?) -> UUID {
            if let candidate, assigned.insert(candidate).inserted { return candidate }
            let fresh = UUID()
            assigned.insert(fresh)
            return fresh
        }
        for i in stages.indices {
            let stage = stages[i]
            let prior =
                oldStages.first { $0.id != nil && $0.id == stage.id }
                ?? unique(oldStages) { available($0.id) && $0.title == stage.title }
            stages[i].id = allocate(old == nil ? stage.id : prior?.id)
            for j in stage.lessons.indices {
                let lesson = stage.lessons[j]
                let previous =
                    oldLessons.first { $0.id != nil && $0.id == lesson.id }
                    ?? unique(prior?.lessons ?? []) { available($0.id) && $0.title == lesson.title }
                    ?? unique(oldLessons) {
                        available($0.id) && $0.title == lesson.title && $0.objective == lesson.objective
                    }
                stages[i].lessons[j].id = allocate(old == nil ? lesson.id : previous?.id)
            }
        }
    }
}

// A tool can only report on the topic captured when the question was sent.
struct ProgressUpdate: Codable {
    enum Evidence: String, Codable { case discussion, explanation, practice }

    var kind: Evidence
    var learned: String
    var mastered: String
    var remaining: String
    var next: String
    var evidence: String
    var completed: Bool
    var chapterSummary: String?

    func applying(to previous: ProgressRecord, user: ChatEntry, course: Bool) -> ProgressRecord? {
        let quote = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty, user.text.contains(quote), !learned.isBlank else { return nil }
        let demonstrated =
            kind == (course ? .explanation : .practice)
            && !mastered.isBlank && quote.filter { $0.isLetter || $0.isNumber }.count >= 6
            && !quote.hasSuffix("?") && !quote.hasSuffix("？")
        var record = previous
        record.learned = learned
        record.remaining = remaining
        record.next = next
        if demonstrated {
            record.mastered = mastered
            record.evidence = quote
            if completed && remaining.isBlank { record.state = .completed }
        }
        if record.state == .notStarted { record.state = .inProgress }
        if demonstrated || record.evidence.isBlank { record.source = user.id }
        return record
    }
}
