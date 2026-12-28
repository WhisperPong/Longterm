import SwiftUI

struct TodayView: View {
    @ObservedObject var store: ChatStore
    @Binding var page: Page

    var body: some View {
        TimelineView(.everyMinute) { context in
            let day = DailySchedule.key(for: context.date)
            DailyBoard(
                date: context.date, plans: store.library.active, drafts: store.library.drafts,
                schedule: store.scheduleBinding(for: day),
                newPlan: { goal in
                    if store.startPlan(goal: goal) { page = .plan }
                }
            ) { plan, edit in
                guard store.resume(plan.id) else { return }
                page = edit ? .editor(store.plan.editableOutline) : .plan
            }
            .id(day)
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}
