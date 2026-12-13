import SwiftUI

enum RecordKind: String, Identifiable {
    case review, note
    var id: Self { self }
}

struct CurrentStep: View {
    @EnvironmentObject private var store: MobileStore
    let route: Route
    let record: (RecordKind) -> Void
    let compose: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if store.workspace.journal.entries.contains(where: { $0.position != route.position }) {
                Divider().padding(.bottom, 6)
            }
            Button {
                store.showDetails = true
            } label: {
                HStack(spacing: 6) {
                    if store.workspace.examples.contains(store.plan.id) {
                        Text(localized("离线示例")).foregroundStyle(Color.sprig)
                        Text("·")
                    }
                    Text(route.isCourse ? localized("当前节") : localized("当前阶段"))
                    Image(systemName: "chevron.right").font(.caption2)
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }.buttonStyle(.plain)
            Text(route.position ?? store.plan.name)
                .font(.title2.weight(.medium)).accessibilityAddTraits(.isHeader)
            if let lesson = route.currentLesson {
                Text(lesson.objective).foregroundStyle(.secondary).lineSpacing(4)
                Text(lesson.example).lineSpacing(6).textSelection(.enabled)
                Text(lesson.check).font(.callout).lineSpacing(5)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.sprig.opacity(0.08), in: .rect(cornerRadius: 16))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { lessonActions }
                    VStack(alignment: .leading, spacing: 12) { lessonActions }
                }
            } else if route.current != nil {
                let stage = route.stages[route.stage - 1]
                Text(stage.outcome).foregroundStyle(.secondary).lineSpacing(4)
                ForEach(Array(stage.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)").monospacedDigit().foregroundStyle(Color.sprig)
                        Text(step).lineSpacing(5)
                    }
                }
                Text(stage.checkpoint).font(.callout).foregroundStyle(.secondary)
                Button(localized("记录进展"), systemImage: "square.and.pencil") { record(.note) }
                    .buttonStyle(.glassProminent).controlSize(.large)
            }
            nextButton
        }
    }

    @ViewBuilder private var lessonActions: some View {
        Button(localized("用自己的话复述"), systemImage: "text.bubble") { record(.review) }
            .buttonStyle(.glassProminent).controlSize(.large)
        Button(localized("讲解本节"), systemImage: "book") {
            compose(String(format: localized("请讲解「%@」，举个例子，再让我用自己的话解释。"), route.position ?? ""))
        }.buttonStyle(.glass).controlSize(.large).disabled(!store.draft.isBlank)
    }

    @ViewBuilder private var nextButton: some View {
        if let next = route.followingLesson {
            Button {
                store.update { $0.move(to: next.chapter, lesson: next.lesson) }
            } label: {
                HStack {
                    Text(localized("下一节"))
                    Image(systemName: "arrow.right")
                }
            }
            .frame(minHeight: 44)
        } else if !route.isCourse && route.stage < route.stages.count {
            Button {
                store.update { $0.move(to: route.stage + 1) }
            } label: {
                HStack {
                    Text(localized("下一阶段"))
                    Image(systemName: "arrow.right")
                }
            }
            .frame(minHeight: 44)
        }
    }
}

struct RecordSheet: View {
    let mode: RecordKind
    @EnvironmentObject private var store: MobileStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var prompt: String {
        guard let route = store.plan.route else { return "" }
        if mode == .review { return route.currentLesson?.check ?? "" }
        return route.position ?? ""
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(prompt).font(.headline).lineSpacing(5)
                TextEditor(text: $text)
                    .focused($focused).lineSpacing(5).frame(minHeight: 100)
                Text(localized("保存的笔记只留在本机。带入对话后，仍需你点发送。"))
                    .foregroundStyle(.secondary).font(.footnote)
                Button {
                    let handoff =
                        mode == .review
                        ? String(
                            format: localized("请针对这道题检查我的复述，指出具体误解，并给我一个新例子验证。题目是「%@」，我的解释如下。\n%@"), prompt, text)
                        : text
                    store.draft = handoff
                    dismiss()
                } label: {
                    Text(mode == .review ? localized("带入对话，请助手纠错") : localized("带入对话"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass).controlSize(.large)
                .disabled(text.isBlank || !store.draft.isBlank)
            }
            .padding(22)
            .navigationTitle(mode == .review ? localized("用自己的话复述") : localized("记一笔"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("取消"), systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("保存到本机")) {
                        if store.update({ $0.note(text) }) { dismiss() }
                    }.disabled(text.isBlank)
                }
            }
            .onAppear { focused = true }
            .interactiveDismissDisabled(!text.isEmpty)
        }
    }
}
