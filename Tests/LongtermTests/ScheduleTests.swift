import Foundation
import Testing

@testable import Longterm

@Test func scheduleUsesTheLocalCalendarDay() throws {
    let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let midnight = try Date("2026-12-13T16:00:00Z", strategy: .iso8601)
    #expect(DailySchedule.key(for: midnight.addingTimeInterval(-1), timeZone: zone) == "2026-12-13")
    #expect(DailySchedule.key(for: midnight, timeZone: zone) == "2026-12-14")
    #expect(DailySchedule.key(for: midnight, timeZone: .gmt) == "2026-12-13")
}

@Test func dailyChangesSurviveReopeningAndStayOnTheirOwnDay() throws {
    var library = Library()
    library.confirm(Proposal(name: "Piano"))
    let piano = library.plan
    library.startPlan()
    let previous = try JSONEncoder().encode(library)
    #expect(!String(decoding: previous, as: UTF8.self).contains("schedules"))
    library = try JSONDecoder().decode(Library.self, from: previous)
    let day = "2026-12-13"
    var today = library.schedule(for: day)
    #expect(today.tasks.map(\.planID) == [piano.id])
    let extra = DailyTask(planID: piano.id, title: "Record", priority: .high, startMinute: 720)
    today.save(extra)
    today.remove(try #require(today.tasks.first))
    today.order = .time
    library.setSchedule(today, for: day)
    library.confirm(Proposal(name: "Run"))
    let run = library.plan
    let restored = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
    let reopened = restored.schedule(for: day)
    #expect(reopened.order == .time)
    #expect(reopened.tasks == [extra, DailyTask(id: run.id, planID: run.id)])
    let tomorrow = restored.schedule(for: "2026-12-14")
    #expect(tomorrow.tasks.map(\.id) == [piano.id, run.id])
    #expect(tomorrow.tasks.allSatisfy { !$0.done && $0.startMinute == nil })
}

@Test func sortingAndMovingSessionsLeavePlansAndChatUntouched() {
    var library = Library()
    library.confirm(Proposal(name: "A"))
    library.startPlan()
    library.confirm(Proposal(name: "B"))
    let active = library.active
    let selection = library.selection
    let a = DailyTask(id: active[0].id, planID: active[0].id, priority: .low, startMinute: 540)
    let b = DailyTask(id: active[1].id, planID: active[1].id, priority: .high)
    let c = DailyTask(planID: a.planID, priority: .high, startMinute: 600)
    var board = library.schedule(for: "today")
    for task in [a, b, c] { board.save(task) }
    #expect(board.ordered == [b, c, a])
    board.order = .time
    #expect(board.ordered == [a, c, b])
    board.move(b.id, to: a.id)
    #expect(board.order == .manual)
    #expect(board.ordered == [b, a, c])
    board.move(b.id, to: c.id)
    library.setSchedule(board, for: "today")
    #expect(library.schedule(for: "today").ordered == [a, c, b])
    #expect(library.active == active)
    #expect(library.selection == selection)
}

@Test func timeRulerSeparatesOverlapsButReusesAdjacentSlots() {
    let id = UUID()
    let first = DailyTask(planID: id, startMinute: 540)
    let second = DailyTask(planID: id, startMinute: 570)
    let overlap = DailyTask(planID: id, startMinute: 560, duration: 15)
    var board = DailySchedule()
    board.save(second)
    board.save(first)
    board.save(DailyTask(planID: id))
    #expect(!board.overlaps(first))
    #expect(board.overlaps(overlap))
    board.save(overlap)
    #expect(board.tracks.map { $0.map(\.task) } == [[first, second], [overlap]])
    var late = DailyTask(planID: id, startMinute: 1410)
    #expect(!late.endsAfterMidnight)
    #expect(DailyTask.clock(1440) == "24:00")
    late.duration += 5
    #expect(late.endsAfterMidnight)
}

@Test func completedSessionRetainsItsOriginalLessonWhenThePlanMoves() throws {
    let first = PlanStage(title: "A", lessons: [Lesson(title: "One")])
    let second = PlanStage(title: "B", lessons: [Lesson(title: "Two"), Lesson(title: "Three")])
    var plan = Plan(name: "Theory", route: Route(stages: [first, second], lesson: 1))
    var task = DailyTask(planID: plan.id)
    task.toggleCompletion(in: plan)
    plan.route?.move(to: 2, lesson: 2)
    #expect(task.done)
    #expect(task.headline(in: plan) == "1.1  One")
    task.toggleCompletion(in: plan)
    #expect(!task.done)
    #expect(task.headline(in: plan) == "2.2  Three")
    let progress = try #require(plan.route?.progress)
    #expect(progress.position == 3)
    #expect(progress.total == 3)
    plan.route?.move(to: 1)
    #expect(plan.route?.progress?.position == 1)
    let practice = Route(stages: [PlanStage(title: "Record"), PlanStage(title: "Mix")], stage: 2)
    #expect(practice.progress?.position == 2)
    #expect(practice.progress?.total == 2)
    #expect(Route().progress == nil)
}
