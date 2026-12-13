import SwiftUI

extension ChatStore {
    func scheduleBinding(for day: String) -> Binding<DailySchedule> {
        Binding(get: { self.library.schedule(for: day) }, set: { self.setSchedule($0, for: day) })
    }
}

struct TodayView: View {
    @ObservedObject var store: ChatStore
    @Binding var page: Page

    var body: some View {
        TimelineView(.everyMinute) { context in
            let day = DailySchedule.key(for: context.date)
            let plans = store.library.active
            if plans.isEmpty {
                VStack(spacing: 18) {
                    BrandMark()
                    Text(localized("还没有长期计划")).font(Typography.message)
                    Button(localized("创建第一个计划")) {
                        store.startPlan()
                        page = .plan
                    }
                    .buttonStyle(.glass).controlSize(.large)
                }
            } else {
                DailyBoard(date: context.date, plans: plans, schedule: store.scheduleBinding(for: day)) {
                    plan, edit in
                    store.resume(plan.id)
                    page = edit ? .editor(plan.outline) : .plan
                }
                .id(day)
            }
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

private struct DailyBoard: View {
    let date: Date
    let plans: [Plan]
    @Binding var schedule: DailySchedule
    let open: (Plan, Bool) -> Void
    @Environment(\.locale) private var locale
    @ViewState private var editing: DailyTask?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                DayRuler(date: date, schedule: schedule, plans: plans) { minute in
                    var task =
                        schedule.ordered.first { $0.startMinute == nil && !$0.done }
                        ?? DailyTask(planID: plans[0].id)
                    task.startMinute = minute
                    editing = task
                } edit: { task in
                    editing = task
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(localized("今日安排")).font(Typography.section)
                        Spacer()
                        Menu {
                            Picker(localized("排序"), selection: $schedule.order) {
                                ForEach(DailySchedule.Order.allCases, id: \.self) { order in
                                    Text(order.label).tag(order)
                                }
                            }.pickerStyle(.inline).labelsHidden()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "arrow.up.arrow.down")
                                Text(schedule.order.label)
                                Image(systemName: "chevron.down").font(.caption)
                            }.frame(minHeight: 32).contentShape(.rect)
                        }
                        .menuIndicator(.hidden).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    if schedule.tasks.isEmpty {
                        Button(localized("从计划中添加安排"), systemImage: "plus", action: add)
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 100)
                    } else {
                        let rows = schedule.ordered
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, task in
                                if let plan = plans.first(where: { $0.id == task.planID }) {
                                    if index > 0 { Divider().padding(.leading, 48) }
                                    ScheduleRow(
                                        task: task, plan: plan, index: index, schedule: $schedule,
                                        open: { open(plan, $0) })
                                }
                            }
                        }
                        .background(.background.opacity(0.75), in: .rect(cornerRadius: 18))
                        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.07)) }
                    }
                }
            }
            .frame(maxWidth: 810, alignment: .leading)
            .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .clipped()
    }

    private var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 9) {
                Text(localized("今日")).font(Typography.welcome)
                HStack(spacing: 7) {
                    Image(systemName: "sun.max.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(date, format: .dateTime.month(.wide).day().weekday(.wide).locale(locale))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(action: add) {
                Label(localized("添加安排"), systemImage: "plus").padding(.horizontal, 3)
            }
            .buttonStyle(.glass).controlSize(.large)
            .popover(item: $editing) { task in
                TaskEditor(task: task, plans: plans, schedule: $schedule)
            }
        }
    }

    private func add() {
        editing = DailyTask(planID: plans[0].id)
    }
}

