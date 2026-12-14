import Foundation
import Testing

@testable import Longterm

@AgentActor
struct ContextTests {
    typealias Object = [String: Any]
    private let model = Model(provider: "chatgpt", id: "mock", contextWindow: 16_384)

    private func history(_ count: Int = 50, repetitions: Int = 30) throws -> Workspace {
        var space = Workspace()
        try space.addTestPlan(TestPlans.course)
        let first = space.plan.route?.topicID
        space.move(to: 2, lesson: 2)
        let last = space.plan.route?.topicID
        for i in 0..<count {
            let topic = i == 0 ? first : last
            space.journal.entries.append(ChatEntry(role: .user, text: "U\(i) 我想再试一次。", topicID: topic))
            let text = String(repeating: "比较两个输出之间的差异。", count: repetitions)
            space.journal.entries.append(ChatEntry(role: .assistant, text: "A\(i) " + text, topicID: topic))
        }
        space.note("PRIVATE_NOTE")
        return space
    }

    private func respond(_ text: String, _ receive: (String) throws -> Bool) throws {
        _ = try receive(json(["type": "response.output_text.delta", "delta": text]))
        _ = try receive(json(["type": "response.completed", "response": ["output": []]]))
    }

    private func tool(_ name: String, _ args: Object, _ receive: (String) throws -> Bool) throws {
        let call = [
            "type": "function_call", "name": name, "namespace": "longterm",
            "call_id": "c_" + name, "arguments": try json(args),
        ]
        _ = try receive(json(["type": "response.completed", "response": ["output": [call]]]))
    }

    @Test func summaryThenRecentTurnsThenReturnToEarlierLesson() async throws {
        var space = try history(20)
        let turn = space.turn(text: "先继续", model: model)
        var calls = 0
        var visible = ""
        let result = try await AgentBridge().run(turn) { data, receive in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let input = try #require(body["input"] as? [Object])
            let prompt = try #require(body["instructions"] as? String)
            #expect(!String(decoding: data, as: UTF8.self).contains("PRIVATE_NOTE"))
            calls += 1
            if calls == 1 {
                #expect(body["tools"] == nil && body["tool_choice"] == nil)
                #expect(input.count == 1)
                let text = try #require(input.first?["content"] as? String)
                #expect(text.contains("U0 ") && !text.contains("U19 "))
                try respond("接续记录：练习比较", receive)
            } else {
                #expect(prompt.contains("接续记录：练习比较"))
                #expect(body["tools"] != nil && input.count < 40)
                #expect(input.first?["role"] as? String == "user")
                #expect(input.last?["content"] as? String == "先继续")
                #expect(input[input.count - 2]["role"] as? String == "assistant")
                #expect((input[input.count - 2]["content"] as? String)?.hasPrefix("A19 ") == true)
                #expect(input.count % 2 == 1)
                try respond("回复", receive)
            }
        } update: { text, _ in
            visible = text
        }
        #expect(calls == 2 && visible == "回复")
        let digest = try #require(result.digest)
        let through = try #require(space.entries.firstIndex { $0.id == digest.through })
        #expect(space.entries[through].role == .assistant)
        try space.record(result, for: turn)
        #expect(space.entries.count == 43)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try space.save(file)
        space = try Workspace.load(file)
        space.move(to: 1)
        let back = space.turn(text: "当时怎么说的？", model: model)
        #expect(back.digest == digest)
        #expect(back.history.first?.id == space.entries[through + 1].id)
        #expect(back.related.first?.text.hasPrefix("U0 ") == true)
        _ = try await AgentBridge().run(back) { data, receive in
            calls += 1
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let prompt = try #require(body["instructions"] as? String)
            #expect(prompt.contains(digest.text))
            #expect(prompt.contains("U0 "))
            #expect(!prompt.contains("PRIVATE_NOTE"))
            try respond("接着上次继续。", receive)
        } update: { _, _ in
        }
        #expect(calls == 3)
    }

    @Test(arguments: [true, false])
    func unavailableOrDisabledSummaryPreservesCompleteTranscript(_ automatic: Bool) async throws {
        let space = try history()
        let turn = space.turn(text: "question", model: model, automaticSummaries: automatic)
        var calls = 0
        let reply = try await AgentBridge().run(turn) { data, receive in
            calls += 1
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            if body["tools"] == nil { throw URLError(.timedOut) }
            let input = try #require(body["input"] as? [Object])
            #expect(input.count < 100 && input.count > 1)
            #expect(input.first?["role"] as? String == "user")
            #expect(input.last?["content"] as? String == "question")
            try respond("answer", receive)
        } update: { _, _ in
        }
        #expect(calls == (automatic ? 2 : 1))
        #expect(reply.digest == nil && reply.text == "answer")
        #expect(space.entries.count == 101)
    }

