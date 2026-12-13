import Foundation

struct SyncIndex: Codable {
    let writer: UUID
    var revisions: [SyncKey: SyncRevision] = [:]

    init() { writer = UUID() }
}

struct SyncRevision: Codable, Comparable {
    let date: Date
    let writer: UUID

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.date == rhs.date ? lhs.writer.uuidString < rhs.writer.uuidString : lhs.date < rhs.date
    }
}

enum SyncKey: Codable, Hashable {
    case plan(UUID)
    case position(UUID)
    case progress(plan: UUID, topic: UUID, session: UUID?)
    case session(UUID)
    case memory(UUID)
    case message(plan: UUID, id: UUID)
    case task(day: String, id: UUID)
    case order(day: String)

    // Removing a plan covers all of its children. Only independent records need tombstones.
    var canDelete: Bool {
        switch self {
        case .plan, .task, .order: true
        default: false
        }
    }
}

// The wire format deliberately has no credentials, provider choice, input or local summary.
struct SharedSession: Codable, Equatable {
    let id: UUID
    let planID: UUID
    let title: String
    let brief: PlanBrief?
    let proposal: Proposal?
    let previousProposal: Proposal?
    let isolated: Bool

    init(_ chat: PlanSession) {
        id = chat.id
        planID = chat.planID
        title = chat.title
        brief = chat.brief
        proposal = chat.proposal
        previousProposal = chat.previousProposal
        isolated = chat.branchID != nil
    }

    func apply(to chat: inout PlanSession) {
        chat.title = title
        chat.brief = brief
        chat.proposal = proposal
        chat.previousProposal = previousProposal
        chat.omitPreviousHistory = isolated ? true : nil
    }
}

enum SyncItem: Codable, Equatable {
    case plan(id: UUID, name: String, route: Route?)
    case position(plan: UUID, topic: UUID, next: String)
    case progress(plan: UUID, topic: UUID, record: ProgressRecord)
    case session(SharedSession)
    case memory(plan: UUID, text: String)
    case message(plan: UUID, entry: ChatEntry)
    case task(day: String, task: DailyTask)
    case skipped(day: String, plan: UUID)
    case order(day: String, order: DailySchedule.Order, ids: [UUID])

    case deleted(SyncKey)

    var parent: UUID? {
        switch self {
        case .plan, .deleted, .order: nil
        case .position(let id, _, _), .progress(let id, _, _), .memory(let id, _),
            .message(let id, _), .skipped(_, let id):
            id
        case .session(let chat): chat.planID
        case .task(_, let task): task.planID
        }
    }

    var key: SyncKey {
        switch self {
        case .plan(let id, _, _): .plan(id)
        case .position(let id, _, _): .position(id)
        case .progress(let id, let topic, let record): .progress(plan: id, topic: topic, session: record.sessionID)
        case .session(let chat): .session(chat.id)
        case .memory(let plan, _): .memory(plan)
        case .message(let plan, let entry): .message(plan: plan, id: entry.id)
        case .task(let day, let task): .task(day: day, id: task.id)
        case .skipped(let day, let id): .task(day: day, id: id)
        case .order(let day, _, _): .order(day: day)
        case .deleted(let key): key
        }
    }
}

struct SyncSnapshot: Codable {
    struct Change: Codable {
        let revision: SyncRevision
        let item: SyncItem
    }

    var format = 1
    var changes: [Change]

    func validate() throws {
        guard format == 1 else { throw AppError(localized("同步文件版本不兼容，请先更新 Longterm。")) }
        let invalid = CocoaError(.fileReadCorruptFile)
        var plans: Set<UUID> = []
        var sessions: [UUID: SharedSession] = [:]
        var keys: Set<SyncKey> = []
        for change in changes {
            guard keys.insert(change.item.key).inserted else { throw invalid }
            switch change.item {
            case .plan(let id, let name, let route):
                guard name.isEmpty == (route == nil) else { throw invalid }
                if let route {
                    guard route.stage > 0, (route.lesson ?? 1) > 0, route.topicID != nil else { throw invalid }
                }
                plans.insert(id)
            case .session(let chat):
                sessions[chat.id] = chat
                for draft in [chat.proposal, chat.previousProposal].compactMap({ $0 }) {
                    guard draft.route.stage > 0, (draft.route.lesson ?? 1) > 0 else { throw invalid }
                }
            case .task(_, let task):
                guard (0..<1440).contains(task.startMinute ?? 0), (1...1440).contains(task.duration) else {
                    throw invalid
                }
            case .deleted(let key):
                guard key.canDelete else { throw invalid }
            default: break
            }
        }
        guard Set(sessions.values.map(\.planID)) == plans else { throw invalid }
        for change in changes {
            if let parent = change.item.parent, !plans.contains(parent) { throw invalid }
            if case .message(let plan, let entry) = change.item {
                guard entry.role != .note else { throw invalid }
                if let id = entry.branchID {
                    guard sessions[id]?.planID == plan, sessions[id]?.isolated == true else { throw invalid }
                }
            }
        }
    }
}
