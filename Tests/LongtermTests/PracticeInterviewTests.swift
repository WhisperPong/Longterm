import Foundation
import Testing

@testable import Longterm

@AgentActor
struct PracticeInterviewTests {
    private typealias Object = [String: Any]
    private let model = Model(provider: "openai", id: "offline")
    private let goal = "录一段吉他伴奏"

    private var brief: Object {
        [
            "kind": "practice", "goal": goal, "baseline": "还没录过音", "constraints": "",
            "evidence": "", "question": "", "diagnostic": false, "choices": [String](),
        ]
    }

    private func run(_ turn: AgentTurn, _ updates: [Object], draft: Bool = false) async throws -> AgentReply {
        var calls = updates.map { ("update_brief", $0) }
        if draft {
            let plan = TestPlans.practice
            let stages = plan.route.stages.map { stage -> Object in
                [
                    "title": stage.title, "outcome": stage.outcome, "steps": stage.steps + ["Review"],
                    "checkpoint": stage.checkpoint, "pace": stage.pace,
                ]
            }
            let args: Object = [
                "name": plan.name, "goal": goal, "stages": stages, "stage": 1, "next": plan.route.next,
            ]
            calls.append(("propose_plan", args))
        }
        let reply = try await AgentBridge().run(turn) { data, receive in
            let body = try #require(JSONSerialization.jsonObject(with: data) as? Object)
            let tools = try #require(body["tools"] as? [Object])
            let (name, args) = try #require(calls.first)
            calls.removeFirst()
            try #require(tools.compactMap { $0["name"] as? String } == [name])
            let call = [
                "type": "function_call", "name": name, "call_id": "c_\(calls.count)", "arguments": try json(args),
            ]
            _ = try receive(json(["type": "response.completed", "response": ["output": [call]]]))
        } update: { _, _ in
        }
        #expect(calls.isEmpty)
        return reply
    }

    @Test func explicitStartingPointNeedsNeitherAQuizNorASchedule() async throws {
        var space = Workspace()
        let report = "我从没录过音"
        let turn = space.turn(text: "\(report)，想\(goal)。", model: model)
        var args = brief
        args["selfReport"] = report
        let reply = try await run(turn, [args], draft: true)
        try space.record(reply, for: turn)
        let proposal = try #require(space.session.proposal)
        #expect(proposal.route.brief?.evidence == report)
        #expect(proposal.route.brief?.constraints == "")
        try space.confirm(proposal)
        #expect(space.plan.route?.isCourse == false)
    }

    @Test func clarifyGoalThenExploreTheObstacleAfterReload() async throws {
        var space = Workspace()
        let report = "我能录单轨，但没试过叠录"
        var args = brief
        args["goal"] = ""
        args["baseline"] = "能录单轨"
        args["selfReport"] = report
        args["question"] = "你想录出什么作品？"
        let first = space.turn(text: "想试试音乐制作。\(report)。", model: model)
        let clarification = try await run(first, [args])
        try space.record(clarification, for: first)
        #expect(space.session.proposal == nil)
        let through = try #require(space.entries.last?.id)
        space.library.current.digest = ConversationDigest(through: through, text: "在讨论音乐制作。")
        space = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(space))

        args["selfReport"] = nil
        args["goal"] = goal
        args["diagnostic"] = true
        args["question"] = "上次录单轨时，最影响你跟上节拍的是什么？"
        let second = space.turn(text: goal, model: model)
        #expect(second.history.isEmpty)
        let probe = try await run(second, [args])
        try space.record(probe, for: second)
        #expect(probe.diagnostic == true && probe.proposal == nil)
        #expect(space.session.brief?.evidence == report)

        let obstacle = "耳机里的声音比我弹的慢半拍"
        args["evidence"] = obstacle
        args["baseline"] = "录单轨时遇到监听延迟"
        args["feedback"] = "先排查监听延迟，再尝试叠录。"
        args["question"] = ""
        args["diagnostic"] = false
        let third = space.turn(text: obstacle, model: model)
        let reply = try await run(third, [args], draft: true)
        try space.record(reply, for: third)
        #expect(space.session.proposal?.route.brief?.evidence == obstacle)
    }

    @Test func timingDoesNotReplaceAnAttemptOrCountAsACourseAnswer() async throws {
        var space = Workspace()
        let attempt = "我试了三遍，和弦切换时总会停一下"
        let first = space.turn(text: attempt, model: model)
        var args = brief
        args["baseline"] = "换和弦时会停顿"
        args["selfReport"] = attempt
        args["diagnostic"] = true
        args["question"] = "切换时哪只手先停下来？"
        let start = try await run(first, [args])
        try space.record(start, for: first)

        let timing = "每次只有十分钟"
        let second = space.turn(text: timing, model: model)
        args["selfReport"] = timing
        args["constraints"] = timing
        let pending = try await run(second, [args])
        try space.record(pending, for: second)
        #expect(space.session.brief?.evidence == attempt)
        #expect(space.session.proposal == nil)
        let next = space.turn(text: "左手先停下来。", model: model)
        #expect(next.answers == [next.prompt.text])
    }

    @Test(arguments: ["practice", "course"])
    func notesAndCourseSelfReportsCannotUnlockDrafts(_ kind: String) async throws {
        var space = Workspace()
        let note = "我曾经做过混音"
        space.note(note)
        let report = "我从没录过音"
        let turn = space.turn(text: "\(report)，想\(goal)，周末有空。", model: model)
        var attempt = brief
        attempt["kind"] = kind
        attempt["constraints"] = "周末"
        attempt["selfReport"] = kind == "practice" ? note : report
        var retry = attempt
        retry["selfReport"] = nil
        retry["diagnostic"] = true
        retry["question"] = "说说你对录音过程的理解？"
        let reply = try await run(turn, [attempt, retry])
        #expect(reply.brief?.evidence == "" && reply.proposal == nil)
        var forged = try #require(reply.brief)
        forged.evidence = kind == "practice" ? note : report
        #expect(throws: AppError.self) {
            try space.record(AgentReply(text: forged.question, brief: forged), for: turn)
        }
    }
}
