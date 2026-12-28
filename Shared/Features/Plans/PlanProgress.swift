import SwiftUI

struct PlanPosition: View {
    @EnvironmentObject private var store: ChatStore
    @ViewState private var editingProgress = false
    @Binding var choosingModel: Bool
    var dismissKeyboard: () -> Void = {}

    private var plan: Plan { store.plan }
    private var busy: Bool { store.busy || store.current.proposal != nil }
    private var route: Route { plan.route ?? Route() }

    private func study(_ activity: StudyActivity? = nil) {
        dismissKeyboard()
        guard store.selectedModel != nil else {
            choosingModel = true
            return
        }
        if let activity { store.startActivity(activity) } else { store.explainLesson() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            #if os(iOS)
                positionAndControls.buttonStyle(CompactGlassButtonStyle())
            #else
                positionAndControls.buttonStyle(.glass).controlSize(.large)
            #endif
            let focus = plan.nextStep
            if !focus.isEmpty {
                Text(focus).lineLimit(2).foregroundStyle(.secondary).help(focus)
            }
            Divider().padding(.top, 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $editingProgress) {
            if let id = route.topicID, let title = route.position {
                ProgressEditor(
                    id: id, title: title, chapter: false, record: store.workspace.progressRecord(for: id)
                )
                .deferSyncWhileEditing()
            }
        }
        #if os(iOS)
            .font(.subheadline)
        #endif
    }

    private var positionAndControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                positionMenu.frame(minWidth: 94, idealWidth: 120, maxWidth: .infinity, alignment: .leading)
                controls.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                positionMenu
                HStack(spacing: 8) { controls }
            }
        }
    }

    @ViewBuilder private var positionMenu: some View {
        if let current = route.position {
            Menu {
                ForEach(route.stages.indices, id: \.self) { index in
                    let stage = route.stages[index]
                    if route.isCourse {
                        Menu("\(index + 1)  \(stage.title)") {
                            ForEach(stage.lessons.indices, id: \.self) { number in
                                destination(
                                    stage.lessons[number].title, stage: index + 1, lesson: number + 1)
                            }
                        }
                    } else {
                        destination(stage.title, stage: index + 1)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    PlanSymbol(plan: plan)
                    if !route.isCourse {
                        Text("\(route.stage) / \(route.stages.count)").monospacedDigit().foregroundStyle(
                            .secondary)
                    }
                    Text(current).font(Typography.section)
                        #if os(iOS)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        #else
                            .lineLimit(1)
                        #endif
                    Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain).menuIndicator(.hidden)
            #if os(iOS)
                .frame(minHeight: 44)
            #endif
            .disabled(busy)
            .help(route.isCourse ? localized("切换章节") : localized("切换阶段"))
        }
    }

    @ViewBuilder private var controls: some View {
        if route.isCourse {
            Button(action: { study() }) {
                Text(localized("讲解本节")).lineLimit(1)
                    #if os(macOS)
                        .padding(.horizontal, 4)
                    #endif
            }
            .fixedSize()
            .disabled(!store.canUseLessonControls)
            .help(localized("请助手讲解当前节并给出一个例子"))
            Menu {
                ForEach(StudyActivity.allCases, id: \.rawValue) { activity in
                    Button(activity.title) { study(activity) }
                }
            } label: {
                Text(localized("学习活动"))
            }
            .fixedSize()
            .disabled(!store.canUseLessonControls)
            .help(localized("学习活动")).accessibilityLabel(localized("学习活动"))
            if let next = route.followingLesson {
                nextButton(localized("下一节")) { store.moveTo(next.chapter, lesson: next.lesson) }
            }
        } else {
            if route.topicID != nil {
                Button(localized("记录进展")) { editingProgress = true }
                    .disabled(busy)
            }
            if route.stage < route.stages.count {
                nextButton(localized("下一阶段")) { store.moveTo(route.stage + 1) }
            }
        }
    }

    private func nextButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            #if os(iOS)
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
            #else
                Text(label)
            #endif
        }
        #if os(iOS)
            .buttonBorderShape(.circle)
        #endif
        .disabled(busy)
        .help(label).accessibilityLabel(label)
    }

    private func destination(_ title: String, stage: Int, lesson: Int? = nil) -> some View {
        let current = plan.route?.stage == stage && plan.route?.lesson == lesson
        return Button {
            store.moveTo(stage, lesson: lesson ?? 1)
        } label: {
            let item = route.stages[stage - 1]
            let id = lesson.flatMap { item.lessons[$0 - 1].id } ?? item.id
            Label(title, systemImage: current ? "location.fill" : plan.progress[id].state.symbol)
        }
        .disabled(current)
    }
}
