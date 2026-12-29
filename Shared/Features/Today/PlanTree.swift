import SwiftUI

extension Plan {
    var color: Color {
        let violet = Color(red: 0.49, green: 0.39, blue: 0.91)
        let palette: [Color] = route?.isCourse == true ? [.indigo, .blue, violet] : [.teal, .orange, .pink]
        return palette[Int(id.uuid.0) % palette.count]
    }
}

struct PlanSymbol: View {
    let plan: Plan

    var body: some View {
        let progress = plan.completion
        ZStack {
            Circle().stroke(plan.color.opacity(0.18), lineWidth: 2)
            if progress.completed > 0 {
                Circle().trim(to: progress.fraction)
                    .stroke(plan.color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Circle().fill(plan.color).padding(4)
        }
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

struct PlanBranch: View {
    let plan: Plan
    let last: Bool
    let busy: Bool
    let today: () -> Binding<DailySchedule>
    let open: (Int?, Int) -> Void
    let details: () -> Void
    var remove: (() -> Void)? = nil
    @ViewState private var expanded = true
    @ViewState private var arranging = false

    var body: some View {
        let canExpand = plan.route?.currentStage != nil
        let completion = plan.completion
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Button {
                    open(nil, 1)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        PlanSymbol(plan: plan).frame(width: 18, height: 18)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(plan.name).font(Typography.interface.weight(.regular)).lineLimit(2)
                            if completion.total > 0 {
                                Text(completion.label).font(Typography.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9).contentShape(.rect)
                }
                .buttonStyle(.plain).help(plan.name)
                .contextMenu {
                    Button(localized("继续推进")) { open(nil, 1) }
                    Button(localized("安排今日")) { arranging = true }
                    Button(localized("计划详情"), action: details)
                    if let remove {
                        Button(localized("移除"), systemImage: "trash", role: .destructive, action: remove)
                    }
                }
                .popover(isPresented: $arranging) {
                    let schedule = today()
                    let task = schedule.wrappedValue.tasks.first { $0.id == plan.id }
                    TaskEditor(
                        task: task ?? DailyTask(id: plan.id, planID: plan.id),
                        plans: [plan], schedule: schedule)
                }
                if canExpand {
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
                if last && expanded && canExpand {
                    Rectangle().fill(plan.color.opacity(0.42)).frame(width: 1.5)
                        .padding(.leading, 8.25).padding(.top, 28).padding(.bottom, 22)
                }
            }
            if expanded, canExpand, let route = plan.route {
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
                        open(index + 1, i + 1)
                    } label: {
                        let state = plan.progress[stage.lessons[i].id].state
                        Label(
                            label, systemImage: current && i + 1 == route.lesson ? "location.fill" : state.symbol)
                    }
                }
            } else {
                Button(current ? localized("继续推进") : localized("设为当前阶段")) { open(index + 1, 1) }
                ForEach(stage.steps.indices, id: \.self) { i in
                    Text("\(i + 1). \(stage.steps[i])")
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(stage.title).lineLimit(2)
                        .foregroundStyle(current ? plan.color.mix(with: .primary, by: 0.17) : .primary)
                    Spacer(minLength: 0)
                    if route.isCourse {
                        let count = plan.progress.count(stage, course: true)
                        Text("\(count.completed)/\(count.total)")
                            .font(Typography.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        ProgressSymbol(state: plan.progress[stage.id].state)
                    }
                }
                if current, route.isCourse, let position = route.position {
                    Text(position).font(Typography.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8).contentShape(.rect)
        }
        .menuIndicator(.hidden).buttonStyle(.plain).disabled(busy)
        .help(route.isCourse ? localized("切换章节") : localized("切换阶段"))
        .background(alignment: .leading) {
            BranchTrack(
                color: plan.color, first: index == 0, last: index == route.stages.count - 1, active: current
            )
            .frame(width: 34).offset(x: -34)
        }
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
