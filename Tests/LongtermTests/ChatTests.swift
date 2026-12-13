import Foundation
import Testing

@testable import Longterm

@Test func interfaceLanguages() {
    #expect(AppLanguage.chinese.string("选择模型") == "选择模型")
    #expect(AppLanguage.english.string("选择模型") == "Select model")
    #expect(AppLanguage.english.string("新建计划") == "New plan")
    #expect(AppLanguage.english.string("模型服务商") == "Model providers")
    #expect(AppLanguage.english.string("今日") == "Today")
}

@Test func prioritiesPreserveProgress() {
    var library = Library()
    let route = Route(goal: "A", stages: ["1", "2", "3"].map { PlanStage(title: $0) }, stage: 2, next: "Continue")
    library.confirm(Proposal(name: "First", route: route))
    let first = library.plan
    library.current.draft = "Keep my place"
    library.startPlan()
    #expect(library.active.count == 1)
    library.confirm(Proposal(name: "Second"))
    var today = library.schedule(for: "today")
    today.move(library.plan.id, to: first.id)
    library.setSchedule(today, for: "today")
    #expect(library.schedule(for: "today").ordered.map(\.planID) == [library.plan.id, first.id])
    #expect(library.active.map(\.name) == ["First", "Second"])
    library.resume(first.id)
    #expect(library.current.draft == "Keep my place")
    #expect(library.plan.route?.current == "2")
}

@Test func previousLibraryKeepsHistory() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let plan = UUID()
    let session = UUID()
    let original = """
        {"workspaces":[{"id":"\(plan)","name":"Existing"}],"selection":"\(session)",
        "conversations":[{"id":"\(session)","workspaceID":"\(plan)","title":"Hi","draft":"Draft"}]}
        """
    try original.write(to: dir.appending(path: "library.json"), atomically: true, encoding: .utf8)
    let library = try Library.load(from: dir)
    #expect(library.plan.id == plan)
    #expect(library.plan.name == "Existing")
    #expect(library.current.id == session)
    #expect(library.current.draft == "Draft")
}

@Test func compatibleEndpoint() throws {
    let config = try CompatibleEndpoint(address: "https://example.org/v1", modelIDs: "foo, bar\nbaz")
    #expect(config.models.map(\.id) == ["foo", "bar", "baz"])
    #expect(config.apiKey == "$LONGTERM_COMPATIBLE_KEY")
    #expect(throws: AppError.self) {
        try CompatibleEndpoint(address: "http://example.org/v1", modelIDs: "foo")
    }
}

@Test func recordsIgnoreThinking() throws {
    let json =
        #"{"type":"message_end","message":{"role":"assistant","content":[{"type":"thinking","text":"skip"},{"type":"text","text":"你好"}]}}"#
    let record = try JSONDecoder().decode(PiRecord.self, from: Data(json.utf8))
    #expect(record.message?.displayed?.text == "你好")
}

