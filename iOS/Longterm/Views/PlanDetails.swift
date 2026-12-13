import SwiftUI

struct PlanDetails: View {
    @EnvironmentObject private var store: MobileStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var editing = false
    @State private var memory = false

    private var draft: Proposal? { store.workspace.session.proposal }
    private var title: String {
        if let draft { return draft.route.isCourse ? localized("课程草案") : localized("计划草案") }
        if store.plan.isDraft { return localized("了解起点") }
        return store.plan.route?.isCourse == true ? localized("课程目录") : localized("计划详情")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(localized("关闭"), systemImage: "xmark") { store.showDetails = false }
                    .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
            }.padding(.horizontal, 18).padding(.vertical, 9)
            List {
                if let draft {
                    outline(draft, preview: true)
                } else if !store.plan.isDraft {
                    outline(store.plan.outline, preview: false)
                }
                if let brief = store.workspace.session.brief ?? store.plan.route?.brief {
                    Section(localized("了解起点")) {
                        detail(localized("目标"), brief.goal)
                        detail(localized("当前起点"), brief.baseline)
                        detail(localized("时间与条件"), brief.constraints)
                        if let approach = brief.kind {
                            detail(localized("推进方式"), approach == .course ? localized("系统学习") : localized("实践推进"))
                        }
                        detail(localized("判断依据"), brief.evidence)
                    }
                }
                if !store.plan.isDraft {
                    Section {
                        Button {
                            memory = true
                        } label: {
                            Label(localized("计划记忆"), systemImage: "bookmark")
                        }
                    }
                }
                if draft != nil {
                    Button(localized("暂不采用")) {
                        store.update { $0.discardProposal() }
                        store.showDetails = false
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .disabled(store.busy)
            .safeAreaInset(edge: .bottom) {
                if let draft {
                    HStack(spacing: 12) {
                        Button(localized("编辑")) { editing = true }.buttonStyle(.glass)
                        Button(store.plan.isDraft ? localized("确认创建") : localized("采用修改")) {
                            accept(draft)
                        }.buttonStyle(.glassProminent)
                    }
                    .controlSize(.large).disabled(store.busy).padding()
                }
            }
            .sheet(isPresented: $editing) {
                if let draft { ProposalEditor(proposal: draft) }
            }
            .sheet(isPresented: $memory) { MemoryEditor(text: store.workspace.journal.memory) }
        }
    }

    @ViewBuilder private func detail(_ heading: String, _ text: String) -> some View {
        if !text.isBlank {
            VStack(alignment: .leading, spacing: 6) {
                Text(heading).font(.caption).foregroundStyle(.secondary)
                Text(text).lineSpacing(4).textSelection(.enabled)
            }.padding(.vertical, 4)
        }
    }

    @ViewBuilder private func outline(_ proposal: Proposal, preview: Bool) -> some View {
        let route = proposal.route
        Section {
            Text(proposal.name).font(.headline)
            Text(route.goal).foregroundStyle(.secondary).lineSpacing(4)
            detail(localized("下一步"), route.next)
        } footer: {
            if preview { Text(localized("草案可修改，确认后才会创建。")) }
        }
        ForEach(Array(route.stages.enumerated()), id: \.offset) { index, stage in
            ChapterSection(stage: stage, index: index, route: route, preview: preview) { lesson in
                store.update { $0.move(to: index + 1, lesson: lesson) }
                if sizeClass == .compact { store.showDetails = false }
            }
        }
    }

    private func accept(_ proposal: Proposal) {
        if store.update({ try $0.confirm(proposal) }) { store.showDetails = false }
    }
}

private struct ChapterSection: View {
    let stage: PlanStage
    let index: Int
    let route: Route
    let preview: Bool
    let select: (Int) -> Void

