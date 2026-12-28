import SwiftUI

struct PlanInspector: View {
    @ObservedObject var store: ChatStore
    @Binding var open: Bool
    @ViewState private var editing = false
    @ViewState private var showPrevious = false

    private var generating: Bool { store.generatingPlan && store.replying == store.current.id }
    private var browsingPlan: Bool { store.plan.route != nil && store.current.proposal == nil }
    private var ready: Bool { !generating && store.current.readyToDraft }
    private var course: Bool {
        (browsingPlan && store.plan.route?.isCourse == true) || store.current.brief?.kind == .course
            || store.current.proposal?.route.isCourse == true
    }
    private var tint: Color {
        store.plan.isDraft ? (course ? .indigo : .teal) : store.plan.color
    }

    private var title: String {
        if browsingPlan { return course ? localized("课程目录") : localized("计划详情") }
        if ready { return localized("起点已就绪") }
        if store.current.proposal == nil && !generating { return localized("了解起点") }
        if course && store.plan.isDraft { return localized("课程草案") }
        return store.plan.isDraft ? localized("计划草案") : localized("调整建议")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: course ? "book" : store.current.proposal == nil && !generating ? "scope" : "map")
                    .foregroundStyle(tint)
                Text(title).font(Typography.section).lineLimit(2)
                if browsingPlan, course, let route = store.plan.route {
                    Text(String(format: localized("%d 章 · %d 节"), route.stages.count, route.lessonCount))
                        .font(Typography.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if store.replying == store.current.id { ProgressView().controlSize(.mini) }
                if ready && !editing {
                    Button(course ? localized("生成课程草案") : localized("生成计划草案"), action: store.generatePlan)
                        .buttonStyle(.glassProminent).controlSize(.large)
                        .disabled(!store.canGeneratePlan)
                } else if store.current.proposal != nil {
                    Menu {
                        Button(store.plan.isDraft ? localized("返回起点讨论") : localized("忽略建议")) {
                            store.dismissProposal()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 32, height: 32)
                    .disabled(store.busy)
                    .help(localized("更多操作")).accessibilityLabel(localized("更多操作"))
                }
                Button {
                    open = false
                } label: {
                    Image(systemName: "xmark").frame(width: 32, height: 32).contentShape(.rect)
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(localized("收起侧栏")).accessibilityLabel(localized("收起侧栏"))
            }
            .padding(.leading, 18).padding(.trailing, 10).frame(minHeight: 54)

            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if browsingPlan {
                            route(.constant(store.plan.outline))
                        } else if generating {
                            Text(course ? localized("正在编排章节与例子…") : localized("正在编排阶段与具体步骤…"))
                                .foregroundStyle(.secondary)
                            ForEach(Array(store.liveStages.enumerated()), id: \.offset) { index, stage in
                                preview(stage, number: index + 1)
                            }
                        } else if let proposal = store.current.proposal {
                            route(Binding(get: { store.current.proposal ?? proposal }, set: store.editProposal))
                        } else if let brief = store.current.brief {
                            startingPoint(Binding(get: { store.current.brief ?? brief }, set: store.editBrief))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .disabled(editing && store.busy)
                }
                .id(store.current.proposal != nil ? "outline" : generating ? "preview" : "brief")
                .onChange(of: browsingPlan ? store.plan.route?.position : nil, initial: true) {
                    if browsingPlan, let route = store.plan.route, let lesson = route.lesson {
                        proxy.scrollTo("\(route.stage).\(lesson)", anchor: .center)
                    }
                }
            }
            if !browsingPlan {
                Divider()
                footer
            }
        }
        .font(Typography.interface)
        .tint(tint)
        .background {
            if editing { Color.clear.deferSyncWhileEditing() }
        }
        .background {
            Color(nsColor: .textBackgroundColor)
            LinearGradient(
                colors: [tint.opacity(0.14), tint.opacity(0.065), .teal.opacity(0.055)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .onChange(of: store.current.proposal != nil) {
            editing = false
            showPrevious = false
        }
        .onChange(of: store.busy) { if store.busy { editing = false } }
    }

    private func preview(_ stage: StagePreview, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(course ? String(format: localized("第 %d 章"), number) : "\(number).")
                    .font(Typography.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                Text(stage.title).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(stage.lessons.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text("\(number).\(index + 1)").monospacedDigit().fixedSize()
                    Text(stage.lessons[index]).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary).padding(.leading, 12)
            }
        }
    }

    @ViewBuilder private func startingPoint(_ item: Binding<PlanBrief>) -> some View {
        let brief = item.wrappedValue
        if editing {
            PlanField(localized("目标"), text: item.goal)
            PlanField(localized("当前起点"), text: item.baseline)
            PlanField(localized("时间与条件"), text: item.constraints)
        } else {
            section(localized("目标"), brief.goal)
            if !brief.baseline.isBlank { section(localized("当前起点"), brief.baseline) }
            if !brief.constraints.isBlank {
                section(localized("时间与条件"), brief.constraints)
            }
        }
        if let kind = brief.kind {
            LabeledContent {
                if editing {
                    Picker(localized("推进方式"), selection: item.kind) {
                        Text(localized("系统学习")).tag(PlanKind.course)
                        Text(localized("实践推进")).tag(PlanKind.practice)
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                } else {
                    Text(kind == .course ? localized("系统学习") : localized("实践推进"))
                        .foregroundStyle(.primary)
                }
            } label: {
                Text(localized("推进方式")).font(Typography.caption).foregroundStyle(.secondary)
            }
        }
        if !brief.evidence.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(localized("判断依据")).font(Typography.caption).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(.tertiary).frame(width: 3)
                    Text(brief.evidence).textSelection(.enabled)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        if !brief.question.isBlank {
            Divider()
            section(localized("接下来想了解"), brief.question)
        }
        if let previous = store.current.previousProposal {
            DisclosureGroup(localized("之前的提纲"), isExpanded: $showPrevious) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(previous.name).font(Typography.section)
                    Text(previous.route.goal).foregroundStyle(.secondary)
                    RouteStages(route: .constant(previous.route), editing: false)
                    section(localized("下一步"), previous.route.next)
                }.padding(.top, 10)
            }
        }
    }

    private func section(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Typography.caption).foregroundStyle(.secondary)
            if value.isEmpty {
                Text(localized("待了解")).foregroundStyle(.tertiary)
            } else {
                Text(value).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func route(_ draft: Binding<Proposal>) -> some View {
        let proposal = draft.wrappedValue
        if editing {
            PlanField(localized("计划名称"), text: draft.name)
            PlanField(localized("目标"), text: draft.route.goal)
            PlanField(localized("下一步"), text: draft.route.next)
        } else if !browsingPlan {
            VStack(alignment: .leading, spacing: 10) {
                Text(proposal.name).font(Typography.panelTitle).textSelection(.enabled)
                Text(proposal.route.goal).foregroundStyle(Color.primary.opacity(0.72)).textSelection(.enabled)
            }
            if !proposal.route.isCourse, let brief = proposal.route.brief {
                section(localized("当前起点"), brief.baseline)
            }
            section(proposal.route.isCourse ? localized("从这里开始") : localized("下一步"), proposal.route.next)
        }
        VStack(alignment: .leading, spacing: 3) {
            if !browsingPlan {
                Text(proposal.route.heading).font(Typography.caption).foregroundStyle(.secondary)
            }
            RouteStages(
                route: draft.route, editing: editing, plan: browsingPlan ? store.plan : nil,
                expandLevel: store.levelAction,
                selectLesson: lessonAction)
        }
    }

    private var lessonAction: ((Int, Int) -> Void)? {
        guard !store.busy else { return nil }
        return { chapter, lesson in selectLesson(chapter, lesson) }
    }

    private func selectLesson(_ chapter: Int, _ lesson: Int) {
        if var proposal = store.current.proposal {
            proposal.route.move(to: chapter, lesson: lesson)
            store.editProposal(proposal)
        } else {
            store.moveTo(chapter, lesson: lesson)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !generating, let stage = store.liveStages.last {
                Text(localized("正在调整路线…") + " " + stage.title)
                    .font(Typography.caption).foregroundStyle(.secondary).lineLimit(2)
            } else if let proposal = store.current.proposal, !proposal.complete {
                Text(course ? localized("请补全目标、下一步和各章各节的内容。") : localized("请补全目标、下一步和各阶段的内容。")).font(
                    Typography.caption
                )
                .foregroundStyle(.secondary)
            } else if store.plan.isDraft && store.current.proposal != nil && !editing && !store.busy {
                Text(localized("可以在对话里提出修改。确认创建后，第一步会出现在「今日」。"))
                    .font(Typography.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if generating && course && !store.liveStages.isEmpty {
                    let count = store.liveStages.reduce(0) { $0 + $1.lessons.count }
                    Text(String(format: localized("%d 章 · %d 节"), store.liveStages.count, count))
                        .font(Typography.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else if !generating {
                    Button(
                        editing ? localized("完成编辑") : localized("修改"),
                        systemImage: editing ? "checkmark" : "pencil"
                    ) {
                        editing.toggle()
                    }
                    .labelStyle(.titleAndIcon).buttonStyle(.borderless)
                    .disabled(store.busy)
                }
                Spacer()
                if generating {
                    Button(localized("停止生成"), action: store.stop)
                } else if let proposal = store.current.proposal {
                    Button(store.plan.isDraft ? localized("确认创建") : localized("采纳调整")) {
                        store.confirm(proposal)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(store.busy || !proposal.complete)
                } else if ready {
                    Text(store.draft.isBlank ? localized("草案可修改，确认后才会创建。") : localized("先发送输入框里的补充，或清空后生成。"))
                        .font(Typography.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                } else if store.current.previousProposal != nil && store.current.brief?.question.isEmpty == true {
                    Button(localized("继续了解起点"), action: store.continueInterview)
                        .buttonStyle(.glassProminent).disabled(!store.canContinueInterview)
                } else {
                    Label(localized("等待补充"), systemImage: "ellipsis.bubble")
                        .font(Typography.caption).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.glass).controlSize(.large)
        .padding(.horizontal, 18).padding(.vertical, 14)
    }
}
