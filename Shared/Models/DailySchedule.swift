import Foundation

struct DailyTask: Codable, Identifiable, Equatable {
    enum Priority: Int, Codable, CaseIterable {
        case high, normal, low
    }

    var id = UUID()
    var planID: UUID
    var title = ""
    var priority = Priority.normal
    var startMinute: Int?
    var duration = 30
    private(set) var completedStep: String?

    var done: Bool { completedStep != nil }

    func headline(in plan: Plan) -> String {
        title.isEmpty ? completedStep ?? plan.route?.position ?? plan.name : title
    }

    mutating func toggleCompletion(in plan: Plan) {
        completedStep = done ? nil : (plan.route?.position ?? plan.name)
    }

    var interval: Range<Int>? {
        startMinute.map { $0..<($0 + duration) }
    }

    var endsAfterMidnight: Bool { (interval?.upperBound ?? 0) > 1440 }

    func scheduling(at date: Date = .now, calendar: Calendar = .current) -> Self {
        guard startMinute == nil else { return self }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        var copy = self
        copy.startMinute = max(0, min(1440 - duration, (minute + 14) / 15 * 15))
        return copy
    }

    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

struct DailySchedule: Codable, Equatable {
    enum Order: String, Codable, CaseIterable {
        case priority, time, manual
    }

    private(set) var tasks: [DailyTask] = []
    private(set) var skippedPlans: Set<UUID> = []
    var order = Order.priority

    static func key(for date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }

    // Each confirmed plan contributes one live next step. Additional sessions are independent.
    mutating func include(_ plans: [Plan]) {
        let active = Set(plans.map(\.id))
        tasks.removeAll { !active.contains($0.planID) }
        let known = Set(tasks.map(\.id)).union(skippedPlans)
        for plan in plans where !known.contains(plan.id) {
            tasks.append(DailyTask(id: plan.id, planID: plan.id))
        }
    }

    var ordered: [DailyTask] {
        switch order {
        case .priority: tasks.sorted { $0.priority.rawValue < $1.priority.rawValue }
        case .time: tasks.sorted { ($0.startMinute ?? .max) < ($1.startMinute ?? .max) }
        case .manual: tasks
        }
    }

    mutating func save(_ task: DailyTask) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.append(task)
        }
        skippedPlans.remove(task.id)
    }

    mutating func remove(_ task: DailyTask) {
        tasks.removeAll { $0.id == task.id }
        if task.id == task.planID { skippedPlans.insert(task.planID) }
    }

    mutating func removePlan(_ id: UUID) {
        tasks.removeAll { $0.planID == id }
        skippedPlans.remove(id)
    }

    mutating func restoreOrder(_ order: Order, ids: [UUID]) {
        self.order = order
        var rank: [UUID: Int] = [:]
        for (i, id) in ids.enumerated() { rank[id] = i }
        tasks.sort { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
    }

    mutating func move(_ id: UUID, to target: UUID) {
        var rows = ordered
        guard id != target, let from = rows.firstIndex(where: { $0.id == id }),
            let to = rows.firstIndex(where: { $0.id == target })
        else { return }
        rows.insert(rows.remove(at: from), at: to)
        tasks = rows
        order = .manual
    }

    func overlaps(_ task: DailyTask) -> Bool {
        guard let interval = task.interval else { return false }
        return tasks.contains { $0.id != task.id && $0.interval?.overlaps(interval) == true }
    }

    struct Block: Identifiable {
        let task: DailyTask
        let range: Range<Int>
        var id: UUID { task.id }
    }

    // Overlapping sessions get separate tracks on the time ruler.
    var tracks: [[Block]] {
        let blocks = tasks.compactMap { task in task.interval.map { Block(task: task, range: $0) } }
        var rows = [[Block]]()
        for block in blocks.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if let row = rows.firstIndex(where: { ($0.last?.range.upperBound ?? 0) <= block.range.lowerBound }) {
                rows[row].append(block)
            } else {
                rows.append([block])
            }
        }
        return rows
    }
}