    var body: some View {
        Section {
            Text(stage.outcome).lineSpacing(4)
            if route.isCourse {
                ForEach(Array(stage.lessons.enumerated()), id: \.offset) { number, lesson in
                    let active = route.stage == index + 1 && route.lesson == number + 1
                    if preview {
                        DisclosureGroup("\(index + 1).\(number + 1)  \(lesson.title)") {
                            Text(lesson.objective)
                            Text(lesson.example)
                            Text(lesson.check)
                        }
                    } else {
                        Button {
                            select(number + 1)
                        } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Text("\(index + 1).\(number + 1)").monospacedDigit().foregroundStyle(.secondary)
                                Text(lesson.title).foregroundStyle(.primary)
                                Spacer()
                                if active {
                                    Image(systemName: "location.fill").accessibilityLabel(localized("当前节"))
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ForEach(Array(stage.steps.enumerated()), id: \.offset) { number, step in
                    Text("\(number + 1).  \(step)")
                }
                Text(stage.checkpoint).foregroundStyle(.secondary)
                if !preview {
                    if route.stage == index + 1 {
                        Label(localized("当前阶段"), systemImage: "location.fill")
                    } else {
                        Button(localized("从这里开始")) { select(1) }
                    }
                }
            }
        } header: {
            Text("\(index + 1)  \(stage.title)").font(.headline).textCase(nil)
        } footer: {
            Text(stage.pace)
        }
    }
}

private struct ProposalEditor: View {
    @EnvironmentObject private var store: MobileStore
    @Environment(\.dismiss) private var dismiss
    @State var proposal: Proposal

    var body: some View {
        NavigationStack {
            Form {
                Section(localized("计划详情")) {
                    TextField(localized("计划名称"), text: $proposal.name, axis: .vertical)
                    TextField(localized("目标"), text: $proposal.route.goal, axis: .vertical)
                    TextField(localized("下一步"), text: $proposal.route.next, axis: .vertical)
                }
                ForEach(proposal.route.stages.indices, id: \.self) { i in
                    StageEditor(stage: $proposal.route.stages[i], course: proposal.route.isCourse)
                }
            }
            .navigationTitle(localized("编辑草案")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("保存")) {
                        if store.update({ $0.editProposal(proposal) }) { dismiss() }
                    }.disabled(!proposal.complete)
                }
            }
        }
    }
}

private struct StageEditor: View {
    @Binding var stage: PlanStage
    let course: Bool

    var body: some View {
        Section {
            TextField(localized("标题"), text: $stage.title, axis: .vertical)
            TextField(localized("预期成果"), text: $stage.outcome, axis: .vertical)
            TextField(localized("节奏"), text: $stage.pace, axis: .vertical)
            if course {
                ForEach(stage.lessons.indices, id: \.self) { i in
                    DisclosureGroup(stage.lessons[i].title) {
                        TextField(localized("小节标题"), text: $stage.lessons[i].title, axis: .vertical)
                        TextField(localized("学习目标"), text: $stage.lessons[i].objective, axis: .vertical)
                        TextField(localized("例子"), text: $stage.lessons[i].example, axis: .vertical)
                        TextField(localized("理解检验"), text: $stage.lessons[i].check, axis: .vertical)
                    }
                }
            } else {
                ForEach(stage.steps.indices, id: \.self) { i in
                    TextField(localized("实践步骤"), text: $stage.steps[i], axis: .vertical)
                }
                TextField(localized("回顾"), text: $stage.checkpoint, axis: .vertical)
            }
        }
    }
}

private struct MemoryEditor: View {
    @EnvironmentObject private var store: MobileStore
    @Environment(\.dismiss) private var dismiss
    @State var text: String

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                Text(localized("计划和记忆会随消息发送给所选服务商，仅在此计划中使用。"))
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: $text)
            }.padding(20)
                .navigationTitle(localized("计划记忆")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(localized("取消")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(localized("保存")) {
                            if store.update({ $0.journal.memory = text }) { dismiss() }
                        }
                    }
                }
        }
    }
}
