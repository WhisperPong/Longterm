import Foundation

func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
}

struct TestFailure: Error {
    let reason: String
}

func expect(_ test: @autoclosure () throws -> Bool, _ reason: String) throws {
    if try !test() { throw TestFailure(reason: reason) }
}

@main
@MainActor
struct MobileTests {
    static func main() async throws {
        for service in Provider.allCases {
            let kind: PlanKind = [.codex, .anthropic, .google].contains(service) ? .course : .practice
            try await interview(kind: kind, provider: service.modelKey)
            print("✓ Pi interview and proposal via \(service.modelKey)")
        }
        try oauth()
        try signedIdentity()
        print("✓ OAuth, PKCE, callback validation, signed ID, token scope and rotation")
        try await loopback()
        print("✓ Local HTTP callback")
        try workspace()
        try providers()
        try apiCatalog()
        try today()
        try migrateEarlyBuild()
        print("✓ Today, continuity across days, API routing and catalog")
        print("✓ Local persistence, verified drafts, notes, plan isolation, providers and deletion")
        try await lessonConversation()
        print("✓ Lesson request, conversational review, note privacy and chapter changes")
        try await streamValidation()
        print("✓ Streaming, cancellation, partial results and unauthorized tools")
    }

    static func interview(kind: PlanKind, provider: String) async throws {
        let model = Model(provider: provider, id: "offline")
        let chatGPT = provider == "chatgpt"
        let answer = "我能解释第一步，但还不清楚第二步。"
        let other = "未发送的本地笔记"
        let first = PiPrompt(
            text: "我想学习", plan: nil, brief: nil, proposal: nil, previousProposal: nil, generate: false)
        var brief: [String: Any] = [
            "kind": kind.rawValue, "goal": "做到第三步", "constraints": "周末", "baseline": "待确认",
            "diagnostic": true, "choices": ["不应显示"], "question": "你上次做到哪里？", "evidence": "我想学习",
        ]
        let lesson = ["title": "分解", "objective": "说明原因", "example": "案例", "check": "如何验证？"]
        var part: [String: Any] = ["title": "基础", "outcome": "学会分解", "pace": "一周"]
        var proposal: [String: Any] = ["name": "示例", "goal": "做到第三步", "next": "现在开始"]
        let tool = kind == .course ? "propose_course" : "propose_plan"
        if kind == .course {
            part["lessons"] = [lesson, lesson]
            proposal["chapters"] = [part, part]
            proposal["chapter"] = 1
            proposal["lesson"] = 1
        } else {
            part["checkpoint"] = "回顾"
            part["steps"] = ["收集", "比较"]
            proposal["stages"] = [part, part]
            proposal["stage"] = 1
        }
        var actions: [(String, [String: Any])] = [("update_brief", brief)]
        let transport: AgentBridge.Transport = { request, receive in
            let body = String(decoding: request, as: UTF8.self)
            try expect(!body.contains(other), "Private notes escaped into model input")
            let object = try JSONSerialization.jsonObject(with: request) as! [String: Any]
            try expect(object["stream"] as? Bool == true && object["model"] as? String == model.id, "Wrong model")
            try expect(!actions.isEmpty, "Extra call")
            let (name, args) = actions.removeFirst()
            let encoded = try json(args)
            let tools = object["tools"] as! [[String: Any]]
            if chatGPT || provider == "openai" {
                let functions = chatGPT ? tools[0]["tools"] as! [[String: Any]] : tools
                if chatGPT { try expect(tools[0]["type"] as? String == "namespace", "Missing namespace") }
                try expect(functions.compactMap { $0["name"] as? String } == [name], "Incorrect tool availability")
                try expect(
                    object["store"] as? Bool == false && object["instructions"] != nil, "Responses settings")
                var fn = [
                    "type": "function_call", "call_id": "c_\(name)", "name": name, "arguments": encoded,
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
                let block = ["type": "tool_use", "id": "c_\(name)", "name": name]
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
                    "index": 0, "id": "c_\(name)", "function": ["name": name, "arguments": encoded],
                ]
                if provider == "google" {
                    fn["extra_content"] = ["google": ["thought_signature": "test-signature"]]
                }
                _ = try receive(json(["choices": [["delta": ["tool_calls": [fn]]]]]))
                let done = try receive(json(["choices": [["finish_reason": "tool_calls"]]]))
                try expect(done, "Missing chat terminal event")
            }
        }
        let note = ChatEntry(role: .note, text: other)
        let initial = AgentTurn(prompt: first, model: model, history: [note], memory: "")
        let probe = try await AgentBridge().run(initial, transport: transport) { _, _ in }
        try expect(
            probe.diagnostic == true && probe.brief?.evidence == "" && probe.brief?.choices == [],
            "A self-assessment is not a diagnostic answer")
        let history = [
            ChatEntry(role: .user, text: first.text),
            ChatEntry(role: .assistant, text: probe.text, diagnostic: probe.diagnostic),
        ]
        let prompt = PiPrompt(
            text: answer, plan: nil, brief: probe.brief, proposal: nil, previousProposal: nil, generate: false)
        brief["diagnostic"] = false
        brief["question"] = ""
        brief["evidence"] = answer
        brief["baseline"] = "会第一步"
        actions = [("update_brief", brief), (tool, proposal)]
        let second = AgentTurn(prompt: prompt, model: model, history: history, memory: "")
        var seen = false
        let reply = try await AgentBridge().run(second, transport: transport) { _, stages in
            if stages.count == 2 { seen = true }
        }
        try expect(actions.isEmpty && seen && reply.brief?.ready == true, "Missing live preview or verified brief")
        try expect(
            reply.proposal?.complete == true && reply.proposal?.route.isCourse == (kind == .course),
            "Incorrect route")
    }
}
