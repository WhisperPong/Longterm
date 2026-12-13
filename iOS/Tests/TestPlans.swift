import Foundation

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

extension MobileWorkspace {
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

extension MobileTests {
    static func migrateEarlyBuild() throws {
        struct OldWorkspace: Encodable {
            var library = Library()
            var journals: [UUID: PlanJournal] = [:]
            var examples = Set<UUID>()
        }
        let file = FileManager.default.temporaryDirectory.appending(
            path: "longterm-legacy-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var old = OldWorkspace()
        for index in 0..<6 {
            let plan = Plan(name: "Plan \(index)", route: TestPlans.course.route)
            old.library.plans.append(plan)
            old.library.startSession(in: plan.id)
            if index > 0 { old.examples.insert(plan.id) }
            switch index {
            case 1: old.journals[plan.id] = PlanJournal(memory: "Personal memory")
            case 2: old.journals[plan.id] = PlanJournal(entries: [ChatEntry(role: .note, text: "Note")])
            case 3: old.library.current.draft = "Pending"
            case 4: old.library.plans[index + 1].route?.move(to: 1, lesson: 2)
            default: break
            }
        }
        try JSONEncoder().encode(old).write(to: file)
        let migrated = try MobileWorkspace.load(file)
        try expect(
            migrated.library.active.map(\.name) == (0..<5).map { "Plan \($0)" },
            "Lost personal work or kept pristine sample")
        try migrated.save(file)
        let data = try String(contentsOf: file, encoding: .utf8)
        try expect(
            !data.contains("\"examples\"") && data.contains("Personal memory") && data.contains("Pending"),
            "Legacy data migration")
    }
}
