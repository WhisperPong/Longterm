import SwiftUI

struct PlanDetails: View {
    @EnvironmentObject private var store: ChatStore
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
                Text(title).font(.headline.weight(.medium)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(localized("关闭"), systemImage: "xmark") { store.showDetails = false }
                    .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
            }.padding(.horizontal, 18).padding(.vertical, 9)
            List {
                if let draft {
                    outline(draft, preview: true)
                } else if !store.plan.isDraft {
                    outline(store.plan.editableOutline, preview: false)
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
                let sessions = store.library.currentPlanSessions
                if sessions.count > 1 {
                    Section(localized("历史记录")) {
                        ForEach(sessions) { session in
                            Button {
                                store.select(session.id)
                            } label: {
                                HStack {
                                    Text(session.title.isBlank ? localized("未命名记录") : session.title).lineLimit(2)
                                    Spacer()
                                    if store.current.id == session.id { Image(systemName: "checkmark") }
                                }
                            }.disabled(store.current.id == session.id)
                        }
                    }
                }
                if !store.plan.isDraft {
                    Section {
                        if draft == nil {
                            Button(localized("编辑计划"), systemImage: "slider.horizontal.3") { editing = true }
                        }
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
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .disabled(store.busy)
            .safeAreaInset(edge: .bottom) {
                if let draft {
                    HStack(spacing: 12) {
                        Button(localized("编辑")) { editing = true }.buttonStyle(.glass)
                        Button(store.plan.isDraft ? localized("确认创建") : localized("采用修改")) {
                            store.confirm(draft)
                        }.buttonStyle(.glassProminent)
                    }
                    .controlSize(.large).disabled(store.busy).padding()
                }
            }
            .sheet(isPresented: $editing) {
                ProposalEditor(proposal: draft ?? store.plan.editableOutline, isDraft: draft != nil)
                    .deferSyncWhileEditing()
            }
            .sheet(isPresented: $memory) {
                MemoryEditor(text: store.workspace.journal.memory).deferSyncWhileEditing()
            }
        }
        .background {
            LinearGradient(
                colors: [.indigo.opacity(0.08), Color.sprig.opacity(0.025)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ).ignoresSafeArea()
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
            if preview {
                Text(
                    store.plan.isDraft
                        ? localized("可以在对话里提出修改。确认创建后，第一步会出现在「今日」。")
                        : localized("草案可修改，确认后才会创建。"))
            }
        }
        RouteStages(
            route: .constant(route), editing: false, plan: preview ? nil : store.plan,
            expandLevel: store.levelAction
        ) { chapter, lesson in
            if preview {
                var revised = proposal
                revised.route.move(to: chapter, lesson: lesson)
                store.update { $0.editProposal(revised) }
            } else {
                select(chapter, lesson: lesson)
            }
        }
        .font(Typography.interface)
    }

    private func select(_ stage: Int, lesson: Int = 1) {
        if store.update({ $0.move(to: stage, lesson: lesson) }), sizeClass == .compact {
            store.showDetails = false
        }
    }

}

private struct ProposalEditor: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State var proposal: Proposal
    let isDraft: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PlanField(localized("计划名称"), text: $proposal.name)
                    PlanField(localized("目标"), text: $proposal.route.goal)
                    Text(proposal.route.heading).font(Typography.section)
                    RoutePositionPickers(route: $proposal.route)
                        .pickerStyle(.menu)
                    RouteStages(route: $proposal.route, editing: true)
                    PlanField(localized("下一步"), text: $proposal.route.next)
                    if !proposal.complete {
                        Text(localized("请补全目标、下一步和各阶段的内容。"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .font(Typography.interface)
                .padding(22)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isDraft ? localized("编辑草案") : localized("编辑计划"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("保存")) {
                        let saved = store.update { workspace in
                            if isDraft {
                                workspace.editProposal(proposal)
                            } else {
                                try workspace.editPlan(proposal)
                            }
                        }
                        if saved { dismiss() }
                    }.disabled(!proposal.complete || store.busy)
                }
            }
        }
    }
}

private struct MemoryEditor: View {
    @EnvironmentObject private var store: ChatStore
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
