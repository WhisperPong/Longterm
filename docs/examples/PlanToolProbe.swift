// Run on macOS with: swift docs/examples/PlanToolProbe.swift
// A local experiment with one trusted, bundled script. No remote code,
// shell, network, AI service, or user data. This is not a security boundary.
import Foundation
import JavaScriptCore

struct Plan: Codable {
    var subject: String
    var revision: Int
    var currentStep: String
    var draft: String
    var reviewTopics: [String]
    var suggestedPractice: String?
}

struct ToolInput: Encodable {
    let currentStep: String
    let reviewTopics: [String]
}

struct Practice: Decodable {
    let topicIndex: Int
    let minutes: Int
    let previousContextVisible: Bool
}

struct Proposal {
    let planID: String
    let sourceRevision: Int
    let text: String
}

enum ProbeError: Error {
    case unknownPlan, unavailable, scriptFailed, invalidResult
}

final class LocalTools {
    // All calls here are synchronous and made on the same thread.
    private let vm: JSVirtualMachine
    private(set) var calls = 0
    init() throws {
        guard let vm = JSVirtualMachine() else { throw ProbeError.unavailable }
        self.vm = vm
    }

    // Only the application supplies executable code. The model and the
    // user can contribute data, never the script or the plan identifier.
    private static let reviewScript = """
    (function (inputJSON) {
        const data = JSON.parse(inputJSON);
        const previousContextVisible = typeof globalThis.lastStep !== "undefined";
        globalThis.lastStep = data.currentStep;
        return JSON.stringify({
            topicIndex: data.reviewTopics.length ? 0 : -1,
            minutes: data.currentStep === "retell" ? 3 : 5,
            previousContextVisible
        });
    })
    """

    func propose(for id: String, in plans: [String:Plan]) throws -> Proposal {
        guard let plan = plans[id] else { throw ProbeError.unknownPlan }
        let input = ToolInput(currentStep: plan.currentStep, reviewTopics: plan.reviewTopics)
        let data = try JSONEncoder().encode(input)
        let payload = String(decoding: data, as: UTF8.self)
        return try autoreleasepool {
            guard let context = JSContext(virtualMachine: vm) else { throw ProbeError.unavailable }
            calls += 1
            guard let run = context.evaluateScript(Self.reviewScript),
                  let output = run.call(withArguments: [payload])?.toString(),
                  context.exception == nil else { throw ProbeError.scriptFailed }
            let result = try JSONDecoder().decode(Practice.self, from: Data(output.utf8))
            guard !result.previousContextVisible,
                  plan.reviewTopics.indices.contains(result.topicIndex),
                  (1...10).contains(result.minutes) else { throw ProbeError.invalidResult }
            let topic = plan.reviewTopics[result.topicIndex]
            return Proposal(planID: id, sourceRevision: plan.revision,
                            text: "\(topic) · \(result.minutes) 分钟")
        }
    }
}

// A deliberate user action is required to call this in a real app.
func accept(_ suggestion: Proposal, activeID: String, plans: inout [String:Plan]) -> Bool {
    guard activeID == suggestion.planID, var plan = plans[activeID],
          plan.revision == suggestion.sourceRevision else { return false }
    plan.suggestedPractice = suggestion.text
    plan.revision += 1
    plans[activeID] = plan
    return true
}

var plans = [
    "agent": Plan(subject: "Agent 开发", revision: 2, currentStep: "retell",
                  draft: "模型提出请求后，还需要", reviewTopics: ["区分请求和执行"]),
    "music": Plan(subject: "编曲", revision: 5, currentStep: "practice",
                  draft: "保留副歌前的停顿", reviewTopics: ["比较两版伴奏"])
]
let tools = try LocalTools()
let lesson = try tools.propose(for: "agent", in: plans)
let music = try tools.propose(for: "music", in: plans)
precondition(lesson.text == "区分请求和执行 · 3 分钟" && music.text == "比较两版伴奏 · 5 分钟")
precondition(plans.values.allSatisfy { $0.suggestedPractice == nil })
precondition(!accept(lesson, activeID: "music", plans: &plans))
precondition(accept(lesson, activeID: "agent", plans: &plans))
precondition(!accept(lesson, activeID: "agent", plans: &plans))
plans["music"]!.revision += 1
precondition(!accept(music, activeID: "music", plans: &plans))

// Simulate destroying the execution context, then reloading saved state.
let snapshot = try JSONEncoder().encode(plans)
let restored = try JSONDecoder().decode([String:Plan].self, from: snapshot)
precondition(restored["agent"]?.draft == "模型提出请求后，还需要")
precondition(restored["music"]?.suggestedPractice == nil)
precondition(restored["music"]?.draft == "保留副歌前的停顿")
for index in 0..<98 {
    let id = index.isMultiple(of: 2) ? "agent" : "music"
    let next = try tools.propose(for: id, in: restored)
    precondition(next.text == (id == "agent" ? lesson.text : music.text))
}
print("PASS · 1 shared JS VM · \(tools.calls) calls with fresh contexts")
print("PASS · no previous-context marker · both drafts restored")
print("PASS · rejected wrong-plan, duplicate and outdated approvals")
