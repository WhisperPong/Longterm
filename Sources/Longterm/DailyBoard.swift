import SwiftUI

struct DailyBoard: View {
    let date: Date
    let plans: [Plan]
    @Binding var schedule: DailySchedule
    let newPlan: () -> Void
    let open: (Plan, Bool) -> Void
    @Environment(\.locale) private var locale
    @ViewState private var editing: DailyTask?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                DayRuler(date: date, schedule: schedule, plans: plans) { minute in
                    guard let first = plans.first else { return }
                    var task =
                        schedule.ordered.first { $0.startMinute == nil && !$0.done }
                        ?? DailyTask(planID: first.id)
                    task.startMinute = minute
                    editing = task
                } edit: { task in
                    editing = task
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(localized("今日安排")).font(Typography.section)
                        Spacer()
                        if !schedule.tasks.isEmpty {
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
                    }
                    if schedule.tasks.isEmpty {
                        VStack(spacing: 18) {
                            Button(action: newPlan) {
                                Label(localized("新建计划"), systemImage: "plus")
                                    .labelStyle(.titleAndIcon)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                            }
                            .buttonStyle(.glass).controlSize(.large)
                            if !plans.isEmpty {
                                Button(localized("从计划中添加安排"), action: add)
                                    .foregroundStyle(.secondary).buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 190)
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
            .padding(.horizontal, sideInset).padding(.top, 24).padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .clipped()
    }

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
        private var sideInset: CGFloat { sizeClass == .compact ? 18 : 32 }
    #else
        private var sideInset: CGFloat { 32 }
    #endif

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
            if !plans.isEmpty {
                Button(action: add) {
                    ViewThatFits(in: .horizontal) {
                        Label(localized("添加安排"), systemImage: "plus").labelStyle(.titleAndIcon).fixedSize()
                        Image(systemName: "plus")
                    }
                    .padding(.horizontal, 3)
                }
                .accessibilityLabel(localized("添加安排"))
                .buttonStyle(.glass).controlSize(.large)
                .popover(item: $editing) { task in
                    TaskEditor(task: task, plans: plans, schedule: $schedule)
                }
            }
        }
    }

    private func add() {
        if let plan = plans.first { editing = DailyTask(planID: plan.id) }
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
        if #available(iOS 27, *) {
            row.onDropSessionUpdated { session in targeted = session.phase == .active }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 9) {
                Text(String(format: "%02d", index + 1)).monospacedDigit()
                Image(systemName: "line.3.horizontal").font(.caption)
            }
            .foregroundStyle(.secondary).frame(width: 22).padding(.vertical, 5).font(Typography.caption)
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
                .foregroundStyle(.secondary).font(Typography.interface)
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
                sessionControls
                    .popover(isPresented: $editing) {
                        TaskEditor(task: task, plans: [plan], schedule: $schedule)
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
    }

    @ViewBuilder private var sessionControls: some View {
        #if os(iOS)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    timeButton.fixedSize()
                    priorityMenu.fixedSize()
                    Spacer(minLength: 0)
                    continueButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    timeButton
                    HStack {
                        priorityMenu
                        Spacer(minLength: 4)
                        continueButton
                    }
                }
            }
            .font(.subheadline)
        #else
            HStack(spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        timeButton
                        priorityMenu
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        timeButton
                        priorityMenu
                    }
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
        #endif
    }

    #if os(iOS)
        private var continueButton: some View {
            Button {
                open(false)
            } label: {
                HStack(spacing: 5) {
                    Text(localized("继续"))
                    Image(systemName: "arrow.right").font(.caption)
                }
            }
            .buttonStyle(CompactGlassButtonStyle()).fixedSize()
            .accessibilityLabel(localized("继续"))
        }
    #endif

    private var timeButton: some View {
        Button {
            editing = true
        } label: {
            Label(
                task.timeLabel,
                systemImage: schedule.overlaps(task) ? "clock.badge.exclamationmark" : "clock"
            )
            .monospacedDigit().frame(minHeight: controlHeight).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(schedule.overlaps(task) ? Color.orange : Color.secondary)
    }

    private var priorityMenu: some View {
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
            }.frame(minHeight: controlHeight).contentShape(.rect)
        }
        .buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary)
        .help(localized("调整优先级"))
    }

    private var controlHeight: CGFloat {
        #if os(iOS)
            44
        #else
            32
        #endif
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
            Image(systemName: "ellipsis").frame(width: controlHeight, height: controlHeight).contentShape(.rect)
        }
        .buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityLabel(localized("更多操作")).help(localized("更多操作"))
    }

    private func moveButton(_ title: String, to position: Int) -> some View {
        Button(localized(title)) { schedule.move(task.id, to: schedule.ordered[position].id) }
    }
}
