import Foundation
import Testing

@testable import Longterm

struct FirstRunTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "longterm-new-\(UUID().uuidString).json")
    }

    @MainActor
    private func connectedStore(_ file: URL) throws -> ChatStore {
        let providers = ModelProviders(catalogDirectory: file.deletingPathExtension())
        var api = APIProviders()
        api.compatible = try CompatibleAPI(address: "https://example.test/v1", key: "stub", models: "test")
        providers.restoreAPI(api)
        return ChatStore(url: file, providers: providers)
    }

    @MainActor
    private func interruptSend(_ store: ChatStore) throws {
        let item = try #require(store.pending)
        store.pending = nil
        store.allow(item)
        // Revoke before yielding the main actor so transport fails without contacting a server.
        store.providers.revokePermissions()
        try #require(store.busy)
    }

    @MainActor
    private func waitForSendToFinish(_ store: ChatStore) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while store.busy && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!store.busy)
    }

    @Test @MainActor func onlyOfficialOpenAIConnectionsSkipTheSendPrompt() async throws {
        let providers = ModelProviders()
        let plan = UUID()
        for provider in Provider.allCases {
            let model = Model(provider: provider.rawValue, id: "gpt-4")
            let direct = provider == .codex || provider == .openai
            #expect(providers.requiresSendConfirmation(for: model, in: plan) == !direct)
            if direct {
                // Suppressing the prompt must not authorize a disconnected account.
                await #expect(throws: AppError.self) {
                    _ = try await providers.transport(for: model, in: plan)
                }
            }
        }
    }

    @Test @MainActor func openAISendsDirectlyAcrossPlansAndRestartsOnlyAfterUserAction() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        var api = APIProviders()
        try api.loadCatalog()
        api.keys[.openai] = "stub"
        let model = try #require(api.models.first)
        for _ in 0..<2 {
            let providers = ModelProviders(catalogDirectory: file.deletingPathExtension())
            providers.restoreAPI(api)
            let store = ChatStore(url: file, providers: providers)
            store.choose(model)
            for goal in ["First idea", "Another idea"] {
                try #require(store.startPlan(goal: goal))
                try #require(store.selectedModel == model)
                #expect(!store.busy)
                #expect(store.messages.isEmpty)
                store.send()
                // Stop on the same actor before the network task can run.
                defer { store.stop() }
                #expect(store.pending == nil)
                #expect(store.liveReply?.question.text == goal)
                #expect(providers.allowed.isEmpty)
            }
        }
    }

    @Test @MainActor func retryingDraftGenerationKeepsTheCommandAndRespectsTheCurrentModel() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try connectedStore(file)
        store.editBrief(
            PlanBrief(goal: "Sketch", baseline: "Beginner", evidence: "First attempt", kind: .practice))
        store.generatePlan()
        let original = try #require(store.pending)
        try interruptSend(store)
        try await waitForSendToFinish(store)
        let retry = try #require(store.retryAction)
        retry()
        #expect(store.pending?.generate == true)
        #expect(store.pending?.text == original.text)
        #expect(store.draft.isEmpty)
        store.pending = nil
        store.choose(Model(provider: "anthropic", id: "another"))
        retry()
        #expect(store.pending == nil)
        #expect(store.retryAction == nil)
        #expect(store.error == nil)
    }

    @Test @MainActor func setupDistinguishesMissingCredentialsFromALocalReadError() {
        let providers = ModelProviders()
        #expect(providers.setupHint == localized("发送前需要登录 ChatGPT 或填写 API 密钥。"))
        providers.error = localized("无法访问钥匙串。")
        #expect(providers.setupHint == providers.error)
    }

    @Test @MainActor func sendErrorsBelongToTheOriginalConversation() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try connectedStore(file)
        let plan = store.plan.id
        store.draft = "First idea"
        store.send()
        try interruptSend(store)
        try #require(store.startPlan(goal: "Second idea"))
        #expect(store.replyingPlanID == plan)
        #expect(!store.library.hasHistory)
        try await waitForSendToFinish(store)
        #expect(store.replyingPlanID == nil)
        #expect(store.error == nil)
        #expect(store.retryAction == nil)
        store.resume(plan)
        #expect(store.error != nil)
        #expect(store.draft == "First idea")
        let retry = try #require(store.retryAction)
        store.error = nil
        retry()
        #expect(store.pending?.text == "First idea")
    }

    @Test @MainActor func lessonActionsCanRetryOnlyInTheOriginalLesson() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try connectedStore(file)
        try #require(store.update { try $0.addTestPlan(TestPlans.course) })
        store.explainLesson()
        try interruptSend(store)
        try await waitForSendToFinish(store)
        #expect(store.error != nil)
        #expect(store.draft.isEmpty)
        let retry = try #require(store.retryAction)
        store.moveTo(1, lesson: 2)
        #expect(store.retryAction == nil)
        retry()
        #expect(store.pending == nil)
        #expect(!store.busy)
    }

    @Test @MainActor func approvalDoesNotFollowAModelIDToANewAddress() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try connectedStore(file)
        store.draft = "Private idea"
        store.send()
        let item = try #require(store.pending)
        store.pending = nil
        var api = APIProviders()
        api.compatible = try CompatibleAPI(address: "https://second.test/v1", key: "another", models: "test")
        store.providers.restoreAPI(api)
        store.allow(item)
        defer { store.stop() }
        #expect(!store.busy)
        #expect(store.providers.requiresSendConfirmation(for: item.model, in: store.plan.id))
        #expect(store.draft == "Private idea")
    }

    @Test func reopeningADraftFindsTheDisplayedConversationWithoutCombiningHistory() throws {
        var workspace = Workspace()
        let original = workspace.session.id
        let plan = workspace.plan
        let model = Model(provider: "openai", id: "one")
        try workspace.record(
            AgentReply(text: "What have you drawn?", diagnostic: true),
            for: workspace.turn(text: "Sketchbook", model: model))
        workspace.library.current.proposal = TestPlans.practice
        workspace.choose(Model(provider: "anthropic", id: "two"), carryingHistory: false)
        let branch = workspace.session.id
        #expect(workspace.entries.isEmpty)
        #expect(workspace.library.hasHistory)
        let draft = try #require(workspace.library.drafts.first)
        #expect(draft.title == TestPlans.practice.name)
        #expect(draft.hasProposal)
        workspace.resume(plan.id)
        #expect(workspace.session.id == original)
        #expect(workspace.session.proposal == TestPlans.practice)
        workspace.library.select(branch)
        #expect(workspace.entries.isEmpty)
        workspace.startPlan()
        workspace.resume(plan.id)
        #expect(workspace.session.id == original)
        #expect(workspace.library.currentPlanSessions.map(\.id) == [branch, original])
        workspace.library.select(branch)
        workspace.draft = "Another idea"
        workspace.startPlan()
        workspace.resume(plan.id)
        #expect(workspace.session.id == branch)
        #expect(workspace.draft == "Another idea")
        #expect(workspace.entries.isEmpty)
    }

    @Test @MainActor func selectingPlanAndLessonCommitsTogetherOrKeepsTheCurrentPlan() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = ChatStore(url: file)
        try #require(store.update { try $0.addTestPlan(TestPlans.course) })
        let course = store.plan.id
        try #require(store.startPlan(goal: "An unsent idea"))
        let idea = store.plan.id
        try #require(store.resume(course, stage: 2, lesson: 2))
        let reopened = try Workspace.load(file)
        #expect(reopened.plan.id == course)
        #expect(reopened.plan.route?.stage == 2)
        #expect(reopened.plan.route?.lesson == 2)
        #expect(!store.resume(UUID()))

        // A directory in place of the file reliably fails even on a writable test volume.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(!store.resume(idea))
        #expect(store.plan.id == course)
        #expect(store.localError != nil)
    }

    @Test @MainActor func failedDraftSaveStopsTheRequestBeforeTransmission() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try connectedStore(file)
        store.draft = "Keep this idea"
        store.send()
        let item = try #require(store.pending)
        store.pending = nil
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        store.allow(item)
        defer { store.stop() }
        #expect(store.localError != nil)
        #expect(!store.busy)
        #expect(store.messages.isEmpty)
        #expect(store.draft == "Keep this idea")
    }

    @Test @MainActor func savingAnIdeaDoesNotLeaveABackgroundWriter() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        weak var released: ChatStore?
        do {
            let store = ChatStore(url: file)
            released = store
            store.draft = "An unsent idea"
            store.save()
        }
        #expect(released == nil)
        #expect(try Workspace.load(file).draft == "An unsent idea")
    }

    @Test func blankPagesAreReusedButLocalIdeasSurviveRestartAndStayPrivate() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = Workspace()
        let idea = workspace.plan
        #expect(workspace.library.isEmpty)
        workspace.draft = " \n"
        workspace.startPlan()
        #expect(workspace.library.isEmpty)
        #expect(workspace.plan.id == idea.id)
        let text = "My unfinished\nsketchbook idea"
        workspace.draft = text
        workspace.startPlan()
        workspace.startPlan()
        #expect(!workspace.library.isEmpty)
        #expect(workspace.library.plans.count == 2)
        let matches = workspace.library.drafts(matching: "sketchbook")
        #expect(matches.map(\.plan) == [idea])
        let preview = try #require(matches.first)
        #expect(!preview.title.contains("\n"))
        #expect(workspace.library.schedule(for: "today").tasks.isEmpty)
        workspace.trackChanges()
        #expect(workspace.syncSnapshot().changes.isEmpty)
        try workspace.save(file)
        var restored = try Workspace.load(file)
        restored.resume(idea.id)
        #expect(restored.draft == text)
        #expect(restored.session.title.isEmpty)
        restored.draft = ""
        #expect(restored.library.isEmpty)
    }

    @MainActor
    @Test func exampleIsEditableAndModelSelectionNeverSendsOrOverwritesInput() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let providers = ModelProviders(catalogDirectory: file.deletingPathExtension())
        let store = ChatStore(url: file, providers: providers)
        #expect(!store.canSubmit)
        for example in GoalExample.allCases {
            try #require(store.startPlan(goal: example.goal))
            #expect(store.draft == example.goal)
            #expect(store.messages.isEmpty)
            #expect(store.canSubmit)
            #expect(!store.canSend)
            #expect(store.pending == nil)
        }
        #expect(store.library.drafts.count == GoalExample.allCases.count)
        var api = APIProviders()
        api.compatible = try CompatibleAPI(address: "https://example.test/v1", key: "stub", models: "one,two")
        providers.restoreAPI(api)
        #expect(store.selectedModel == nil)
        let selected = try #require(providers.models.last)
        store.choose(selected)
        #expect(store.canSend)
        #expect(store.pending == nil)
        let original = store.plan
        store.send()
        #expect(store.pending?.text == GoalExample.habit.goal)
        #expect(store.pending?.model == selected)
        #expect(!store.busy)
        #expect(store.messages.isEmpty)
        store.pending = nil
        #expect(store.draft == GoalExample.habit.goal)
        #expect(providers.requiresSendConfirmation(for: selected, in: original.id))
        try #require(store.startPlan())
        #expect(store.draft.isEmpty)
        store.resume(original.id)
        #expect(store.draft == GoalExample.habit.goal)
        #expect(store.selectedModel == selected)
        #expect(store.pending == nil)
    }

    @MainActor
    @Test func disabledAndReplacedEditorsCannotEraseAnUnsentGoal() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let providers = ModelProviders(catalogDirectory: file.deletingPathExtension())
        var api = APIProviders()
        api.compatible = try CompatibleAPI(address: "https://example.test/v1", key: "stub", models: "one")
        providers.restoreAPI(api)
        let store = ChatStore(url: file, providers: providers)
        let original = store.plan.id
        let editor = store.composerText
        let goal = "  An unsent goal\n"
        editor.wrappedValue = goal
        store.send()
        let pending = try #require(store.pending)
        store.pending = nil
        store.allow(pending)
        // Simulate the field losing focus as the live reply replaces it.
        let disabled = store.composerText
        #expect(disabled.wrappedValue.isEmpty)
        editor.wrappedValue = ""
        disabled.wrappedValue = ""
        store.stop()
        disabled.wrappedValue = ""
        #expect(store.composerText.wrappedValue == goal)
        #expect(try Workspace.load(file).draft == goal)
        #expect(store.messages.isEmpty)
        try #require(store.startPlan(goal: "Another idea"))
        editor.wrappedValue = ""
        #expect(store.draft == "Another idea")
        store.resume(original)
        #expect(store.draft == goal)
    }

    @MainActor
    @Test(arguments: [TestPlans.course, TestPlans.practice])
    func proposalRequiresConfirmationBeforeAppearingInToday(_ proposal: Proposal) throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = ChatStore(url: file)
        let model = Model(provider: "compatible", id: "stub")
        let planID = store.plan.id
        let day = DailySchedule.key(for: Date())
        try #require(
            store.update { workspace in
                try workspace.record(
                    AgentReply(text: "What have you tried?", diagnostic: true),
                    for: workspace.turn(text: "A new goal", model: model))
                let brief = PlanBrief(
                    goal: "A new goal", baseline: "First attempt", evidence: "I tried once",
                    constraints: "Flexible", kind: proposal.route.isCourse ? .course : .practice)
                try workspace.record(
                    AgentReply(text: "Draft", brief: brief, proposal: proposal),
                    for: workspace.turn(text: brief.evidence, model: model))
            })
        #expect(store.library.schedule(for: day).tasks.isEmpty)
        try #require(store.startPlan())
        #expect(store.current.proposal == nil)
        store.resume(planID)
        let pending = try #require(store.current.proposal)
        let history = store.messages
        store.confirm(pending)
        #expect(store.confirmation != nil)
        #expect(store.messages == history)
        #expect(store.library.drafts.isEmpty)
        #expect(store.library.schedule(for: day).tasks.map(\.planID) == [planID])
        #expect(store.current.proposal == nil)
        let topic = try #require(store.plan.route?.topicID)
        let step = "Try another example"
        try #require(store.update { $0.saveProgress(ProgressRecord(state: .inProgress, next: step), for: topic) })
        #expect(store.confirmation == nil)
        #expect(store.plan.nextStep == step)
        #expect(store.library.active.first?.nextStep == step)
        store.moveTo(2)
        #expect(store.plan.nextStep == store.plan.route?.next)
        store.moveTo(1)
        #expect(store.plan.nextStep == step)
        try #require(store.startPlan())
        #expect(store.confirmation == nil)
        store.resume(planID)
        #expect(store.confirmation == nil)
    }

    @Test func schedulingSuggestsTheNextQuarterWithoutChangingTheTask() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let task = DailyTask(planID: UUID())
        let start = Date(timeIntervalSince1970: (9 * 60 + 7) * 60)
        let scheduled = task.scheduling(at: start, calendar: utc)
        #expect(scheduled.startMinute == 9 * 60 + 15)
        #expect(task.startMinute == nil)
        let late = Date(timeIntervalSince1970: 86399)
        #expect(!task.scheduling(at: late, calendar: utc).endsAfterMidnight)
        #expect(scheduled.scheduling(at: late, calendar: utc) == scheduled)
    }

    @MainActor
    @Test func modelSettingsReopenTheActiveServiceEvenWhenItsListIsUnavailable() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let providers = ModelProviders(catalogDirectory: file.deletingPathExtension())
        let store = ChatStore(url: file, providers: providers)
        #expect(store.preferredAPIProvider == .openai)
        var api = APIProviders()
        api.keys[.anthropic] = "stub"
        providers.restoreAPI(api)
        #expect(store.preferredAPIProvider == .anthropic)
        api.compatible = try CompatibleAPI(address: "https://example.test/v1", key: "stub", models: "")
        providers.restoreAPI(api)
        store.choose(Model(provider: Provider.compatible.rawValue, id: "missing"))
        #expect(store.selectedModel == nil)
        #expect(store.preferredAPIProvider == .compatible)
        store.choose(Model(provider: Provider.codex.rawValue, id: "account"))
        #expect(store.preferredAPIProvider == .anthropic)
    }

    @Test func modelListErrorsSuggestAnAppropriateNextStep() throws {
        let url = try #require(URL(string: "https://example.test/v1/models"))
        for code in [401, 403, 404, 405, 501] {
            let response = try #require(
                HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
            let issue: ModelListIssue = code == 401 || code == 403 ? .accessDenied : .unavailable
            #expect(throws: issue) { try ServiceClient.checkCatalog(response) }
        }
        #expect(!ModelListIssue.accessDenied.suggestsManualIDs)
        #expect(!ModelListIssue.other("Offline").suggestsManualIDs)
        #expect(ModelListIssue.unavailable.suggestsManualIDs)
        #expect(ModelListIssue.empty.suggestsManualIDs)
    }

    @Test func onlyTheSameEndpointCanReuseItsLocalKey() throws {
        let endpoint = "https://example.test/v1"
        let saved = try CompatibleAPI(address: endpoint, key: "stub", models: "")
        let updated = try CompatibleAPI(address: " \(endpoint)\n", key: "", models: "a, b，a \nc", existing: saved)
        #expect(updated.key == saved.key)
        #expect(updated.modelIDs == ["a", "b", "c"])
        for changed in ["https://different.test/v1", "https://example.test/other", "https://example.test:8443/v1"]
        {
            #expect(throws: AppError.self) {
                try CompatibleAPI(address: changed, key: " ", models: "a", existing: saved)
            }
        }
    }
}