private struct ScheduleRow: View {
    let task: DailyTask
    let plan: Plan
    let index: Int
    @Binding var schedule: DailySchedule
    let open: (Bool) -> Void
    @ViewState private var editing = false
    @ViewState private var targeted = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 9) {
                Text(String(format: "%02d", index + 1)).monospacedDigit()
                Image(systemName: "line.3.horizontal").font(.caption)
            }
            .foregroundStyle(.secondary).frame(width: 22).padding(.vertical, 5)
            .contentShape(.rect).draggable(task.id.uuidString) {
                Text(task.headline(in: plan)).padding(12).background(.regularMaterial, in: .rect(cornerRadius: 10))
            }
            .help(localized("拖动调整顺序"))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    PlanSymbol(plan: plan)
                    Text(plan.name).lineLimit(1)
                    Spacer(minLength: 0)
                    if task.done {
                        Label(localized("今日已完成"), systemImage: "checkmark.circle.fill")
                            .font(Typography.caption).foregroundStyle(.teal).fixedSize()
                    }
                    actions
                }
                .foregroundStyle(.secondary)
                Button {
                    open(false)
                } label: {
                    Text(task.headline(in: plan)).multilineTextAlignment(.leading)
                        .font(Typography.panelTitle).fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                if let route = plan.route, task.title.isEmpty, !task.done {
                    let description = route.next.isEmpty ? route.goal : route.next
                    if !description.isEmpty {
                        Text(description).messageTypography().foregroundStyle(Color.primary.opacity(0.76))
                            .lineLimit(4).help(description)
                    }
                }
                HStack(spacing: 16) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { sessionSettings }
                        VStack(alignment: .leading, spacing: 2) { sessionSettings }
                    }
                    .popover(isPresented: $editing) {
                        TaskEditor(task: task, plans: [plan], schedule: $schedule)
                    }
                    Spacer(minLength: 2)
                    Button {
                        open(false)
                    } label: {
                        Label(localized("继续"), systemImage: "arrow.right")
                            .labelStyle(.titleAndIcon).padding(.horizontal, 3)
                    }
                    .buttonStyle(.glass).controlSize(.large).fixedSize()
                }
                .padding(.top, 6)
            }
        }
        .padding(.leading, 14).padding(.trailing, 20).padding(.top, 12).padding(.bottom, 20)
        .background(targeted ? plan.color.opacity(0.1) : .clear, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
        .dropDestination(for: String.self) { items, _ in
            guard let value = items.first, let id = UUID(uuidString: value) else { return }
            schedule.move(id, to: task.id)
        }
        .onDropSessionUpdated { session in
            targeted = session.phase == .active
        }
    }

    @ViewBuilder private var sessionSettings: some View {
        Button {
            editing = true
        } label: {
            Label(
                task.timeLabel,
                systemImage: schedule.overlaps(task) ? "clock.badge.exclamationmark" : "clock"
            )
            .monospacedDigit().frame(minHeight: 32).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(schedule.overlaps(task) ? Color.orange : Color.secondary)

        Menu {
            ForEach(DailyTask.Priority.allCases, id: \.self) { priority in
                Button {
                    var revised = task
                    revised.priority = priority
                    schedule.save(revised)
                } label: {
                    if priority == task.priority {
                        Label(priority.label, systemImage: "checkmark")
                    } else {
                        Text(priority.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: task.priority == .normal ? "flag" : "flag.fill")
                    .foregroundStyle(task.priority.color)
                Text(task.priority.label)
            }.frame(minHeight: 32).contentShape(.rect)
        }
        .buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary)
        .help(localized("调整优先级"))
    }

    private var actions: some View {
        Menu {
            Button(localized("编辑安排")) { editing = true }
            Button(task.done ? localized("恢复今日安排") : localized("标记今日完成")) {
                var revised = task
                revised.toggleCompletion(in: plan)
                schedule.save(revised)
            }
            if schedule.tasks.count > 1 {
                Divider()
                if index > 0 { moveButton("移到首位", to: 0) }
                if index > 1 { moveButton("上移", to: index - 1) }
                if index + 1 < schedule.tasks.count { moveButton("下移", to: index + 1) }
            }
            Divider()
            Button(localized("计划详情")) { open(true) }
            Button(localized("从今日移除")) { schedule.remove(task) }
        } label: {
            Image(systemName: "ellipsis").frame(width: 32, height: 30).contentShape(.rect)
        }
        .buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel(localized("更多操作")).help(localized("更多操作"))
    }

    private func moveButton(_ title: String, to position: Int) -> some View {
        Button(localized(title)) { schedule.move(task.id, to: schedule.ordered[position].id) }
    }
}
