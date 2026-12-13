import Foundation

@testable import Longterm

enum TestPlans {
    static let course: Proposal = {
        let lesson = Lesson(title: "Topic", objective: "Explain", example: "Case", check: "Question")
        let chapter = PlanStage(title: "Chapter", outcome: "Result", pace: "One day", lessons: [lesson, lesson])
        return Proposal(
            name: "Course", route: Route(goal: "Learn", stages: [chapter, chapter], next: "Explain", lesson: 1))
    }()

    static let practice: Proposal = {
        let stage = PlanStage(
            title: "Phase", outcome: "Result", steps: ["Start"], checkpoint: "Check", pace: "One day")
        return Proposal(name: "Practice", route: Route(goal: "Build", stages: [stage, stage], next: "Start"))
    }()
}

extension Workspace {
    mutating func addTestPlan(_ proposal: Proposal) throws {
        startPlan()
        let model = Model(provider: "compatible", id: "test")
        let question = PlanBrief(
            goal: "Goal", question: "Question?", kind: proposal.route.isCourse ? .course : .practice)
        try record(
            AgentReply(text: question.question, brief: question, diagnostic: true),
            for: turn(text: "Start", model: model))
        var answer = question
        answer.baseline = "Baseline"
        answer.constraints = "Free"
        answer.evidence = "Evidence"
        answer.question = ""
        try record(
            AgentReply(text: "Ready", brief: answer, proposal: proposal),
            for: turn(text: answer.evidence, model: model))
        try confirm(proposal)
        journal = PlanJournal()
    }
}
