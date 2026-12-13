import Foundation

extension Workspace {
    private var sharedItems: [SyncKey: SyncItem] {
        var items: [SyncKey: SyncItem] = [:]
        for plan in library.plans {
            let journal = journals[plan.id] ?? PlanJournal()
            if plan.isDraft && journal.memory.isEmpty && !journal.entries.contains(where: { $0.role != .note })
                && !library.sessions.contains(where: {
                    $0.planID == plan.id && ($0.brief != nil || $0.proposal != nil)
                })
            {
                continue
            }
            items[.memory(plan.id)] = .memory(plan: plan.id, text: journal.memory)
            for entry in journal.entries where entry.role != .note {
                items[.message(plan: plan.id, id: entry.id)] = .message(plan: plan.id, entry: entry)
            }
            var outline = plan.route
            if let route = plan.route, let topic = route.topicID {
                items[.position(plan.id)] = .position(plan: plan.id, topic: topic, next: route.next)
                outline?.move(to: 1)
            }
            items[.plan(plan.id)] = .plan(id: plan.id, name: plan.name, route: outline)
            for (topic, records) in plan.progress.records {
                for record in records {
                    let item = SyncItem.progress(plan: plan.id, topic: topic, record: record)
                    items[item.key] = item
                }
            }
        }
        for chat in library.sessions where items[.plan(chat.planID)] != nil {
            items[.session(chat.id)] = .session(SharedSession(chat))
        }
        for (day, schedule) in library.schedules ?? [:] {
            // Untouched next steps are derived locally and must never count as edits.
            for task in schedule.tasks where task != DailyTask(id: task.planID, planID: task.planID) {
                items[.task(day: day, id: task.id)] = .task(day: day, task: task)
            }
            for id in schedule.skippedPlans {
                items[.task(day: day, id: id)] = .skipped(day: day, plan: id)
            }
            if schedule.order != .priority {
                let ids = schedule.order == .manual ? schedule.tasks.map(\.id) : []
                items[.order(day: day)] = .order(day: day, order: schedule.order, ids: ids)
            }
        }
        return items
    }

    @discardableResult
    mutating func trackChanges(from previous: Workspace? = nil, at date: Date = .now) -> Bool {
        var index = syncIndex ?? SyncIndex()
        let old = previous?.sharedItems ?? [:]
        let current = sharedItems
        var changed = false
        for key in Set(old.keys).union(current.keys) where old[key] != current[key] {
            changed = true
            if current[key] == nil && !key.canDelete {
                index.revisions[key] = nil
            } else {
                let time = max(date, index.revisions[key]?.date.addingTimeInterval(0.000001) ?? date)
                index.revisions[key] = SyncRevision(date: time, writer: index.writer)
            }
        }
        syncIndex = index
        return changed
    }

    func syncSnapshot() -> SyncSnapshot {
        let items = sharedItems
        let changes = syncIndex?.revisions.map { key, revision in
            SyncSnapshot.Change(revision: revision, item: items[key] ?? .deleted(key))
        }
        return SyncSnapshot(changes: changes ?? [])
    }

    @discardableResult
    mutating func merge(_ snapshots: [SyncSnapshot]) throws -> Bool {
        guard var index = syncIndex else { return false }
        var incoming: [SyncKey: SyncItem] = [:]
        for snapshot in snapshots {
            try snapshot.validate()
            for change in snapshot.changes {
                let key = change.item.key
                if let local = index.revisions[key], local >= change.revision { continue }
                index.revisions[key] = change.revision
                incoming[key] = change.item
            }
        }
        guard !incoming.isEmpty else { return false }
        let local = sharedItems
        var plans = Set(library.plans.map(\.id))
        for item in incoming.values {
            if case .plan(let id, _, _) = item { plans.insert(id) }
            if case .deleted(.plan(let id)) = item { plans.remove(id) }
        }
        for (key, item) in incoming {
            if let parent = item.parent, !plans.contains(parent) {
                incoming[key] = nil
                index.revisions[key] = nil
            }
        }
        guard !incoming.isEmpty else { return false }
        for (key, item) in local {
            if let parent = item.parent, !plans.contains(parent), !key.canDelete {
                index.revisions[key] = nil
            }
        }
        for id in library.plans.map(\.id) where !plans.contains(id) { removePlan(id) }
        let placeholder = plan.isDraft && currentIsEmpty && index.revisions[.plan(plan.id)] == nil ? plan.id : nil
        apply(incoming, local: local, plans: plans)
        if let placeholder, library.plans.contains(where: { $0.isDraft && $0.id != placeholder }) {
            removePlan(placeholder)
        }
        syncIndex = index
        return true
    }

