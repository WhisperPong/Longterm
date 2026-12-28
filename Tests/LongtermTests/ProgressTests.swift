import Foundation
import Testing

@testable import Longterm

struct ProgressTests {
    private let model = Model(provider: "chatgpt", id: "mock")
    private let answer = "每一次抽样都使用当前前缀所决定的概率分布。"

    @Test func renamingDoesNotCopyAnotherSessionsNextStepIntoThePrompt() throws {
        var workspace = Workspace()
        try workspace.addTestPlan(TestPlans.practice)
        let id = try #require(workspace.plan.route?.topicID)
        let original = workspace.plan.route?.next
        workspace.saveProgress(ProgressRecord(next: "Earlier session only"), for: id)
        let another = Model(provider: "anthropic", id: "new")
        workspace.choose(another, carryingHistory: false)
        var proposal = workspace.plan.editableOutline
        proposal.name = "New name"
        try workspace.editPlan(proposal)
        let turn = workspace.turn(text: "Continue", model: another)
        #expect(turn.prompt.plan?.route.next == original)
        #expect(turn.progress.isEmpty)
        #expect(workspace.progressRecord(for: id).next.isEmpty)
    }

    @Test func editingTheNextStepSupersedesOldGuidanceWithoutLosingProgress() throws {
        var workspace = Workspace()
        try workspace.addTestPlan(TestPlans.practice)
        let id = try #require(workspace.plan.route?.topicID)
        let original = workspace.plan.route?.next
        workspace.saveProgress(
            ProgressRecord(state: .inProgress, learned: "Drew a cup", next: "Repeat yesterday"), for: id)
        let previous = workspace.progressRecord(for: id)
        var outline = workspace.plan.editableOutline
        #expect(outline.route.next == "Repeat yesterday")
        outline.name = "Practice drawing"
        try workspace.editPlan(outline)
        #expect(workspace.plan.route?.next == original)
        #expect(workspace.progressRecord(for: id) == previous)

        outline.route.next = "Add shadows"
        try workspace.editPlan(outline)
        #expect(workspace.plan.nextStep == "Add shadows")
        #expect(workspace.progressRecord(for: id).learned == "Drew a cup")
        #expect(workspace.progressRecord(for: id).state == .inProgress)
        workspace.move(to: 2)
        workspace.move(to: 1)
        #expect(workspace.plan.nextStep == "Add shadows")

        var adjustment = workspace.plan.outline
        adjustment.route.next = "Draw the handle"
        try workspace.record(
            AgentReply(text: "A change", proposal: adjustment),
            for: workspace.turn(text: "Change the next step", model: model))
        #expect(workspace.plan.nextStep == "Add shadows")
        try workspace.confirm(#require(workspace.session.proposal))
        #expect(workspace.plan.nextStep == "Draw the handle")
        #expect(workspace.progressRecord(for: id).next == "Draw the handle")
    }

    private func update(_ kind: ProgressUpdate.Evidence = .explanation, remaining: String = "") -> ProgressUpdate {
        ProgressUpdate(
            kind: kind, learned: "逐步生成", mastered: "能解释采样", remaining: remaining,
            next: "比较两次结果", evidence: answer, completed: true, chapterSummary: "生成与分布的关系")
    }

    @Test func fifthFourthFifthAndRelaunch() throws {
        var space = Workspace()
        var course = TestPlans.course
        course.route.stages[1].lessons.append(course.route.stages[1].lessons[0])
        try space.addTestPlan(course)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }

        let conversation = space.session.id
        space.move(to: 2, lesson: 3)
        let fifth = try #require(space.plan.route?.topicID)
        let chapter = try #require(space.plan.route?.currentStage)
        #expect(space.plan.progress[fifth].state == .notStarted)
        #expect(space.plan.completion == ProgressCount(completed: 0, total: 5))
        try space.record(
            AgentReply(text: "对，请试一个不同的前缀。", progress: update()),
            for: space.turn(text: answer, model: model))
        let original = space.plan.progress[fifth]
        #expect(original.state == .completed)
        #expect(original.mastered == "能解释采样")
        #expect(original.source == space.entries.first?.id)
        #expect(space.plan.progress[chapter.id].learned == "生成与分布的关系")
        #expect(space.plan.progress.count(chapter, course: true) == ProgressCount(completed: 1, total: 3))

        space.move(to: 2, lesson: 2)
        let fourth = try #require(space.plan.route?.topicID)
        #expect(space.plan.progress[fourth].state == .notStarted)
        try space.record(
            AgentReply(text: "再看看例子。", progress: update(.discussion, remaining: "温度的作用")),
            for: space.turn(text: answer, model: model))
        #expect(space.plan.progress[fourth].state == .inProgress)
        #expect(space.plan.progress[fourth].mastered.isEmpty)
        #expect(space.plan.progress[fifth] == original)
        #expect(space.plan.completion.completed == 1)
        try space.save(file)
        space = try Workspace.load(file)
        #expect(space.plan.route?.topicID == fourth)
        #expect(space.plan.progress[fourth].remaining == "温度的作用")

        space.move(to: 2, lesson: 3)
        let back = space.turn(text: "继续", model: model)
        #expect(space.session.id == conversation)
        #expect(space.plan.progress[fifth] == original)
        #expect(back.history.map(\.topicID) == [fifth, fifth, fourth, fourth])
        #expect(back.progress["2.3"]?.mastered == original.mastered)
        #expect(back.progress["2.2"]?.remaining == "温度的作用")
        #expect(back.progress["2.3"]?.source == nil)
        #expect(back.related.map(\.topicID) == [fifth, fifth])
        space.saveProgress(ProgressRecord(state: .completed, learned: "温度"), for: fourth)
        #expect(space.plan.completion.completed == 2)
        space.saveProgress(ProgressRecord(state: .inProgress), for: fifth)
        #expect(space.plan.completion.completed == 1)
    }

