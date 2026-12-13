import SwiftUI

struct PlanPosition: View {
    @ObservedObject var store: ChatStore

    var body: some View {
        let route = store.plan.outline.route
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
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
                            PlanSymbol(plan: store.plan)
                            if !route.isCourse {
                                Text("\(route.stage) / \(route.stages.count)").monospacedDigit().foregroundStyle(
                                    .secondary)
                            }
                            Text(current).font(Typography.section).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain).menuIndicator(.hidden)
                    .disabled(store.busy)
                    .help(route.isCourse ? localized("切换章节") : localized("切换阶段"))
                }
                if route.isCourse {
                    Spacer(minLength: 2)
                    Button(action: store.explainLesson) {
                        Text(localized("讲解本节")).padding(.horizontal, 4).lineLimit(1)
                    }
                    .fixedSize().buttonStyle(.glass).controlSize(.large)
                    .disabled(!store.canExplainLesson)
                    .help(localized("请助手讲解当前节并给出一个例子"))
                    if let next = route.followingLesson {
                        Button {
                            store.moveTo(next.chapter, lesson: next.lesson)
                        } label: {
                            Image(systemName: "chevron.forward").frame(width: 16, height: 16)
                        }
                        .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                        .disabled(store.busy)
                        .help(localized("下一节")).accessibilityLabel(localized("下一节"))
                    }
                }
            }
            let focus = route.next.isEmpty ? route.goal : route.next
            if !focus.isEmpty {
                Text(focus).lineLimit(2).foregroundStyle(.secondary).help(focus)
            }
            Divider().padding(.top, 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func destination(_ title: String, stage: Int, lesson: Int? = nil) -> some View {
        let current = store.plan.route?.stage == stage && store.plan.route?.lesson == lesson
        return Button {
            store.moveTo(stage, lesson: lesson ?? 1)
        } label: {
            if current { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
        .disabled(current)
    }
}
