import SwiftUI

extension ChatStore {
    func scheduleBinding(for day: String) -> Binding<DailySchedule> {
        Binding(get: { self.library.schedule(for: day) }, set: { self.setSchedule($0, for: day) })
    }
}

struct TodayView: View {
    @ObservedObject var store: ChatStore
    @Binding var page: Page

    var body: some View {
        TimelineView(.everyMinute) { context in
            let day = DailySchedule.key(for: context.date)
            let plans = store.library.active
            DailyBoard(
                date: context.date, plans: plans, schedule: store.scheduleBinding(for: day),
                newPlan: {
                    store.startPlan()
                    page = .plan
                }
            ) { plan, edit in
                store.resume(plan.id)
                page = edit ? .editor(plan.outline) : .plan
            }
            .id(day)
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}