    @Test func evidenceAndNavigationCannotCompleteAnUnrelatedTopic() throws {
        var space = Workspace()
        try space.addTestPlan(TestPlans.course)
        let first = try #require(space.plan.route?.topicID)
        let prompt = try #require(space.plan.route?.explanationRequest)
        for (text, kind) in [
            (prompt, ProgressUpdate.Evidence.explanation), ("我懂了", .explanation),
            ("这个例子可以再讲一遍吗？", .explanation), (answer, .practice),
        ] {
            var proposed = update(kind)
            proposed.evidence = text
            try space.record(AgentReply(text: "说明", progress: proposed), for: space.turn(text: text, model: model))
            #expect(space.plan.progress[first].state == .inProgress)
            #expect(space.plan.progress[first].mastered.isEmpty)
        }
        let prior = space.plan.progress[first]
        try space.record(AgentReply(text: "回复", progress: update()), for: space.turn(text: "无关", model: model))
        #expect(space.plan.progress[first] == prior)
        let turn = space.turn(text: answer, model: model)
        space.move(to: 1, lesson: 2)
        let second = try #require(space.plan.route?.topicID)
        try space.record(AgentReply(text: "还有疑问。", progress: update(remaining: "尚需举例")), for: turn)
        #expect(space.plan.progress[first].mastered == "能解释采样")
        #expect(space.plan.progress[first].state == .inProgress)
        #expect(space.plan.progress[second].state == .notStarted)
        #expect(space.plan.completion.completed == 0)
    }

