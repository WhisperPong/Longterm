import Foundation

@testable import Longterm

enum TestPlans {
    static func courseArguments(
        name: String, goal: String, chapters: [[String: Any]], level: Int, chapter: Int = 1
    ) -> [String: Any] {
        [
            "name": name, "goal": goal,
            "levels": [
                ["title": "逐步生成", "scope": "词元和前缀", "criterion": "说清一次续写的步骤"],
                ["title": "分布与采样", "scope": "概率和采样策略", "criterion": "预测改变采样策略的后果"],
                ["title": "事实核验", "scope": "引用的可靠性", "criterion": "独立核查一条生成的引用"],
            ],
            "placement": level == 1 ? "尚未核实起点，从基础开始。" : "能解释逐步生成，跳过第一级。",
            "level": level, "assessment": "比较两次续写并解释差异。",
            "resources": ["分词示例", "前缀练习", "分布图", "抽样实验", "核验清单"],
            "chapters": chapters, "chapter": chapter, "lesson": 1, "next": "比较两次续写",
        ]
    }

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
