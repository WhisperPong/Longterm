import SwiftUI

// SwiftUI may read a focused field again while removing its row. Keep that binding on the old
// value during the transition, and never write it into the row that moved into its place.
extension Binding {
    func row<Item: Sendable>(at index: Int, value: Item, count: Int) -> Binding<Item> where Value == [Item] {
        Binding<Item>(
            get: { wrappedValue.count == count ? wrappedValue[index] : value },
            set: { if wrappedValue.count == count { wrappedValue[index] = $0 } })
    }
}

struct RouteStages: View {
    @Binding var route: Route
    let editing: Bool
    var plan: Plan?
    var expandLevel: ((Int) -> Void)?
    var selectLesson: ((Int, Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let plan {
                let completion = plan.completion
                HStack(spacing: 12) {
                    ProgressView(value: completion.fraction).tint(plan.color)
                    Text(completion.label).font(Typography.caption.monospacedDigit())
                        .foregroundStyle(.secondary).fixedSize()
                }.padding(.vertical, 8)
            }
            if route.isCourse, let levels = route.levels, !levels.isEmpty {
                CourseLadder(route: $route, editing: editing, expandLevel: expandLevel)
                    .padding(.vertical, 14)
                Divider()
            }
            let stages = route.stages
            ForEach(Array(stages.enumerated()), id: \.offset) { index, item in
                let stage = $route.stages.row(at: index, value: item, count: stages.count)
                if index > 0 { Divider() }
                if route.isCourse, let number = item.level, let levels = route.levels,
                    number > 0, number <= levels.count, index == 0 || stages[index - 1].level != number
                {
                    Text(levels[number - 1].heading(number))
                        .font(Typography.section.weight(.medium)).foregroundStyle(.tint)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                }
                Group {
                    if route.isCourse {
                        CourseChapter(
                            chapter: stage, number: index + 1,
                            currentLesson: route.stage == index + 1 ? route.lesson : nil,
                            editing: editing, progress: plan?.progress, selectLesson: selectLesson,
                            removeLesson: { route.removeLesson(at: $0, from: index + 1) },
                            removeChapter: { route.removeStage(at: index) })
                    } else {
                        StageDisclosure(
                            stage: stage, number: index + 1,
                            current: index + 1 == route.stage, editing: editing,
                            progress: plan?.progress, select: selectLesson
                        ) {
                            route.removeStage(at: index)
                        }
                    }
                }
                .padding(.vertical, 14)
            }
            if editing {
                Button(route.isCourse ? localized("添加章") : localized("添加阶段"), systemImage: "plus") {
                    var chapter = PlanStage(title: "", lessons: route.isCourse ? [Lesson()] : [])
                    if route.isCourse, let levels = route.levels, !levels.isEmpty {
                        let last = levels.lastIndex { $0.assessment != nil }
                        chapter.level = route.stages.last?.level ?? (last ?? 0) + 1
                    }
                    route.stages.append(chapter)
                }.planActionStyle().padding(.vertical, 8)
            }
        }
    }
}

extension CourseLevel {
    fileprivate func heading(_ number: Int) -> String {
        String(format: localized("第 %d 级 · %@"), number, title)
    }
}

private struct CourseLadder: View {
    @Binding var route: Route
    let editing: Bool
    let expandLevel: ((Int) -> Void)?

    private var levels: Binding<[CourseLevel]> {
        Binding(get: { route.levels ?? [] }, set: { route.levels = $0 })
    }

