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
            let stages = route.stages
            ForEach(Array(stages.enumerated()), id: \.offset) { index, item in
                let stage = $route.stages.row(at: index, value: item, count: stages.count)
                if index > 0 { Divider() }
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
                    route.stages.append(PlanStage(title: "", lessons: route.isCourse ? [Lesson()] : []))
                }.planActionStyle().padding(.vertical, 8)
            }
        }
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
