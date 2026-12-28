import Foundation
import Testing

@testable import Longterm

extension CoreTests {
    @Test static func workspace() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "longterm-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let model = Model(provider: "compatible", id: "offline-test")
        var space = Workspace()
        try expect(space.plan.isDraft && space.library.active.isEmpty, "First launch must not create a plan")
        let firstPlan = space.plan.id
        let draft = TestPlans.course
        try mustThrow("Editor created an unreviewed plan") { try space.editPlan(draft) }
        try expect(draft.complete && TestPlans.practice.complete, "Invalid test fixture")
        try mustThrow("Manually created an unreviewed plan") { try space.confirm(draft) }
        let first = space.turn(text: "想了解数据", model: model)
        let question = "你能举个例子吗？"
        var brief = PlanBrief(goal: "读懂数据", question: question, kind: .course)
        let early = AgentReply(text: "跳过", brief: brief, diagnostic: false, proposal: draft)
        try mustThrow("Premature proposal accepted") { try space.record(early, for: first) }
        try space.record(AgentReply(text: question, brief: brief, diagnostic: true), for: first)
        space.draft = "我会读数值，但不会区分单位"
        space.note("只属于本机")
        try space.save(file)
        space = try Workspace.load(file)
        let answer = space.turn(text: space.draft, model: model)
        try expect(
            answer.history.count == 2 && answer.history.last?.diagnostic == true, "Lost diagnosis after reload")
        brief.question = ""
        brief.constraints = "自由"
        brief.baseline = "读数字"
        brief.evidence = "只属于本机"
        try mustThrow("Note used as evidence") {
            try space.record(AgentReply(text: "草案", brief: brief, proposal: draft), for: answer)
        }
        brief.evidence = "我会读数值"
        try space.record(AgentReply(text: "草案", brief: brief, proposal: draft), for: answer)
        try expect(space.plan.isDraft && space.session.proposal != nil, "Proposal applied before review")
        try space.save(file)
        space = try Workspace.load(file)
        var edited = space.session.proposal!
        edited.name = "自己的课程"
        edited.route.stages[0].lessons[1].title = "修改后的内容"
        space.editProposal(edited)
        try space.confirm(edited)
        try expect(space.plan.id == firstPlan && space.session.proposal == nil, "Confirmation changed identity")
        var revised = space.plan.outline
        revised.name = "更新后的课程"
        revised.route.stages.append(revised.route.stages[0])
        try space.editPlan(revised)
        try expect(space.plan.id == firstPlan && space.plan.name == revised.name, "Editor lost identity")
        try mustThrow("Changed course to practice") { try space.editPlan(TestPlans.practice) }
        space.move(to: 1, lesson: 2)
        try expect(space.plan.route?.currentLesson?.title == "修改后的内容", "Manual edit or jump lost")
        let next = space.plan.route!.followingLesson!
        space.move(to: next.chapter, lesson: next.lesson)
        try expect(space.plan.route?.stage == 2 && space.plan.route?.lesson == 1, "Chapter boundary")
        space.move(to: 99)
        try expect(space.plan.route?.stage == 2, "Invalid movement changed progress")
        space.draft = "课程未发送"
        space.journal.memory = "记忆 A"
        try space.addTestPlan(TestPlans.practice)
        let practice = space.plan.id
        try expect(space.journal.entries.isEmpty && space.draft.isBlank, "Plan isolation")
        space.journal.memory = "记忆 B"
        space.draft = "实践未发送"
        space.note("实践笔记")
        space.move(to: 2)
        try expect(space.plan.route?.stage == 2 && space.draft == "实践未发送", "Practice advancement lost draft")
        let request = space.turn(text: "下一步", model: model)
        let body = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        try expect(body.contains("记忆 B") && !body.contains("记忆 A") && !body.contains("实践笔记"), "Plan data leak")
        space.startPlan()
        try expect(space.journal.entries.isEmpty && space.plan.isDraft, "Unexpected state in new plan")
        space.resume(practice)
        try expect(space.plan.id == practice, "Lost practice plan")
        space.resume(firstPlan)
        try space.save(file)
        space = try Workspace.load(file)
        try expect(space.plan.id == firstPlan && space.draft == "课程未发送", "Wrong plan after restart")
        try expect(space.plan.route?.stage == 2 && space.journal.memory == "记忆 A", "Incorrect memory or position")
        space.removePlan(firstPlan)
        try space.save(file)
        let remaining = try String(contentsOf: file, encoding: .utf8)
        try expect(!remaining.contains("课程未发送") && !remaining.contains("记忆 A"), "Plan data left after deletion")
        for plan in space.library.plans { space.removePlan(plan.id) }
        try expect(space.plan.isDraft && space.journal.entries.isEmpty, "Deleting the last plan broke navigation")
    }

    @Test static func providers() throws {
        let providers = ModelProviders()
        let model = Model(provider: "anthropic", id: "test")
        let planID = UUID()
        try expect(providers.requiresSendConfirmation(for: model, in: planID), "Allowed before consent")
        providers.allow(model, in: planID)
        try expect(!providers.requiresSendConfirmation(for: model, in: planID), "Authorization lost")
        try expect(providers.requiresSendConfirmation(for: model, in: UUID()), "Consent shared with another plan")
        let other = Model(provider: "compatible", id: "test")
        try expect(providers.requiresSendConfirmation(for: other, in: planID), "Provider changed")
        providers.revokePermissions()
        try expect(providers.requiresSendConfirmation(for: model, in: planID), "Consent not revoked")
        let catalog = ModelCatalog(models: [
            .init(slug: "top", displayName: "Top", visibility: "list"),
            .init(slug: "internal", displayName: "Hidden", visibility: "hide"),
            .init(slug: "top", displayName: nil, visibility: "list"),
            .init(slug: "next", displayName: nil, visibility: "list"),
        ])
        try expect(
            catalog.visible.map(\.label) == ["Top", "next"], "Invalid catalog order or hidden models exposed")
        for url in ["http://example.org", "https://user:secret@example.org", "https://example.org/v1?key=value"] {
            try mustThrow("Invalid service URL") {
                _ = try CompatibleAPI(address: url, key: "demo", models: "example")
            }
        }
        let config = try CompatibleAPI(
            address: "https://example.org/v1/", key: "test", models: "one, two，one\nthree")
        try expect(config.modelIDs == ["one", "two", "three"], "Model ID parsing")
        let url = config.base.appending(path: "chat/completions")
        let request = ServiceClient.request(url: url, token: config.key, body: Data("{}".utf8))
        try expect(
            request.url?.absoluteString == "https://example.org/v1/chat/completions"
                && request.value(forHTTPHeaderField: "Authorization") == "Bearer test", "Wrong API request")
    }

    @Test static func lessonConversation() async throws {
        var space = Workspace()
        try space.addTestPlan(TestPlans.course)
        let model = Model(provider: "chatgpt", id: "test")
        let question = space.plan.route!.explanationRequest!
        try expect(question.contains("1.1  Topic"), "Lesson shortcut omitted its position")
        let opening = space.turn(text: question, model: model)
        let explanation = "Look at this case. What changes?"
        let result = try await AgentBridge().run(opening) { body, receive in
            let request = try JSONSerialization.jsonObject(with: body) as! [String: Any]
            let input = request["input"] as! [[String: Any]]
            try expect(input.last?["content"] as? String == question, "Wrong lesson prompt")
            try expect(request["tool_choice"] as? String == "auto", "Lesson forced an interview")
            _ = try receive(json(["type": "response.output_text.delta", "delta": explanation]))
            _ = try receive(json(["type": "response.completed", "response": ["output": []]]))
        } update: { _, _ in
        }
        try space.record(result, for: opening)
        space.note("Private reflection")
        let answer = space.turn(text: "Here is my explanation.", model: model)
        try expect(
            answer.history.map(\.text) == [question, explanation], "Follow-up lost context or exposed notes")
        try space.record(AgentReply(text: "Try the second case."), for: answer)
        try expect(space.session.proposal == nil && space.plan.route?.lesson == 1, "Reply changed progress")
        space.move(to: 2)
        let next = space.turn(text: space.plan.route!.explanationRequest!, model: model)
        try expect(
            next.prompt.text.contains("2.1  Topic") && next.prompt.plan?.route.stage == 2, "Old lesson sent")
        try expect(next.history.count == 4 && space.journal.entries.count == 5, "Jump added or lost messages")
        try expect(next.history.allSatisfy { $0.position == "1.1  Topic" }, "Jump relabeled the dialogue")
        try expect(TestPlans.practice.route.explanationRequest == nil, "Practice used course prompt")
    }

    @Test @AgentActor static func streamValidation() async throws {
        var workspace = Workspace()
        try workspace.addTestPlan(TestPlans.course)
        let model = Model(provider: "chatgpt", id: "test")
        let turn = workspace.turn(text: "讲解", model: model)
        let delta = try json(["type": "response.output_text.delta", "delta": "这里是 **Markdown**。"])
        let finished = try json(["type": "response.completed", "response": ["output": []]])
        var streamed = ""
        let reply = try await AgentBridge().run(turn) { body, receive in
            let request = try JSONSerialization.jsonObject(with: body) as! [String: Any]
            try expect(request["tool_choice"] as? String == "auto", "Teaching forced another interview")
            _ = try receive(json(["type": "response.reasoning_text.delta", "delta": "private"]))
            try expect(try !receive(delta), "Partial stream treated as final")
            try expect(try receive(finished), "Final response ignored")
        } update: { text, _ in
            streamed = text
        }
        try expect(streamed == "这里是 **Markdown**。" && reply.text == streamed, "Wrong stream rendering")
        let unknown = [
            "type": "function_call", "namespace": "longterm", "name": "shell", "call_id": "x", "arguments": "{}",
        ]
        for events in [
            [delta], [delta, try json(["type": "response.incomplete"])], [try json(["type": "response.failed"])],
            [try json(["type": "response.completed", "response": ["output": [unknown]]])],
            [try json(["type": "response.output_item.added", "item": unknown])],
        ] {
            do {
                _ = try await AgentBridge().run(turn) { _, receive in
                    for event in events { _ = try receive(event) }
                } update: { _, _ in
                }
                throw TestFailure(reason: "Accepted an incomplete stream or unauthorized tool")
            } catch is AppError {}
        }
        let suspended = Task {
            try await AgentBridge().run(turn) { _, receive in
                _ = try receive(delta)
                try await Task.sleep(for: .seconds(2))
            } update: { _, _ in
            }
        }
        suspended.cancel()
        do {
            _ = try await suspended.value
            throw TestFailure(reason: "Cancelled request completed")
        } catch is CancellationError {}
    }
}
