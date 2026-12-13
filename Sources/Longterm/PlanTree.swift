import SwiftUI

extension Plan {
    var color: Color {
        let violet = Color(red: 0.49, green: 0.39, blue: 0.91)
        let palette: [Color] = route?.isCourse == true ? [.indigo, .blue, violet] : [.teal, .orange, .pink]
        return palette[Int(id.uuid.0) % palette.count]
    }

    var positionLabel: String? {
        guard let route, let progress = route.progress else { return nil }
        let format = route.isCourse ? localized("第 %d / %d 节") : localized("阶段 %d / %d")
        return String(format: format, progress.position, progress.total)
    }
}

struct PlanSymbol: View {
    let plan: Plan

    var body: some View {
        let progress = plan.route?.progress
        ZStack {
            Circle().stroke(plan.color.opacity(0.18), lineWidth: 2)
            if let progress {
                Circle().trim(to: CGFloat(progress.position) / CGFloat(progress.total))
                    .stroke(plan.color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Circle().fill(plan.color).padding(4)
        }
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

struct PlanBranch: View {
    @ObservedObject var store: ChatStore
    @Binding var page: Page
    let plan: Plan
    let last: Bool
    @ViewState private var expanded = true
    @ViewState private var arranging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Button {
                    openPlan()
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        PlanSymbol(plan: plan).frame(width: 18, height: 18)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(plan.name).font(Typography.interface.weight(.regular)).lineLimit(2)
                            if let position = plan.positionLabel {
                                Text(position).font(Typography.caption.monospacedDigit()).foregroundStyle(
                                    .secondary)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9).contentShape(.rect)
                }
                .buttonStyle(.plain).help(plan.name)
                .contextMenu {
                    Button(localized("继续推进")) { openPlan() }
                    Button(localized("安排今日")) { arranging = true }
                    Button(localized("计划详情")) {
                        store.resume(plan.id)
                        page = .editor(plan.outline)
                    }
                }
                .popover(isPresented: $arranging) {
                    let schedule = store.scheduleBinding(for: DailySchedule.key(for: Date()))
                    let task = schedule.wrappedValue.tasks.first { $0.id == plan.id }
                    TaskEditor(
                        task: task ?? DailyTask(id: plan.id, planID: plan.id),
                        plans: [plan], schedule: schedule)
                }
                if plan.route?.current != nil {
                    Button {
                        expanded.toggle()
                    } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption).frame(width: 28, height: 36).contentShape(.rect)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(plan.name)
                    .accessibilityValue(expanded ? localized("已展开") : localized("已收起"))
                }
            }
            .background(alignment: .leading) {
                if last && expanded && plan.route?.current != nil {
                    Rectangle().fill(plan.color.opacity(0.42)).frame(width: 1.5)
                        .padding(.leading, 8.25).padding(.top, 28).padding(.bottom, 22)
                }
            }
            if expanded, let route = plan.route, route.current != nil {
                ForEach(route.stages.indices, id: \.self) { index in
                    stageMenu(route, index: index)
                }
                .padding(.leading, 42)
                .padding(.trailing, 5)
            }
        }
        .padding(.bottom, 12)
        .background(alignment: .leading) {
            if !last {
                Rectangle().fill(.quaternary).frame(width: 1.5).padding(.leading, 8.25).padding(.top, 28)
                    .padding(.bottom, -8)
            }
        }
        .padding(.leading, 9)
    }

    private func stageMenu(_ route: Route, index: Int) -> some View {
        let stage = route.stages[index]
        let current = index + 1 == route.stage
        return Menu {
            if route.isCourse {
                ForEach(stage.lessons.indices, id: \.self) { i in
                    let label = "\(index + 1).\(i + 1)  \(stage.lessons[i].title)"
                    Button {
                        openPlan(at: index + 1, lesson: i + 1)
                    } label: {
                        if current && i + 1 == route.lesson {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } else {
                Button(current ? localized("继续推进") : localized("设为当前阶段")) { openPlan(at: index + 1) }
                ForEach(stage.steps.indices, id: \.self) { i in
                    Text("\(i + 1). \(stage.steps[i])")
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(stage.title).lineLimit(2)
                    .foregroundStyle(current ? plan.color.mix(with: .primary, by: 0.17) : .primary)
                if current, route.isCourse, let position = route.position {
                    Text(position).font(Typography.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8).contentShape(.rect)
        }
        .menuIndicator(.hidden).buttonStyle(.plain).disabled(store.busy)
        .help(route.isCourse ? localized("切换章节") : localized("切换阶段"))
        .background(alignment: .leading) {
            BranchTrack(
                color: plan.color, first: index == 0, last: index == route.stages.count - 1, active: current
            )
            .frame(width: 34).offset(x: -34)
        }
    }

    private func openPlan(at stage: Int? = nil, lesson: Int = 1) {
        store.resume(plan.id)
        if let stage, stage != plan.route?.stage || lesson != (plan.route?.lesson ?? 1) {
            store.moveTo(stage, lesson: lesson)
        }
        page = .plan
    }
}

private struct BranchTrack: View {
    let color: Color
    let first: Bool
    let last: Bool
    let active: Bool

    var body: some View {
        GeometryReader { proxy in
            let x: CGFloat = 20
            let y: CGFloat = 16
            Path { path in
                if first {
                    path.move(to: CGPoint(x: 1, y: -22))
                    path.addCurve(
                        to: CGPoint(x: x, y: y - 5),
                        control1: CGPoint(x: 1, y: -2), control2: CGPoint(x: x, y: -7))
                } else {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: y - 4))
                }
                if !last {
                    path.move(to: CGPoint(x: x, y: y + 4))
                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                }
            }.stroke(color.opacity(0.42), lineWidth: 1.5)
            Circle().strokeBorder(color.opacity(active ? 1 : 0.52), lineWidth: 1.5)
                .background(Circle().fill(active ? color : .clear))
                .frame(width: 8, height: 8)
                .background { if active { Circle().fill(color.opacity(0.15)).frame(width: 16, height: 16) } }
                .position(x: x, y: y)
        }
        .accessibilityHidden(true)
    }
}
