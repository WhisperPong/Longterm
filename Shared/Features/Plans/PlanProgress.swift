import SwiftUI

struct PlanPosition: View {
    let plan: Plan
    let busy: Bool
    let canExplainLesson: Bool
    let explainLesson: () -> Void
    let startActivity: (StudyActivity) -> Void
    let moveTo: (Int, Int) -> Void

    private var route: Route { plan.outline.route }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            #if os(iOS)
                positionAndControls.buttonStyle(CompactGlassButtonStyle())
            #else
                if route.isCourse {
                    positionAndControls.buttonStyle(.glass).controlSize(.large)
                } else {
                    positionMenu
                }
            #endif
            let suggested = plan.progress[route.topicID].next
            let focus = suggested.isBlank ? (route.next.isEmpty ? route.goal : route.next) : suggested
            if !focus.isEmpty {
                Text(focus).lineLimit(2).foregroundStyle(.secondary).help(focus)
            }
            Divider().padding(.top, 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            Button(action: explainLesson) {
                Text(localized("讲解本节")).lineLimit(1)
                    #if os(macOS)
                        .padding(.horizontal, 4)
                    #endif
            }
            .fixedSize()
            .disabled(!canExplainLesson)
            .help(localized("请助手讲解当前节并给出一个例子"))
            Menu {
                ForEach(StudyActivity.allCases, id: \.rawValue) { activity in
                    Button(activity.title) { startActivity(activity) }
                }
            } label: {
                Image(systemName: "graduationcap")
            }
            .menuIndicator(.hidden).buttonBorderShape(.circle).fixedSize()
            .disabled(!canExplainLesson)
            .help(localized("学习活动")).accessibilityLabel(localized("学习活动"))
            if let next = route.followingLesson {
                nextButton(localized("下一节")) { moveTo(next.chapter, next.lesson) }
            }
        } else if route.stage < route.stages.count {
            nextButton(localized("下一阶段")) { moveTo(route.stage + 1, 1) }
        }
    }

    private func nextButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.forward")
                #if os(iOS)
                    .font(.caption.weight(.semibold))
                #else
                    .frame(width: 16, height: 16)
                #endif
        }
        .buttonBorderShape(.circle)
        .disabled(busy)
        .help(label).accessibilityLabel(label)
    }

    private func destination(_ title: String, stage: Int, lesson: Int? = nil) -> some View {
        let current = plan.route?.stage == stage && plan.route?.lesson == lesson
        return Button {
            moveTo(stage, lesson ?? 1)
        } label: {
            let item = route.stages[stage - 1]
            let id = lesson.flatMap { item.lessons[$0 - 1].id } ?? item.id
            Label(title, systemImage: current ? "location.fill" : plan.progress[id].state.symbol)
        }
        .disabled(current)
    }
}