    private mutating func apply(
        _ incoming: [SyncKey: SyncItem], local: [SyncKey: SyncItem], plans: Set<UUID>
    ) {
        var messages: [UUID: [ChatEntry]] = [:]
        var days: Set<String> = []
        for item in incoming.values {
            guard case .plan(let id, let name, let route) = item else { continue }
            if let i = library.plans.firstIndex(where: { $0.id == id }) {
                library.plans[i].name = name
                library.plans[i].route = route
            } else {
                library.plans.append(Plan(id: id, name: name, route: route))
            }
        }
        for i in library.plans.indices {
            let id = library.plans[i].id
            if case .position(_, let topic, let next) = incoming[.position(id)] ?? local[.position(id)] {
                library.plans[i].route?.focus(topic, next: next)
            }
        }
        for item in incoming.values {
            switch item {
            case .task(let day, _), .skipped(let day, _), .order(let day, _, _),
                .deleted(.task(let day, _)), .deleted(.order(let day)):
                days.insert(day)
            case .plan, .position, .deleted: break
            case .progress(let plan, let topic, let record):
                guard let i = library.plans.firstIndex(where: { $0.id == plan }) else { continue }
                var archive = library.plans[i].progress
                archive.merge(record, for: topic)
                library.plans[i].archive = archive
            case .session(let value):
                if let i = library.sessions.firstIndex(where: { $0.id == value.id }) {
                    value.apply(to: &library.sessions[i])
                } else {
                    var chat = PlanSession(id: value.id, planID: value.planID)
                    value.apply(to: &chat)
                    library.sessions.append(chat)
                }
            case .memory(let plan, let text):
                journals[plan, default: PlanJournal()].memory = text
            case .message(let plan, let entry):
                messages[plan, default: []].append(entry)
            }
        }
        if !days.isEmpty {
            applySchedules(days, items: local.merging(incoming) { _, new in new }, plans: plans)
        }
        for (plan, entries) in messages { mergeMessages(entries, in: plan) }
    }

    private mutating func applySchedules(
        _ days: Set<String>, items: [SyncKey: SyncItem], plans: Set<UUID>
    ) {
        var schedules: [String: DailySchedule] = [:]
        for day in days { schedules[day, default: DailySchedule()].include(library.active) }
        for item in items.values {
            switch item {
            case .task(let day, let task) where plans.contains(task.planID):
                schedules[day]?.save(task)
            case .skipped(let day, let id) where plans.contains(id):
                schedules[day]?.remove(DailyTask(id: id, planID: id))
            default: break
            }
        }
        for (day, var schedule) in schedules {
            if case .order(_, let order, let ids) = items[.order(day: day)] {
                schedule.restoreOrder(order, ids: ids)
            }
            setSchedule(schedule, for: day)
        }
    }

    private mutating func mergeMessages(_ added: [ChatEntry], in plan: UUID) {
        var journal = journals[plan] ?? PlanJournal()
        let previous = journal.entries
        let ids = Set(added.map(\.id))
        journal.entries.removeAll { ids.contains($0.id) }
        journal.entries.append(contentsOf: added)
        journal.orderExchanges()
        for i in library.sessions.indices where library.sessions[i].planID == plan {
            let session = library.sessions[i]
            guard let through = session.digest?.through else { continue }
            func prefix(_ entries: [ChatEntry]) -> ArraySlice<ChatEntry> {
                let visible = entries.filter { $0.branchID == session.branchID && $0.role != .note }
                guard let end = visible.firstIndex(where: { $0.id == through }) else { return [] }
                return visible[...end]
            }
            if prefix(previous) != prefix(journal.entries) { library.sessions[i].digest = nil }
        }
        journals[plan] = journal
    }

    private var currentIsEmpty: Bool {
        draft.isEmpty && session.model == nil && journal.entries.isEmpty && journal.memory.isEmpty
            && session.brief == nil && session.proposal == nil
    }
}

extension Route {
    fileprivate mutating func focus(_ topic: UUID, next: String) {
        for (chapter, stage) in stages.enumerated() {
            if let lesson = stage.lessons.firstIndex(where: { $0.id == topic }), isCourse {
                move(to: chapter + 1, lesson: lesson + 1)
            } else if !isCourse && stage.id == topic {
                move(to: chapter + 1)
            } else {
                continue
            }
            self.next = next
            return
        }
    }
}

extension PlanJournal {
    // Order complete exchanges by their question, even when two devices' clocks overlap.
    fileprivate mutating func orderExchanges() {
        var questions: [UUID: Date] = [:]
        for entry in entries where entry.role == .user { questions[entry.id] = entry.date }
        func key(_ entry: ChatEntry) -> (Date, String, Int) {
            if let id = entry.replyTo, let date = questions[id] { return (date, id.uuidString, 1) }
            return (entry.date, entry.id.uuidString, 0)
        }
        entries.sort { key($0) < key($1) }
    }
}