    var body: some View {
        let items = levels.wrappedValue
        let expanded = Set(route.stages.compactMap(\.level))
        VStack(alignment: .leading, spacing: 16) {
            if editing {
                PlanField(
                    localized("推荐起点"),
                    text: Binding(get: { route.placement ?? "" }, set: { route.placement = $0 }))
            } else if let placement = route.placement, !placement.isBlank {
                VStack(alignment: .leading, spacing: 5) {
                    Text(localized("推荐起点")).font(Typography.caption).foregroundStyle(.secondary)
                    Text(placement).textSelection(.enabled)
                }
            }
            Text(localized("学习阶梯")).font(Typography.section.weight(.medium))
            ForEach(Array(items.enumerated()), id: \.offset) { index, level in
                let number = index + 1
                CourseLevelRow(
                    level: levels.row(at: index, value: level, count: items.count),
                    number: number, current: route.currentLevel == number,
                    minutes: route.minutes(forLevel: number), editing: editing,
                    expanded: expanded.contains(number),
                    expandLevel: expandLevel)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CourseLevelRow: View {
    @Binding var level: CourseLevel
    let number: Int
    let current: Bool
    let minutes: Int?
    let editing: Bool
    let expanded: Bool
    let expandLevel: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if editing {
                PlanField(String(format: localized("第 %d 级"), number), text: $level.title)
            } else {
                Text(level.heading(number))
                    .font(Typography.section).foregroundStyle(
                        current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            }
            if current || minutes != nil {
                HStack(spacing: 10) {
                    if current { Text(localized("当前级别")).foregroundStyle(.tint) }
                    if let minutes {
                        Text(String(format: localized("预计 %@"), duration(minutes))).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }.font(Typography.caption)
            }
            if editing {
                PlanField(localized("学习范围"), text: $level.scope)
                PlanField(localized("通过标准"), text: $level.criterion)
            } else {
                Text(level.scope)
                Text(String(format: localized("通过标准 · %@"), level.criterion)).foregroundStyle(.secondary)
            }
            if !expanded {
                if !editing, let expandLevel {
                    Button(localized("生成本级草案")) { expandLevel(number) }.planActionStyle()
                }
            } else if editing {
                PlanField(
                    localized("综合任务"),
                    text: Binding(get: { level.assessment ?? "" }, set: { level.assessment = $0 }))
                PlanField(
                    localized("学习资料，每行一项"),
                    text: Binding(
                        get: { level.resources?.joined(separator: "\n") ?? "" },
                        set: { level.resources = $0.components(separatedBy: .newlines) }))
            } else {
                if let assessment = level.assessment, !assessment.isBlank {
                    Text(String(format: localized("综合任务 · %@"), assessment))
                }
                if let resources = level.resources, !resources.isEmpty {
                    DisclosureGroup(localized("学习资料")) {
                        ForEach(Array(resources.enumerated()), id: \.offset) { index, resource in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text("\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
                                Text(resource).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.top, 6)
                        }
                    }
                }
            }
        }
        .textSelection(.enabled)
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Capsule().fill(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 2)
        }
    }

    private func duration(_ minutes: Int) -> String {
        if minutes < 60 { return String(format: localized("%d 分钟"), minutes) }
        if minutes % 60 == 0 { return String(format: localized("%d 小时"), minutes / 60) }
        return String(format: localized("%d 小时 %d 分钟"), minutes / 60, minutes % 60)
    }
}

private struct StageDisclosure: View {
    @Binding var stage: PlanStage
    let number: Int
    let current: Bool
    let editing: Bool
    let progress: ProgressArchive?
    let select: ((Int, Int) -> Void)?
    let remove: () -> Void
    @ViewState private var expanded: Bool?

    private var isOpen: Bool { expanded ?? current }
    private var steps: Binding<String> {
        Binding(
            get: { stage.steps.joined(separator: "\n") },
            set: { stage.steps = $0.components(separatedBy: .newlines) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Button {
                expanded = !isOpen
            } label: {
                HStack(spacing: 10) {
                    Text("\(number)").font(Typography.caption.monospacedDigit())
                        .foregroundStyle(current ? Color.accentColor : .secondary)
                        .frame(width: 23, height: 23)
                        .background(
                            current ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.1), in: Circle())
                    VStack(alignment: .leading, spacing: 7) {
                        Text(stage.title.isEmpty ? localized("阶段名称") : stage.title)
                            .font(Typography.section).fixedSize(horizontal: false, vertical: true)
                        if !stage.pace.isEmpty {
                            Text(stage.pace).font(Typography.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    if let progress { ProgressSymbol(state: progress[stage.id].state) }
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.caption).foregroundStyle(.secondary)
                }.contentShape(.rect)
            }
            .multilineTextAlignment(.leading).buttonStyle(.plain)
            .accessibilityValue(isOpen ? localized("已展开") : localized("已收起"))

            if isOpen {
                if editing {
                    editFields
                } else {
                    details
                    if progress != nil, let id = stage.id {
                        ProgressDetails(id: id, title: stage.title)
                    }
                    if !current, let select {
                        Button(localized("设为当前阶段")) { select(number, 1) }.planActionStyle()
                    }
                }
            }
        }
        .onAppear { if stage.title.isEmpty { expanded = true } }
    }

    @ViewBuilder private var details: some View {
        if !stage.outcome.isEmpty {
            Text(stage.outcome).textSelection(.enabled)
        }
        if !stage.steps.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(stage.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("\(index + 1).").foregroundStyle(.secondary).monospacedDigit()
                        Text(step).textSelection(.enabled)
                    }
                }
            }
        }
        if !stage.checkpoint.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(localized("如何检验"), systemImage: "checkmark.circle")
                    .font(Typography.caption).foregroundStyle(.secondary)
                Text(stage.checkpoint).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var editFields: some View {
        PlanField(localized("阶段名称"), text: $stage.title)
        PlanField(localized("阶段目标"), text: $stage.outcome)
        VStack(alignment: .leading, spacing: 5) {
            Text(localized("具体步骤，每行一步")).font(Typography.caption).foregroundStyle(.secondary)
            TextEditor(text: steps).font(Typography.interface).scrollContentBackground(.hidden)
                .padding(5).frame(height: 102).settingsGroup()
                .accessibilityLabel(localized("具体步骤，每行一步"))
        }
        PlanField(localized("如何检验"), text: $stage.checkpoint)
        PlanField(localized("建议节奏"), text: $stage.pace)
        Button(localized("移除阶段"), role: .destructive, action: remove)
            .planActionStyle().font(Typography.caption)
    }
}

extension Route {
    var heading: String {
        isCourse ? String(format: localized("课程目录 · %d 章 %d 节"), stages.count, lessonCount) : localized("阶段路线")
    }
}

struct PlanField: View {
    let title: String
    @Binding var text: String

    init(_ title: String, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(Typography.caption).foregroundStyle(.secondary)
            TextField(title, text: $text, axis: .vertical)
                .accessibilityLabel(title).lineLimit(1...8)
                .textFieldStyle(.plain).padding(9).settingsGroup()
        }
    }
}

extension View {
    func planActionStyle() -> some View {
        #if os(iOS)
            buttonStyle(.borderless).frame(minHeight: 44)
        #else
            buttonStyle(.link)
        #endif
    }
}

struct RoutePositionPickers: View {
    @Binding var route: Route

    var body: some View {
        if !route.stages.isEmpty {
            Picker(
                route.isCourse ? localized("当前章") : localized("当前阶段"),
                selection: Binding(
                    get: { route.stage }, set: { route.move(to: $0) }
                )
            ) {
                ForEach(Array(route.stages.enumerated()), id: \.offset) { index, stage in
                    Text("\(index + 1). \(stage.title)").tag(index + 1)
                }
            }
            if let lesson = route.lesson, route.currentLesson != nil {
                let chapter = route.stage
                let lessons = route.stages[chapter - 1].lessons
                Picker(
                    localized("当前节"),
                    selection: Binding(
                        get: { lesson }, set: { route.move(to: chapter, lesson: $0) }
                    )
                ) {
                    ForEach(lessons.indices, id: \.self) { index in
                        Text("\(chapter).\(index + 1)  \(lessons[index].title)").tag(index + 1)
                    }
                }
            }
        }
    }
}