private let fixture = #"""
    import { fauxProvider, fauxAssistantMessage, fauxToolCall } from "@earendil-works/pi-ai";
    export default function (pi) {
        globalThis.fetch = async (url, options) => {
            const path = new URL(url).pathname;
            if (path === "/backend-api/codex/responses") {
                // Echo the actual model ID sent by Pi, including when Pi compresses the request body.
                const body = options.headers.get("content-encoding") === "zstd"
                    ? process.getBuiltinModule("node:zlib").zstdDecompressSync(options.body)
                    : options.body;
                const { model } = JSON.parse(body.toString());
                const item = { id: "msg_test", type: "message", content: [{ type: "output_text", text: model }] };
                const events = [
                    { type: "response.output_item.done", output_index: 0, item },
                    { type: "response.completed", response: { id: "resp_test", status: "completed" } },
                ];
                return new Response(events.map(event => "data: " + JSON.stringify(event) + "\n\n").join(""));
            }
            if (path !== "/backend-api/codex/models") throw new Error("Unexpected network request");
            if (options.headers["ChatGPT-Account-Id"] !== "offline") return new Response(null, {status: 401});
            if (process.env.FETCHED_CATALOG) throw new Error("Fetched twice in the same process");
            process.env.FETCHED_CATALOG = "1";
            return Response.json({ models: [
                { slug: "hidden", visibility: "hide", priority: 0 },
                { slug: "alpha", visibility: "list", priority: 2, display_name: "Alpha" },
                { slug: "zeta", visibility: "list", priority: 1, display_name: "Zeta" },
                { slug: "alpha", visibility: "list", priority: 3, display_name: "Duplicate" },
            ]});
        };
        for (const provider of ["mock-a", "mock-b"]) {
            const f = fauxProvider({provider, api: provider, models: [{id: "same"}], tokensPerSecond: 60});
            f.setResponses(Array.from({length: 30}, () => ctx => {
                const user = ctx.messages.filter(m => m.role === "user");
                const text = user.at(-1).content[0].text;
                const fromUser = ctx.messages.at(-1).role === "user";
                const tools = ctx.tools.map(t => t.name).join(",");
                if (fromUser && text === "text only") return fauxAssistantMessage("Check the sidebar.");
                if (fromUser && (text.startsWith("测试") || ["draft", "my sample", "teach back", "unclear", "schedule", "weekly"].includes(text))) {
                    const complete = ["my sample", "teach back", "weekly"].includes(text);
                    return fauxAssistantMessage(fauxToolCall("update_brief", {
                        goal: "Explore", kind: text === "teach back" ? "course" : "practice",
                        baseline: complete ? "Can start independently" : "Unverified",
                        evidence: text === "unclear" ? "invented" : text,
                        constraints: "30 minutes", diagnostic: !complete && text !== "schedule",
                        question: complete ? "" : text === "schedule" ? "How often?" : "Show me a sample.",
                        choices: complete ? [] : ["I have an example", "No experience yet"]
                    }), {stopReason: "toolUse"});
                }
                const result = ctx.messages.at(-1);
                const verified = result.role === "toolResult" && result.toolName === "update_brief"
                    && result.content[0].text.includes("Call " + tools + " now");
                const retry = fromUser && ctx.systemPrompt.includes("起点已齐全，现在调用");
                if ((verified || retry) && tools.includes("propose_course")) {
                    const chapters = ["Start", "Build"].map(title => ({
                        title, outcome: "Explain " + title, pace: "Two sessions",
                        lessons: ["Concept", "Application"].map(topic => ({
                            title: title + " " + topic, objective: "Learn " + topic,
                            example: "An example of " + topic, check: "Can you explain " + topic + "?"
                        }))
                    }));
                    return fauxAssistantMessage(fauxToolCall("propose_course", {
                        name: "My course", goal: "Explore", chapters, chapter: 1, lesson: 1, next: tools
                    }), {stopReason: "toolUse"});
                }
                if (verified || retry || (fromUser && (text === "premature" || text === "revise"))) {
                    return fauxAssistantMessage(fauxToolCall("propose_plan", {
                        name: text === "revise" ? "Revised" : "Draft plan",
                        goal: ctx.systemPrompt.includes("Personal edit") ? "Personal edit" : "Explore",
                        stages: ["Start", "Refine"].map(title => ({
                            title, outcome: title + " a piece", steps: ["Listen", "Try it independently"],
                            checkpoint: "Explain one choice", pace: "2 sessions"
                        })), stage: 1,
                        next: ctx.systemPrompt.includes("Edited checkpoint") ? "Edit received" : tools
                    }), {stopReason: "toolUse"});
                }
                if (text === "available" || text === "draft") return fauxAssistantMessage(tools);
                if (tools === "propose_course" && text.includes("Build Concept")) {
                    const correct = ctx.systemPrompt.includes('"stage":2') && ctx.systemPrompt.includes('"lesson":1');
                    return fauxAssistantMessage(correct ? "Teach 2.1" : "Wrong lesson");
                }
                if (text === "context") return fauxAssistantMessage(ctx.systemPrompt.includes("Edited plan") ? "confirmed" : "absent");
                if (user.at(-1).content[0].text === "停止") return fauxAssistantMessage("长句".repeat(500));
                const memory = ctx.systemPrompt.includes("测试木管") ? "木管" : "默认";
                return fauxAssistantMessage(provider + "-" + memory + "-" + user.length);
            }));
            pi.registerProvider(f.provider);
        }
    }
    """#

@MainActor
private func wait(_ store: ChatStore, until condition: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(15)
    while !condition() {
        if let error = store.error { throw AppError(error) }
        if ContinuousClock.now > end {
            throw AppError("Timeout: \(store.phase), \(store.messages.last?.text ?? "")")
        }
        try await Task.sleep(for: .milliseconds(15))
    }
}

@MainActor
private func makeStore(in dir: URL) throws -> ChatStore {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let extensionFile = dir.appending(path: "mock.ts")
    try fixture.write(to: extensionFile, atomically: true, encoding: .utf8)
    return ChatStore(directory: dir) { runtime, plan in
        let process = runtime.process(for: plan, keys: [:])
        process.arguments?.append(contentsOf: ["-e", extensionFile.path])
        return process
    }
}

@Test @MainActor func proposalRequiresReview() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try makeStore(in: dir)
    defer { store.close() }
    store.start()
    try await wait(store) { store.phase == .ready }
    #expect(throws: AppError.self) { try store.confirm(Proposal(name: "No proposal")) }
    #expect(store.library.active.isEmpty)
    store.choose(Model(provider: "mock-a", id: "same"))
    store.draft = "draft"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.text == "update_brief")
    #expect(store.current.brief?.goal == "Explore")
    #expect(store.current.brief?.evidence.isEmpty == true)
    #expect(!store.canGeneratePlan)
    #expect(store.current.proposal == nil)
    store.generatePlan()
    #expect(store.phase == .ready)
    store.draft = "unclear"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.current.brief?.evidence == "")
    store.draft = "premature"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.current.proposal == nil)
    for message in ["schedule", "weekly", "draft"] {
        store.draft = message
        store.send()
        try await wait(store) { store.phase == .ready }
        #expect(!store.canGeneratePlan)
        #expect(store.current.brief?.evidence == "")
    }
    store.draft = "my sample"
    store.send()
    try await wait(store) { store.liveStages.first?.title == "Start" || store.phase == .ready }
    #expect(store.liveStages.first?.title == "Start")
    #expect(store.generatingPlan)
    #expect(store.current.proposal == nil)
    try await wait(store) { store.phase == .ready }
    #expect(store.current.proposal?.complete == true)
    #expect(store.library.active.isEmpty)
    #expect(store.messages.last(where: \.isUser)?.text == "my sample")
    store.dismissProposal()
    #expect(store.canGeneratePlan)
    var brief = try #require(store.current.brief)
    brief.goal = "Personal edit"
    store.editBrief(brief)
    store.draft = "pending"
    #expect(!store.canGeneratePlan)
    store.draft = ""
    store.generatePlan()
    try await wait(store) { store.liveStages.first?.title == "Start" || store.phase == .ready }
    #expect(store.liveStages.first?.title == "Start")
    #expect(store.current.proposal == nil)
    try await wait(store) { store.phase == .ready }
    #expect(store.liveStages.isEmpty)
    var proposal = try #require(store.current.proposal)
    #expect(proposal.route.next == "propose_plan")
    #expect(proposal.route.goal == "Personal edit")
    #expect(proposal.route.brief == brief)
    #expect(proposal.route.stages.first?.steps.count == 2)
    #expect(store.library.active.isEmpty)
    proposal.route.stages[0].checkpoint = "Edited checkpoint"
    store.editProposal(proposal)
    store.reload()
    try await wait(store) { store.phase == .ready }
    #expect(store.current.proposal == proposal)
    store.draft = "revise"
    store.send()
    try await wait(store) { store.phase == .ready }
    proposal = try #require(store.current.proposal)
    #expect(proposal.name == "Revised")
    #expect(proposal.route.next == "Edit received")
    let count = store.messages.count
    proposal.name = "Edited plan"
    try store.confirm(proposal)
    try await wait(store) { store.phase == .ready }
    #expect(store.library.active.map(\.name) == ["Edited plan"])
    #expect(store.current.proposal == nil)
    #expect(store.messages.count == count)
    #expect(store.current.brief == nil)
    #expect(store.plan.route?.brief == brief)
    #expect(store.plan.route?.stages.last?.checkpoint == "Explain one choice")
    store.draft = "context"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.text == "confirmed")
}

@Test @MainActor func interruptedDraftDoesNotReplaceTheStartingPoint() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try makeStore(in: dir)
    defer { store.close() }
    var library = Library()
    library.confirm(Proposal(name: "Another plan"))
    let active = library.plan.id
    library.startPlan()
    library.current.model = Model(provider: "mock-a", id: "same")
    let brief = PlanBrief(
        goal: "Explore", baseline: "Beginning", evidence: "A sample", constraints: "Weekends", kind: .practice)
    library.current.brief = brief
    try library.save(to: dir)
    store.start()
    try await wait(store) { store.phase == .ready }
    store.generatePlan()
    try await wait(store) { !store.liveStages.isEmpty || store.phase == .ready }
    try #require(!store.liveStages.isEmpty)
    store.stop()
    try await wait(store) { store.phase == .ready }
    #expect(store.current.proposal == nil)
    #expect(store.current.brief == brief)
    #expect(store.canGeneratePlan)
    #expect(store.liveStages.isEmpty)
    store.generatePlan()
    try await wait(store) { !store.liveStages.isEmpty || store.phase == .ready }
    store.resume(active)
    #expect(store.liveStages.isEmpty)
    try await wait(store) { store.phase == .ready }
    #expect(store.current.proposal == nil)
    store.startPlan()
    try await wait(store) { store.phase == .ready }
    #expect(store.current.proposal?.route.brief == brief)
    #expect(store.current.proposal?.complete == true)
}

@Test @MainActor func readyCourseReplacesOldOutlineOnlyAfterReceivingLessons() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try makeStore(in: dir)
    defer { store.close() }
    let previous = Proposal(name: "Old outline", route: Route(stages: [PlanStage(title: "Start")]))
    let brief = PlanBrief(
        goal: "Explore", baseline: "Can explain the basics", evidence: "My example", constraints: "Flexible",
        kind: .course)
    var library = Library()
    library.current.model = Model(provider: "mock-a", id: "same")
    library.current.previousProposal = previous
    library.current.brief = brief
    try library.save(to: dir)
    store.start()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.isEmpty)
    #expect(store.canGeneratePlan)

    store.draft = "text only"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.error != nil)
    #expect(store.current.proposal == nil)
    #expect(store.current.previousProposal == previous)
    #expect(store.canGeneratePlan)

    store.generatePlan()
    try await wait(store) { store.phase == .ready }
    let proposal = try #require(store.current.proposal)
    #expect(proposal.complete)
    #expect(proposal.route.brief == brief)
    #expect(proposal.route.lessonCount == 4)
    #expect(store.current.previousProposal == nil)
    #expect(store.library.active.isEmpty)
    #expect(!store.canGeneratePlan)

    store.dismissProposal()
    store.draft = "Please draft the course here"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.current.proposal?.route.lessonCount == 4)
    #expect(store.current.previousProposal == nil)
    #expect(store.library.active.isEmpty)
}

@Test @MainActor func courseKeepsItsLessonsAndTeachesTheSelectedOne() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try makeStore(in: dir)
    defer { store.close() }
    store.start()
    try await wait(store) { store.phase == .ready }
    store.choose(Model(provider: "mock-a", id: "same"))
    for message in ["draft", "teach back"] {
        store.draft = message
        store.send()
        if message == "teach back" {
            try await wait(store) {
                store.liveStages.first?.lessons.first == "Start Concept" || store.phase == .ready
            }
            #expect(store.liveStages.first?.lessons.first == "Start Concept")
            #expect(store.current.proposal == nil)
        }
        try await wait(store) { store.phase == .ready }
    }
    var course = try #require(store.current.proposal)
    #expect(store.current.brief?.kind == .course)
    #expect(store.messages.filter(\.isUser).map(\.text) == ["draft", "teach back"])
    #expect(store.library.active.isEmpty)
    #expect(course.route.next == "propose_course")
    #expect(course.route.isCourse)
    #expect(course.route.lessonCount == 4)
    #expect(course.complete)
    #expect(course.route.currentLesson?.example == "An example of Concept")
    #expect(course.route.currentLesson?.check == "Can you explain Concept?")
    course.route.stages[0].lessons[1].example = ""
    #expect(!course.complete)
    #expect(throws: AppError.self) { try store.confirm(course) }
    course.route.stages[0].lessons[1].example = "A new example"
    course.route.move(to: 1, lesson: 2)
    store.editProposal(course)
    try store.confirm(course)
    let next = try #require(store.plan.route?.followingLesson)
    #expect(next.chapter == 2 && next.lesson == 1)
    store.moveTo(next.chapter, lesson: next.lesson)
    #expect(store.plan.route?.currentLesson?.title == "Build Concept")
    let saved = try Library.load(from: dir)
    #expect(saved.plan.route?.stages[0].lessons[1].example == "A new example")
    #expect(saved.plan.route?.lesson == 1 && saved.plan.route?.stage == 2)
    store.draft = "Unsent notes"
    store.explainLesson()
    #expect(store.draft == "Unsent notes")
    store.draft = ""
    store.explainLesson()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.text == "Teach 2.1")
    #expect(store.current.proposal == nil)
    store.moveTo(2, lesson: 2)
    #expect(store.plan.route?.followingLesson == nil)
}

@Test @MainActor func codexBrowserAndAccount() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try makeStore(in: dir)
    defer { store.close() }
    store.start()
    try await wait(store) { store.phase == .ready }
    #expect(!store.codexConnected)
    var receivedAuthorizationURL = false
    store.connectCodex(signIn: true) { url in
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        receivedAuthorizationURL =
            url.host == "auth.openai.com"
            && fields.contains { $0.name == "code_challenge_method" && $0.value == "S256" }
            && fields.contains { $0.name == "state" }
        return true  // Do not open a browser or log in during a test.
    }
    try await wait(store) { receivedAuthorizationURL }
    #expect(store.phase == .signingIn)
    store.reload()
    try await wait(store) { store.phase == .ready }
    #expect(!store.codexConnected)

    try installCodexFixture(in: store.runtime)
    store.reload()
    try await wait(store) { store.phase == .ready }
    #expect(store.codexConnected)
    let models = store.models.filter { $0.provider == Provider.codex.rawValue }
    #expect(models.map(\.label) == ["Zeta", "Alpha"])
    store.choose(Model(provider: "openai-codex", id: "zeta"))
    #expect(store.selectedModel?.label == "Zeta")
    store.reload()
    try await wait(store) { store.phase == .ready }
    #expect(store.selectedModel?.label == "Zeta")
    store.draft = "offline model check"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.error == nil)
    #expect(store.messages.last?.text == "zeta")
    store.refreshModels()
    try await wait(store) { store.phase == .ready }
    #expect(store.catalogWarning == nil)
    try installCodexFixture(in: store.runtime, account: "unauthorized")
    store.refreshModels()
    try await wait(store) { store.phase == .ready }
    #expect(store.codexConnected)
    #expect(store.catalogWarning == localized("无法访问 Codex 模型，请重新登录。"))
    #expect(!store.models.contains { $0.provider == Provider.codex.rawValue })
    #expect(store.selectedModel == nil)
    #expect(store.models.contains { $0.provider == "mock-a" })
    store.connectCodex(signIn: false)
    try await wait(store) { store.phase == .ready }
    #expect(!store.codexConnected)
}

private func installCodexFixture(in runtime: PiRuntime, account: String = "offline") throws {
    let info = #"{"https://api.openai.com/auth":{"chatgpt_account_id":"\#(account)"}}"#
    let payload = Data(info.utf8).base64EncodedString()
    let fixture = """
        {"openai-codex":{"type":"oauth","access":"test.\(payload).fake","refresh":"unused","expires":4102444800000}}
        """
    try fixture.write(to: runtime.config.appending(path: "auth.json"), atomically: true, encoding: .utf8)
    try #"{"transport":"sse","retry":{"enabled":false}}"#.write(
        to: runtime.config.appending(path: "settings.json"), atomically: true, encoding: .utf8)
}

@Test @MainActor func newCatalogModelsAreSelectable() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try makeStore(in: dir)
    let runtime = store.runtime
    try runtime.prepare(store.plan.id)
    try installCodexFixture(in: runtime)
    let process = runtime.process(for: store.plan.id, keys: [:])
    process.arguments?.append(contentsOf: ["-e", dir.appending(path: "mock.ts").path])
    let pi = try PiClient(process)
    defer { pi.close() }
    for id in ["zeta", "alpha"] {
        let path = runtime.folder(for: store.plan.id).appending(path: id + ".jsonl")
        try await pi.request("switch_session", ["sessionPath": path.path])
        try await pi.request("set_model", ["provider": "openai-codex", "modelId": id])
    }
}

@MainActor
private func completeInterview(_ store: ChatStore) async throws {
    try #require(store.current.proposal == nil && store.current.brief != nil)
    store.draft = "my sample"
    store.send()
    try await wait(store) { store.phase == .ready }
    try #require(store.current.proposal?.complete == true)
}

@Test @MainActor func piConversationLifecycle() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try makeStore(in: dir)
    defer { store.close() }
    store.start()
    try await wait(store) { store.phase == .ready }
    let first = store.current
    let a = Model(provider: "mock-a", id: "same")
    let b = Model(provider: "mock-b", id: "same")
    try #require(store.models.contains(a) && store.models.contains(b))
    store.choose(a)
    store.draft = "测试\u{2028}分隔符"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.text == "mock-a-默认-1")
    try await completeInterview(store)
    try store.confirm(try #require(store.current.proposal))
    try await wait(store) { store.phase == .ready }
    store.choose(b)
    store.draft = "接着聊"
    store.send()
    store.startPlan()
    let other = store.current.id
    store.draft = "另一条草稿"
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.isEmpty)
    store.select(first.id)
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.text == "mock-b-默认-3")
    #expect(store.messages.first?.text == "测试\u{2028}分隔符")

    store.startPlan()
    try await wait(store) { store.phase == .ready }
    #expect(store.current.id == other)
    #expect(store.draft == "另一条草稿")
    store.draft = "draft"
    store.send()
    try await wait(store) { store.phase == .ready }
    try await completeInterview(store)
    try store.confirm(try #require(store.current.proposal), memory: "测试木管")
    try await wait(store) { store.phase == .ready }
    store.draft = "配器"
    store.send()
    try await wait(store) { store.phase == .ready }
    #expect(store.messages.last?.text == "mock-b-木管-3")
    store.draft = "另一条草稿"
    store.select(first.id)
    try await wait(store) { store.phase == .ready }
    store.close()

    let restored = try makeStore(in: dir)
    defer { restored.close() }
    restored.start()
    try await wait(restored) { restored.phase == .ready }
    #expect(restored.selectedModel == b)
    #expect(restored.library.sessions.first { $0.id == other }?.draft == "另一条草稿")
    #expect(restored.messages.count == 6)
    restored.draft = "继续"
    restored.send()
    try await wait(restored) { restored.phase == .ready }
    #expect(restored.messages.last?.text == "mock-b-默认-4")
    restored.draft = "停止"
    restored.send()
    try await wait(restored) { restored.phase == .streaming && restored.messages.last?.text.isEmpty == false }
    restored.stop()
    try await wait(restored) { restored.phase == .ready }
    #expect(restored.messages.last?.stopped == true)
}