    @Test func compactOnlyTheNewPrefixAndKeepOldSummaryOnFailure() async throws {
        var space = try history()
        let old = ConversationDigest(through: space.entries[5].id, text: "PREVIOUS_SUMMARY")
        space.library.current.digest = old
        let turn = space.turn(text: "continue", model: model)
        var calls = 0
        let reply = try await AgentBridge().run(turn) { data, receive in
            calls += 1
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let content = String(decoding: data, as: UTF8.self)
            #expect(content.contains(old.text))
            #expect(!content.contains("U0 "))
            if body["tools"] == nil {
                #expect(content.contains("U3 "))
                _ = try receive(json(["type": "response.incomplete"]))
            } else {
                try respond("answer", receive)
            }
        } update: { _, _ in
        }
        #expect(calls == 2 && reply.digest == nil)
        try space.record(reply, for: turn)
        #expect(space.session.digest == old)
    }

    @Test func aSmallerWindowAdvancesOnlyThroughExchangesActuallySummarized() async throws {
        var space = try history(140)
        var start = 0
        for i in 1...2 {
            let turn = space.turn(text: "continue \(i)", model: model)
            var source = ""
            var calls = 0
            let reply = try await AgentBridge().run(turn) { data, receive in
                calls += 1
                let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
                let input = try #require(body["input"] as? [Object])
                if body["tools"] == nil {
                    source = try #require(input.first?["content"] as? String)
                    if i == 2 { #expect(source.contains("summary 1")) }
                    try respond("summary \(i)", receive)
                } else {
                    #expect(input.first?["role"] as? String == "user")
                    #expect(input.last?["content"] as? String == turn.prompt.text)
                    try respond("reply", receive)
                }
            } update: { _, _ in
            }
            #expect(calls == 2)
            let digest = try #require(reply.digest)
            let end = try #require(space.entries.firstIndex { $0.id == digest.through })
            #expect(end > start && end < 140)
            #expect(space.entries[end].role == .assistant)
            for entry in space.entries[start...end] { #expect(source.contains(entry.text)) }
            #expect(!source.contains(space.entries[end + 1].text))
            start = end + 1
            try space.record(reply, for: turn)
        }
    }

    @Test func shortTurnsAreNotCutAtTwentyMessages() async throws {
        let space = try history(24, repetitions: 1)
        let turn = space.turn(text: "go", model: model)
        _ = try await AgentBridge().run(turn) { data, receive in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let input = try #require(body["input"] as? [Object])
            #expect(input.count == 49)
            #expect(input.first?["content"] as? String == "U0 我想再试一次。")
            try respond("ok", receive)
        } update: { _, _ in
        }
    }

    @Test func oversizedCurrentInputFailsLocallyWithoutDroppingIt() async throws {
        let space = try history(1, repetitions: 1)
        let turn = space.turn(text: String(repeating: "字", count: 25_000), model: model)
        do {
            _ = try await AgentBridge().run(turn) { _, _ in
                Issue.record("Oversized input should fail before transport")
            } update: { _, _ in
            }
            Issue.record("Expected the context length error")
        } catch let error as AppError {
            #expect(error.errorDescription == localized("这次内容超过模型的上下文长度，请缩短输入或改用更大的模型。"))
        }
    }

    @Test func readsOnlyRequestedLessonThenCommitsProgressWithFinalAnswer() async throws {
        var space = try history(1, repetitions: 1)
        space.move(to: 1)
        let first = try #require(space.plan.route?.topicID)
        space.saveProgress(ProgressRecord(state: .inProgress, learned: "EARLIER_LESSON"), for: first)
        space.move(to: 2, lesson: 2)
        let question = "对相同前缀采样可能会得到不同的后续。"
        let turn = space.turn(text: question, model: model)
        var calls = 0
        let reply = try await AgentBridge().run(turn) { data, receive in
            calls += 1
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let input = try #require(body["input"] as? [Object])
            let tools = try #require((body["tools"] as? [Object])?.first?["tools"] as? [Object])
            let names = tools.compactMap { $0["name"] as? String }
            switch calls {
            case 1:
                #expect(names == ["get_progress", "update_progress"])
                #expect(!String(decoding: data, as: UTF8.self).contains("EARLIER_LESSON"))
                try tool("get_progress", ["scope": "lesson", "stage": 1, "lesson": 1], receive)
            case 2:
                #expect((input.last?["output"] as? String)?.contains("EARLIER_LESSON") == true)
                try tool(
                    "update_progress",
                    [
                        "kind": "explanation", "learned": "采样", "mastered": "示例", "remaining": "",
                        "next": "比较", "evidence": question, "completed": true, "chapterSummary": "本章小结",
                    ], receive)
            default:
                #expect(names == ["get_progress"])
                #expect(input.last?["type"] as? String == "function_call_output")
                try respond("请再举一个例子。", receive)
            }
        } update: { _, _ in
        }
        #expect(calls == 3)
        #expect(space.plan.completion.completed == 0)
        try space.record(reply, for: turn)
        #expect(space.plan.completion.completed == 1)
        #expect(space.plan.progress[first].state == .inProgress)
        #expect(space.plan.progress[space.plan.route?.topicID].evidence == question)
        #expect(space.entries.last?.text == "请再举一个例子。")
    }

    @Test func cancelledAfterProgressToolNeverWritesPartialEvidence() async throws {
        var space = try history(1, repetitions: 1)
        let question = "同一个前缀可能生成不同的后续。"
        let turn = space.turn(text: question, model: model)
        let entries = space.entries
        var calls = 0
        do {
            let answer = try await AgentBridge().run(turn) { _, receive in
                calls += 1
                if calls == 1 {
                    try tool(
                        "update_progress",
                        [
                            "kind": "explanation", "learned": "采样", "mastered": "举例", "remaining": "",
                            "next": "比较", "evidence": question, "completed": true,
                        ], receive)
                } else {
                    _ = try receive(json(["type": "response.output_text.delta", "delta": "partial"]))
                    throw CancellationError()
                }
            } update: { _, _ in
            }
            try space.record(answer, for: turn)
            Issue.record("A cancelled turn must not commit its progress tool")
        } catch is CancellationError {}
        #expect(calls == 2)
        #expect(space.entries == entries)
        #expect(space.plan.archive == nil)
        #expect(space.session.digest == nil)
    }

    @Test func changingTheOutlineRequiresReadingItAndThenApproval() async throws {
        var space = try history(0)
        let original = space.plan
        let route = try #require(original.route)
        #expect(route.levels == nil)
        let first = try #require(route.stages[0].lessons[0].id)
        space.saveProgress(ProgressRecord(state: .completed, learned: "before edit"), for: first)
        let turn = space.turn(text: "把旧目录作为第一级，交换前两章，保留进度。", model: model)
        var calls = 0
        let proposal = try await AgentBridge().run(turn) { data, receive in
            calls += 1
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let tools = try #require((body["tools"] as? [Object])?.first?["tools"] as? [Object])
            let names = tools.compactMap { $0["name"] as? String }
            if calls == 1 {
                #expect(!names.contains("propose_course"))
                try tool("get_progress", ["scope": "outline"], receive)
            } else {
                #expect(names == ["propose_course"])
                let input = try #require(body["input"] as? [Object])
                let output = try #require(input.last?["output"] as? String)
                #expect(output.contains(first.uuidString))
                let chapters: [Object] = route.stages.reversed().map { part in
                    let lessons: [Object] = part.lessons.map { lesson in
                        [
                            "id": lesson.id!.uuidString, "title": "Revised " + lesson.title,
                            "objective": lesson.objective, "example": lesson.example, "check": lesson.check,
                            "exercise": "Review " + lesson.title, "minutes": 60,
                        ]
                    }
                    return [
                        "id": part.id!.uuidString, "title": part.title, "outcome": part.outcome,
                        "pace": part.pace, "lessons": lessons,
                    ]
                }
                let revised = TestPlans.courseArguments(
                    name: "Revised", goal: route.goal, chapters: chapters, level: 1, chapter: 2)
                try tool("propose_course", revised, receive)
            }
        } update: { _, _ in
        }
        #expect(calls == 2)
        try space.record(proposal, for: turn)
        #expect(space.plan.route == route)
        try space.confirm(#require(space.session.proposal))
        #expect(space.plan.route?.currentLevel == 1)
        #expect(space.plan.route?.currentLesson?.minutes == 60)
        #expect(space.plan.route?.topicID == first)
        #expect(space.plan.progress[first].learned == "before edit")
        #expect(space.plan.completion.completed == 1)
    }

    @Test func expandAnAdjacentLevelWithoutReplacingExistingWork() async throws {
        var space = Workspace()
        let levels = (1...3).map { number in
            CourseLevel(title: "Level \(number)", scope: "Scope", criterion: "Explain the mechanism")
        }
        var initial = TestPlans.course
        initial.route.levels = levels
        initial.route.placement = "Start at level 2"
        initial.route.levels?[1].resources = ["My own dataset"]
        initial.route.levels?[1].assessment = "Compare distributions"
        for i in initial.route.stages.indices {
            initial.route.stages[i].level = 2
            for j in initial.route.stages[i].lessons.indices {
                initial.route.stages[i].lessons[j].minutes = 90
                initial.route.stages[i].lessons[j].exercise = "My hand-edited exercise"
            }
        }
        try space.addTestPlan(initial)
        let old = try #require(space.plan.route)
        let topic = try #require(old.topicID)
        space.saveProgress(ProgressRecord(state: .completed, learned: "I can explain sampling."), for: topic)
        let gap = try #require(old.stages[1].lessons[1].id)
        space.saveProgress(ProgressRecord(state: .inProgress, remaining: "Compare temperatures"), for: gap)

        for target in [3, 1] {
            let previous = try #require(space.plan.route)
            let turn = space.turn(text: "展开第 \(target) 级", model: model)
            let item: Object = [
                "title": "Lesson \(target)", "objective": "Explain", "example": "A case",
                "check": "Predict", "exercise": "Compare", "minutes": 75,
            ]
            let chapter: Object = [
                "title": "Chapter \(target)", "outcome": "Understand", "pace": "Flexible", "lessons": [item],
            ]
            var args = TestPlans.courseArguments(name: "Course", goal: "Learn", chapters: [chapter], level: target)
            args["levels"] = levels.map { ["title": $0.title, "scope": $0.scope, "criterion": $0.criterion] }
            args["placement"] = old.placement
            var calls = 0
            let reply = try await AgentBridge().run(turn) { data, receive in
                calls += 1
                switch calls {
                case 1:
                    let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
                    let instructions = try #require(body["instructions"] as? String)
                    #expect(instructions.contains("Explain the mechanism"))
                    try tool("get_progress", ["scope": "outline", "level": target], receive)
                case 2:
                    let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
                    let input = try #require(body["input"] as? [Object])
                    let output = try #require(input.last?["output"] as? String)
                    #expect(output.contains("Compare temperatures"))
                    var invalid = args
                    invalid["level"] = 4
                    try tool("propose_course", invalid, receive)
                case 3:
                    try tool("propose_course", args, receive)
                default:
                    throw TestFailure(reason: "Unexpected level request")
                }
            } update: { _, _ in
            }
            #expect(calls == 3)
            try space.record(reply, for: turn)
            #expect(space.plan.route == previous)
            let proposed = try #require(space.session.proposal)
            #expect(proposed.route.currentLevel == target)
            #expect(proposed.route.currentLesson?.title == "Lesson \(target)")
            #expect(proposed.route.stages.filter { $0.level == 2 } == old.stages)
            #expect(proposed.route.levels?[1] == old.levels?[1])
            try space.confirm(proposed)
        }
        space.trackChanges()
        var other = Workspace()
        other.trackChanges()
        try other.merge([JSONDecoder().decode(SyncSnapshot.self, from: JSONEncoder().encode(space.syncSnapshot()))]
        )
        other.resume(space.plan.id)
        #expect(other.plan.route == space.plan.route)
        #expect(other.plan.route?.stages.compactMap(\.level) == [1, 2, 2, 3])
        #expect(other.plan.route?.minutes(forLevel: 2) == 360)
        #expect(other.plan.progress[topic].state == .completed)
        #expect(other.plan.completion == ProgressCount(completed: 1, total: 6))
    }

    @Test(arguments: StudyActivity.allCases)
    func studyActionsStartWithoutGradingTheMenuRequest(_ activity: StudyActivity) async throws {
        var space = try history(0)
        let route = try #require(space.plan.route)
        let turn = space.turn(text: activity.request(in: route), model: model)
        #expect(turn.activity == activity)
        var calls = 0
        let reply = try await AgentBridge().run(turn) { data, receive in
            calls += 1
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let instructions = try #require(body["instructions"] as? String)
            #expect(instructions.contains("Requested activity: " + activity.rawValue))
            let tools = try #require((body["tools"] as? [Object])?.first?["tools"] as? [Object])
            #expect(tools.compactMap { $0["name"] as? String } == ["get_progress"])
            let schema = try json(tools)
            #expect(schema.contains("\"level\""))
            #expect(!schema.contains("\"outline\""))
            if calls == 1 && [.exam, .sheet, .project].contains(activity) {
                try tool("get_progress", ["scope": "level"], receive)
            } else {
                if calls == 2 {
                    let input = try #require(body["input"] as? [Object])
                    let output = try #require(input.last?["output"] as? String)
                    #expect(output.contains("Chapter") && output.contains("Topic"))
                }
                try respond("开始练习。", receive)
            }
        } update: { _, _ in
        }
        try space.record(reply, for: turn)
        #expect(space.plan.archive == nil)
        #expect(space.plan.route == route)
        #expect(space.turn(text: "我的回答", model: model).activity == nil)
    }
}
