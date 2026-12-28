import Foundation
import Testing

@testable import Longterm

@Test @MainActor func removingAPlanKeepsOtherDraftsAndPermissions() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ChatStore(url: file)
    let model = Model(provider: "anthropic", id: "test")
    try #require(store.update { try $0.addTestPlan(TestPlans.course) })
    let course = store.plan.id
    store.providers.allow(model, in: course)
    store.startPlan()
    let draft = store.plan.id
    store.providers.allow(model, in: draft)
    try #require(
        store.update {
            try $0.record(
                AgentReply(text: "First question", diagnostic: true), for: $0.turn(text: "Test", model: model))
        })
    store.draft = "unfinished"
    #expect(store.removePlan(course))
    #expect(!store.removePlan(course))
    #expect(store.providers.requiresSendConfirmation(for: model, in: course))
    #expect(!store.providers.requiresSendConfirmation(for: model, in: draft))
    #expect(store.plan.id == draft && store.draft == "unfinished")
    #expect(try Workspace.load(file).library.drafts.map(\.id) == [draft])
    #expect(store.removePlan(draft))
    let empty = try Workspace.load(file)
    #expect(empty.library.active.isEmpty && empty.library.drafts.isEmpty)
    #expect(empty.journals[draft] == nil && empty.plan.id != draft)
    #expect(store.providers.requiresSendConfirmation(for: model, in: draft))
}

@Test func interfaceLanguages() {
    #expect(AppLanguage.chinese.string("选择模型") == "选择模型")
    #expect(AppLanguage.english.string("选择模型") == "Select model")
    #expect(AppLanguage.english.string("新建计划") == "New plan")
    #expect(AppLanguage.english.string("模型服务商") == "Model providers")
    #expect(AppLanguage.english.string("今日") == "Today")
}

@Test func prioritiesPreserveProgress() {
    var library = Library()
    let route = Route(goal: "A", stages: ["1", "2", "3"].map { PlanStage(title: $0) }, stage: 2, next: "Continue")
    library.confirm(Proposal(name: "First", route: route))
    let first = library.plan
    library.current.draft = "Keep my place"
    library.startPlan()
    #expect(library.active.count == 1)
    library.confirm(Proposal(name: "Second"))
    var today = library.schedule(for: "today")
    today.move(library.plan.id, to: first.id)
    library.setSchedule(today, for: "today")
    #expect(library.schedule(for: "today").ordered.map(\.planID) == [library.plan.id, first.id])
    #expect(library.active.map(\.name) == ["First", "Second"])
    library.resume(first.id)
    #expect(library.current.draft == "Keep my place")
    #expect(library.plan.route?.current == "2")
}

@Test @MainActor func sharedStoreRestoresEachConversationAndKeepsNotesLocal() throws {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ChatStore(url: file)
    let a = Model(provider: "openai", id: "a")
    let b = Model(provider: "anthropic", id: "b")
    #expect(
        store.update {
            try $0.addTestPlan(TestPlans.course)
            $0.choose(a)
            $0.note("local only")
            try $0.record(AgentReply(text: "first reply"), for: $0.turn(text: "first", model: a))
        })
    let first = store.current.id
    #expect(store.messages.map(\.role) == [.note, .user, .assistant])
    #expect(store.shouldAskAboutHistory(b))
    #expect(!store.shouldAskAboutHistory(Model(provider: "openai", id: "different")))
    store.useOnlyPlan(with: b)
    #expect(store.messages.isEmpty)
    #expect(
        store.update { try $0.record(AgentReply(text: "second reply"), for: $0.turn(text: "second", model: b)) })
    let second = store.current.id
    let active = store.plan.id
    let resumed = ChatStore(url: file)
    #expect(resumed.plan.id == active && resumed.current.id == second)
    #expect(resumed.messages.map(\.text) == ["second", "second reply"])
    resumed.select(first)
    #expect(resumed.messages.map(\.text) == ["local only", "first", "first reply"])
    #expect(resumed.workspace.turn(text: "continue", model: a).history.map(\.text) == ["first", "first reply"])
    resumed.startPlan()
    resumed.resume(active)
    #expect(resumed.current.id == first)
}
