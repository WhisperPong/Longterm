import Foundation
import Testing

@testable import Longterm

func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
}

struct TestFailure: Error {
    let reason: String
}

func expect(_ test: @autoclosure () throws -> Bool, _ reason: String) throws {
    if try !test() { throw TestFailure(reason: reason) }
}

@MainActor
struct CoreTests {
    @Test(arguments: Provider.allCases)
    static func interviewAndProposal(_ service: Provider) async throws {
        let kind: PlanKind = [.codex, .anthropic, .google].contains(service) ? .course : .practice
        try await interview(kind: kind, provider: service.rawValue)
    }

    @Test(arguments: ["我完全不会", "我想先跳过摸底"])
    static func courseCanStopAssessment(_ reason: String) async throws {
        try await interview(kind: .course, provider: "openai", stopReason: reason)
    }

    @Test static func courseStopsAfterFiveAnswers() async throws {
        try await interview(kind: .course, provider: "openai", reachLimit: true)
    }

    @AgentActor
    static func interview(
        kind: PlanKind, provider: String, stopReason: String? = nil, reachLimit: Bool = false
    ) async throws {
        let model = Model(provider: provider, id: "offline")
        let chatGPT = provider == "chatgpt"
        let other = "未发送的本地笔记"
        let goal = kind == .course ? "理解大模型的生成原理" : "做到第三步"
        let question = kind == .course ? "给定一段文字，模型是怎样一步步生成后续内容的？" : "你上次做到哪里？"
        var brief: [String: Any] = [
            "kind": kind.rawValue, "goal": goal, "constraints": "周末", "baseline": "待确认",
            "diagnostic": true, "choices": ["不应显示"], "question": question, "evidence": "我想学习",
        ]
        let level = stopReason == nil ? 2 : 1
        let proposal: [String: Any]
        let tool = kind == .course ? "propose_course" : "propose_plan"
        if kind == .course {
            let topics = level == 2 ? [["概率", "归一化"], ["采样", "温度"]] : [["文本", "词元"], ["前缀", "预测"]]
            let chapters: [[String: Any]] = topics.map { titles in
                let lessons: [[String: Any]] = titles.map { title in
                    [
                        "title": title, "objective": "解释" + title, "example": "两次续写", "check": "如何验证？",
                        "exercise": "比较两次续写中的" + title, "minutes": 90,
                    ]
                }
                return [
                    "title": titles.joined(separator: "与"), "outcome": "能解释差异", "pace": "一周", "lessons": lessons,
                ]
            }
            proposal = TestPlans.courseArguments(name: "示例", goal: goal, chapters: chapters, level: level)
        } else {
            let part: [String: Any] = [
                "title": "基础", "outcome": "学会分解", "pace": "一周", "checkpoint": "回顾", "steps": ["收集", "比较"],
            ]
            proposal = ["name": "示例", "goal": goal, "next": "现在开始", "stages": [part, part], "stage": 1]
        }
        var actions: [(String, [String: Any])] = [("update_brief", brief)]
        let transport: AgentBridge.Transport = { request, receive in
            let body = String(decoding: request, as: UTF8.self)
            try expect(!body.contains(other), "Private notes escaped into model input")
            let object = try JSONSerialization.jsonObject(with: request) as! [String: Any]
            try expect(object["stream"] as? Bool == true && object["model"] as? String == model.id, "Wrong model")
            try expect(!actions.isEmpty, "Extra call")
            let (name, args) = actions.removeFirst()
            let callID = "c_\(name)_\(actions.count)"
            let encoded = try json(args)
            let tools = object["tools"] as! [[String: Any]]
            if chatGPT || provider == "openai" {
                let functions = chatGPT ? tools[0]["tools"] as! [[String: Any]] : tools
                if chatGPT { try expect(tools[0]["type"] as? String == "namespace", "Missing namespace") }
                try expect(functions.compactMap { $0["name"] as? String } == [name], "Incorrect tool availability")
                try expect(
                    object["store"] as? Bool == false && object["instructions"] != nil, "Responses settings")
                var fn = [
                    "type": "function_call", "call_id": callID, "name": name, "arguments": encoded,
                ]
                if chatGPT { fn["namespace"] = "longterm" }
                if name == tool {
                    let input = object["input"] as! [[String: Any]]
                    try expect(input.last?["type"] as? String == "function_call_output", "Missing tool result")
                    let call = input.first { $0["type"] as? String == "function_call" }
                    try expect((call?["namespace"] as? String) == (chatGPT ? "longterm" : nil), "Tool namespace")
                }
                _ = try receive(json(["type": "response.output_item.added", "item": fn]))
                _ = try receive(json(["type": "response.function_call_arguments.delta", "delta": encoded]))
                let done = try receive(json(["type": "response.completed", "response": ["output": [fn]]]))
                try expect(done, "Missing terminal event")
            } else if provider == "anthropic" {
                let choice = object["tool_choice"] as! [String: Any]
                try expect(choice["type"] as? String == "any", "Interview must use tools")
                try expect(tools[0]["input_schema"] != nil && object["system"] != nil, "Messages request")
                if name == tool {
                    let messages = object["messages"] as! [[String: Any]]
                    let result = messages.last?["content"] as! [[String: Any]]
                    try expect(result.first?["type"] as? String == "tool_result", "Missing Messages tool result")
                }
                let block = ["type": "tool_use", "id": callID, "name": name]
                _ = try receive(json(["type": "content_block_start", "index": 0, "content_block": block]))
                for fragment in [encoded.prefix(3), encoded.dropFirst(3)] {
                    let delta = ["type": "input_json_delta", "partial_json": String(fragment)]
                    _ = try receive(json(["type": "content_block_delta", "index": 0, "delta": delta]))
                }
                _ = try receive(json(["type": "content_block_stop", "index": 0]))
                _ = try receive(json(["type": "message_delta", "delta": ["stop_reason": "tool_use"]]))
                try expect(try receive(json(["type": "message_stop"])), "Missing Messages terminal event")
            } else {
                try expect(object["tool_choice"] as? String == "required", "Interview must use tools")
                if provider == "deepseek" {
                    try expect((object["thinking"] as? [String: String])?["type"] == "disabled", "Tool mode")
                }
                if name == tool {
                    let messages = object["messages"] as! [[String: Any]]
                    try expect(messages.last?["role"] as? String == "tool", "Missing chat tool result")
                    if provider == "google" {
                        try expect(body.contains("test-signature"), "Lost thought signature")
                    }
                }
                var fn: [String: Any] = [
                    "index": 0, "id": callID, "function": ["name": name, "arguments": encoded],
                ]
                if provider == "google" {
                    fn["extra_content"] = ["google": ["thought_signature": "test-signature"]]
                }
                _ = try receive(json(["choices": [["delta": ["tool_calls": [fn]]]]]))
                let done = try receive(json(["choices": [["finish_reason": "tool_calls"]]]))
                try expect(done, "Missing chat terminal event")
            }
        }
        var workspace = Workspace()
        workspace.note(other)
        let initial = workspace.turn(text: "我想学习，目标是\(goal)，周末有空。", model: model)
        let probe = try await AgentBridge().run(initial, transport: transport) { _, _ in }
        try expect(
            probe.diagnostic == true && probe.brief?.evidence == "" && probe.brief?.choices == [],
            "A self-assessment is not a diagnostic answer")
        try expect(probe.text == question, "Lost the initial question")
        try workspace.record(probe, for: initial)
        let lastTurn: AgentTurn
        let finalFeedback: String?
        if kind == .practice {
            lastTurn = workspace.turn(text: "我能解释第一步，但还不清楚第二步。", model: model)
            brief["baseline"] = "会第一步"
            finalFeedback = nil
        } else if let stopReason {
            lastTurn = workspace.turn(text: stopReason, model: model)
            brief["stopReason"] = stopReason
            brief["baseline"] = "暂从基础开始，未核实"
            finalFeedback = "我们从一个简单的例子开始。"
        } else {
            @AgentActor
            func followUp(
                _ text: String, feedback: String, next: String, evidence: String? = nil, mustProbe: Bool = false
            ) async throws {
                let turn = workspace.turn(text: text, model: model)
                brief["evidence"] = evidence ?? text
                brief["feedback"] = feedback
                brief["question"] = next
                var attempts = [[String: Any]]()
                if mustProbe {
                    var early = brief
                    early["diagnostic"] = false
                    early["question"] = "每次能学习多久？"
                    attempts.append(early)
                    early["question"] = ""
                    attempts.append(early)
                    early["stopReason"] = "不清楚"
                    attempts.append(early)
                    var missingFeedback = brief
                    missingFeedback["feedback"] = nil
                    attempts.append(missingFeedback)
                }
                actions = (attempts + [brief]).map { ("update_brief", $0) }
                let follow = try await AgentBridge().run(turn, transport: transport) { _, _ in }
                try expect(
                    actions.isEmpty && follow.diagnostic == true && follow.proposal == nil, "Lost follow-up")
                try expect(follow.text == feedback + "\n\n" + next, "Missing feedback before the question")
                try workspace.record(follow, for: turn)
                try expect(workspace.entries.last?.text == follow.text, "Lost feedback from history")
            }

            let firstAnswer = "它根据前文选最可能的下一个词。"
            let variation = "同一段开头输入两次，为什么可能得到不同的续写？"
            brief["baseline"] = "理解逐步预测，尚未区分概率和选择方式"
            try await followUp(
                firstAnswer, feedback: "你抓住了逐步预测，但模型不一定总选概率最高的词。", next: variation, mustProbe: true)
            brief["constraints"] = "周末每次 30 分钟"
            try await followUp("每次 30 分钟", feedback: "记下时间了。", next: variation, evidence: "")
            workspace = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
            try expect(workspace.session.brief?.evidence == firstAnswer, "Schedule replaced diagnostic evidence")
            try expect(workspace.entries.last?.text == "记下时间了。\n\n" + variation, "Lost feedback after reload")
            try await followUp(
                "可以从候选词里随机选，但概率怎么算我不清楚。", feedback: "你区分了预测概率和抽样。",
                next: "如果回答中有一条格式很规范的论文引用，你会怎么判断它是否真实？", mustProbe: true)
            let transfer = "我会查原文。像真的引用也可能只是按概率拼出来的。"
            if reachLimit {
                try await followUp(transfer, feedback: "你知道要查证出处。", next: "如果每次都选概率最高的词呢？")
                try await followUp("也可能编出引用。", feedback: "稳定不等于真实。", next: "给它原文会有什么不同？")
            }
            lastTurn = workspace.turn(text: reachLimit ? "能对照材料，但仍要核对引文。" : transfer, model: model)
            brief["baseline"] = "能将逐步生成的原理用于核验引用"
            finalFeedback = "你能用生成原理解释为什么需要核对引文。"
        }
        brief["feedback"] = finalFeedback
        brief["diagnostic"] = false
        brief["question"] = ""
        brief["evidence"] = lastTurn.prompt.text
        actions = [("update_brief", brief), (tool, proposal)]
        if reachLimit {
            var extra = brief
            extra["diagnostic"] = true
            extra["question"] = "还可以怎么验证？"
            actions.insert(("update_brief", extra), at: 0)
        }
        var seen = false
        let reply = try await AgentBridge().run(lastTurn, transport: transport) { _, stages in
            if stages.count == 2 { seen = true }
        }
        if let finalFeedback {
            let ready = localized("草案已准备好，你可以先查看，再决定是否采用。")
            try expect(reply.text == finalFeedback + "\n\n" + ready, "Lost feedback when drafting")
        }
        try expect(actions.isEmpty && seen && reply.brief?.ready == true, "Missing live preview or verified brief")
        try expect(
            reply.proposal?.complete == true && reply.proposal?.route.isCourse == (kind == .course),
            "Incorrect route")
        try workspace.record(reply, for: lastTurn)
        try expect(workspace.entries.last?.text == reply.text, "Lost the final feedback in history")
        if kind == .course {
            var confirmed = workspace
            try confirmed.confirm(#require(workspace.session.proposal))
            let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(confirmed))
            let route = try #require(restored.plan.route)
            let levels = try #require(route.levels)
            try #require(levels.count == 3)
            #expect(route.currentLevel == level)
            #expect(route.placement == (proposal["placement"] as? String))
            #expect(route.stage == 1 && route.lesson == 1)
            #expect(route.stages.count == 2 && route.stages.allSatisfy { $0.level == level })
            #expect(levels[level - 1].assessment == (proposal["assessment"] as? String))
            #expect(levels[level - 1].resources == (proposal["resources"] as? [String]))
            #expect(route.currentLesson?.minutes == 90)
            #expect(route.minutes(forLevel: level) == 360)
            if level == 2 {
                #expect(levels[0].title == "逐步生成" && levels[0].assessment == nil)
                #expect(route.minutes(forLevel: 1) == nil)
                #expect(levels[1].scope == "概率和采样策略")
                #expect(levels[1].criterion == "预测改变采样策略的后果")
                #expect(route.currentLesson?.exercise == "比较两次续写中的概率")
            }
        }
        if kind == .course && stopReason == nil && !reachLimit {
            workspace.discardProposal()
            let revisit = workspace.turn(text: "回到最初的问题，继续追问。", model: model)
            brief["diagnostic"] = true
            brief["question"] = "如果训练资料都正确，生成时还会出错吗？"
            brief["feedback"] = nil
            actions = [("update_brief", brief)]
            let resumed = try await AgentBridge().run(revisit, transport: transport) { _, _ in }
            try expect(resumed.diagnostic == true && resumed.proposal == nil, "Reused the previous proposal")
        }
    }
}