    @Test func identitySurvivesRenameReorderInsertAndAcceptedRevision() throws {
        var space = Workspace()
        try space.addTestPlan(TestPlans.course)
        let first = try #require(space.plan.route?.topicID)
        space.saveProgress(ProgressRecord(state: .completed, learned: "original"), for: first)
        var revised = space.plan.outline
        let duplicate = Lesson(title: "Topic", objective: "Explain", example: "New", check: "Try")
        revised.route.stages[0].lessons.insert(duplicate, at: 0)
        revised.route.stages[0].lessons[1].title = "Renamed"
        revised.route.stages.swapAt(0, 1)
        try space.editPlan(revised)
        let items = try #require(space.plan.route?.stages[1].lessons)
        #expect(items[1].id == first)
        #expect(space.plan.progress[items[1].id].learned == "original")
        #expect(space.plan.progress[items[0].id].state == .notStarted)
        var proposal = space.plan.outline
        proposal.route.stages[1].lessons[1].id = nil
        try space.record(AgentReply(text: "建议", proposal: proposal), for: space.turn(text: "修改", model: model))
        let reviewed = try #require(space.session.proposal)
        try space.confirm(reviewed)
        #expect(space.plan.route?.stages[1].lessons[1].id == first)
        #expect(space.plan.completion.completed == 1)
        var shorter = space.plan.outline
        shorter.route.removeLesson(at: 1, from: 2)
        try space.editPlan(shorter)
        #expect(space.plan.completion == ProgressCount(completed: 0, total: 4))
        #expect(!space.turn(text: "查看", model: model).progress.values.contains { $0.learned == "original" })
    }

    @Test func practiceUsesStagesAndLateReplyGoesToTheOriginatingPlan() throws {
        var space = Workspace()
        try space.addTestPlan(TestPlans.practice)
        let practice = space.plan.id
        let turn = space.turn(text: answer, model: model)
        try space.addTestPlan(TestPlans.course)
        let second = space.plan.id
        try space.record(AgentReply(text: "记录结果", progress: update(.practice)), for: turn)
        #expect(space.plan.id == second)
        #expect(space.plan.completion.completed == 0)
        #expect(space.entries.isEmpty)
        space.resume(practice)
        #expect(space.plan.completion == ProgressCount(completed: 1, total: 2))
        #expect(space.entries.first?.text == answer)
        space.removePlan(practice)
        #expect(throws: CancellationError.self) {
            try space.record(AgentReply(text: "late"), for: turn)
        }
        #expect(space.plan.id == second)
    }

    @Test func switchingProvidersWithoutHistoryIsolatesEvidenceAndSummaries() throws {
        var space = Workspace()
        try space.addTestPlan(TestPlans.course)
        let first = space.session.id
        space.journal.memory = "shared plan preference"
        try space.record(
            AgentReply(text: "secret answer", progress: update()),
            for: space.turn(text: answer, model: model))
        space.library.current.digest = ConversationDigest(through: space.entries.last!.id, text: "secret digest")
        space.draft = "new question"
        let next = Model(provider: "anthropic", id: "new")
        space.choose(next, carryingHistory: false)
        let isolated = space.turn(text: space.draft, model: next)
        let topic = try #require(space.plan.route?.topicID)
        #expect(space.progressRecord(for: topic).evidence.isEmpty)
        #expect(space.progressRecord(for: topic).state == .completed)
        #expect(isolated.history.isEmpty && isolated.related.isEmpty && isolated.progress.isEmpty)
        #expect(isolated.digest == nil && isolated.prompt.plan?.route.brief == nil)
        #expect(isolated.instructions.contains("shared plan preference"))
        #expect(isolated.prompt.text == "new question")
        var discussion = update(.discussion)
        discussion.evidence = "new question"
        discussion.chapterSummary = nil
        try space.record(AgentReply(text: "new reply", progress: discussion), for: isolated)
        let follow = space.turn(text: "more", model: next)
        #expect(follow.progress["1.1"]?.evidence == "")
        #expect(follow.progress["1.1"]?.mastered == "")
        #expect(follow.history.map(\.text) == ["new question", "new reply"])
        space.library.select(first)
        let restored = space.turn(text: "return", model: model)
        #expect(restored.digest?.text == "secret digest")
        #expect(restored.progress["1.1"]?.evidence == answer)
        #expect(space.progressRecord(for: topic).evidence == answer)
        #expect(space.entries.map(\.text) == [answer, "secret answer"])
    }
}
