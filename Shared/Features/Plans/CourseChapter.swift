import SwiftUI

struct CourseChapter: View {
    @Binding var chapter: PlanStage
    let number: Int
    let currentLesson: Int?
    let editing: Bool
    let progress: ProgressArchive?
    let selectLesson: ((Int, Int) -> Void)?
    let removeLesson: (Int) -> Void
    let removeChapter: () -> Void
    @ViewState private var expanded = true

    private var current: Bool { currentLesson != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                expanded.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(String(format: localized("第 %d 章"), number))
                        .font(Typography.caption.monospacedDigit()).fixedSize()
                        .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Text(chapter.title.isEmpty ? localized("章标题") : chapter.title)
                        .font(Typography.section)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let progress {
                        let count = progress.count(chapter, course: true)
                        Text("\(count.completed)/\(count.total)")
                            .font(Typography.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityLabel(count.label)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption).foregroundStyle(.secondary)
                }
                #if os(iOS)
                    .frame(minHeight: 44)
                #else
                    .frame(minHeight: 22)
                #endif
                .contentShape(.rect)
            }
            .buttonStyle(.plain).multilineTextAlignment(.leading)
            .accessibilityValue(expanded ? localized("已展开") : localized("已收起"))

            if expanded {
                if editing {
                    PlanField(localized("章标题"), text: $chapter.title)
                    PlanField(localized("本章目标"), text: $chapter.outcome)
                    PlanField(localized("建议节奏"), text: $chapter.pace)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(chapter.outcome).foregroundStyle(Color.primary.opacity(0.82))
                        Text(chapter.pace).font(Typography.caption).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    if progress != nil, let id = chapter.id {
                        ProgressDetails(id: id, title: chapter.title, chapter: true)
                    }
                }
                let lessons = chapter.lessons
                ForEach(Array(lessons.enumerated()), id: \.offset) { i, lesson in
                    LessonRow(
                        lesson: $chapter.lessons.row(at: i, value: lesson, count: lessons.count),
                        chapter: number, number: i + 1,
                        current: currentLesson == i + 1, editing: editing, hasLevel: chapter.level != nil,
                        record: progress?[lesson.id], select: selectLesson
                    ) {
                        removeLesson(i)
                    }
                    .id("\(number).\(i + 1)")
                }
                if editing {
                    HStack {
                        Button(localized("添加节"), systemImage: "plus") {
                            chapter.lessons.append(Lesson())
                        }
                        Spacer()
                        Button(localized("移除本章"), role: .destructive, action: removeChapter)
                    }.planActionStyle()
                }
            }
        }
        .onChange(of: current) { if current { expanded = true } }
    }
}

private struct LessonRow: View {
    @Binding var lesson: Lesson
    let chapter: Int
    let number: Int
    let current: Bool
    let editing: Bool
    let hasLevel: Bool
    let record: ProgressRecord?
    let select: ((Int, Int) -> Void)?
    let remove: () -> Void
    @ViewState private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                expanded.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text("\(chapter).\(number)").font(Typography.caption.monospacedDigit())
                        .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(minWidth: 23, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(lesson.title.isEmpty ? localized("小节标题") : lesson.title)
                            .fixedSize(horizontal: false, vertical: true)
                        if let minutes = lesson.minutes {
                            Text(String(format: localized("%d 分钟"), minutes))
                                .font(Typography.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 3)
                    if let record { ProgressSymbol(state: record.state) }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary).font(.caption2)
                }
                .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                #if os(iOS)
                    .frame(minHeight: 44)
                #else
                    .frame(minHeight: 26)
                #endif
                .contentShape(.rect)
                .background {
                    if current {
                        RoundedRectangle(cornerRadius: 9).fill(.tint.opacity(0.12))
                            .padding(.horizontal, -8).padding(.vertical, -4)
                    }
                }
            }
            .multilineTextAlignment(.leading).buttonStyle(.plain)
            .accessibilityValue(expanded ? localized("已展开") : localized("已收起"))
            if expanded {
                if editing {
                    PlanField(localized("小节标题"), text: $lesson.title)
                    PlanField(localized("学习目标"), text: $lesson.objective)
                    PlanField(localized("例子"), text: $lesson.example)
                    if hasLevel {
                        PlanField(
                            localized("动手练习"),
                            text: Binding(get: { lesson.exercise ?? "" }, set: { lesson.exercise = $0 }))
                        minutesField
                    }
                    PlanField(localized("理解检验"), text: $lesson.check)
                    Button(localized("移除本节"), role: .destructive, action: remove).planActionStyle()
                } else {
                    VStack(alignment: .leading, spacing: 15) {
                        detail(localized("学习目标"), lesson.objective)
                        detail(localized("例子"), lesson.example)
                        if let exercise = lesson.exercise, !exercise.isBlank {
                            detail(localized("动手练习"), exercise)
                        }
                        detail(localized("理解检验"), lesson.check)
                        if record != nil, let id = lesson.id {
                            ProgressDetails(id: id, title: lesson.title)
                        }
                        if !current, let select {
                            Button(localized("设为当前节")) { select(chapter, number) }.planActionStyle()
                        }
                    }
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 2) }
                    .padding(.leading, 10).padding(.bottom, 6)
                }
            }
        }
        .onAppear { if lesson.title.isEmpty { expanded = true } }
    }

    private var minutesField: some View {
        let label = localized("预计总时长（分钟）")
        let minutes = Binding<String>(
            get: { lesson.minutes.map { String($0) } ?? "" },
            set: { lesson.minutes = Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        return VStack(alignment: .leading, spacing: 5) {
            Text(label).font(Typography.caption).foregroundStyle(.secondary)
            TextField(label, text: minutes)
                .textFieldStyle(.plain).padding(9).settingsGroup()
                #if os(iOS)
                    .keyboardType(.numberPad)
                #endif
            if !(1...10080).contains(lesson.minutes ?? 0) {
                Text(localized("请输入 1 至 10080 之间的整数。")).font(Typography.caption).foregroundStyle(.orange)
            }
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(Typography.caption).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}
