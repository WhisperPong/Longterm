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
    private func failSend(_ store: ChatStore) async throws {
        try #require(store.busy)
        // Disconnect before yielding the main actor so the request never reaches the network.
        let api = store.providers.api
        store.providers.restoreAPI(APIProviders())
        defer { store.providers.restoreAPI(api) }
        let deadline = ContinuousClock.now + .seconds(2)
        while store.busy && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!store.busy)
    }

    @Test @MainActor func disconnectedModelsCannotCreateATransport() async throws {
        let providers = ModelProviders()
        for provider in Provider.allCases {
            let model = Model(provider: provider.rawValue, id: "test")
            await #expect(throws: AppError.self) {
                _ = try await providers.transport(for: model)
            }
        }
    }

    @Test @MainActor func allAPIServicesSendDirectlyAcrossPlansAndRestartsOnlyAfterUserAction() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        var api = APIProviders()
        try api.loadCatalog()
        for provider in Provider.apiProviders where provider != .compatible { api.keys[provider] = "stub" }
        api.compatible = try CompatibleAPI(address: "https://example.test/v1", key: "stub", models: "test")
        let providers = ModelProviders(catalogDirectory: file.deletingPathExtension())
        providers.restoreAPI(api)
        let store = ChatStore(url: file, providers: providers)
        for service in Provider.apiProviders {
            let model = try #require(providers.models.first { $0.service == service })
            let goal = "My goal for \(service.rawValue)"
            try #require(store.startPlan(goal: goal))
            store.choose(model)
            for chat in [store, ChatStore(url: file, providers: providers)] {
                try #require(chat.selectedModel == model && chat.draft == goal)
                #expect(!chat.busy && chat.messages.isEmpty)
                chat.send()
                // Stop on the same actor before the network task can run.
                defer { chat.stop() }
                #expect(chat.liveReply?.question.text == goal)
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
        let original = try #require(store.liveReply?.question.text)
        try await failSend(store)
        let retry = try #require(store.retryAction)
        retry()
        #expect(store.generatingPlan)
        #expect(store.liveReply?.question.text == original)
        #expect(store.draft.isEmpty)
        store.stop()
        store.choose(Model(provider: "anthropic", id: "another"))
        retry()
        #expect(!store.busy)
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
        try #require(store.busy)
        try #require(store.startPlan(goal: "Second idea"))
        #expect(store.replyingPlanID == plan)
        #expect(!store.library.hasHistory)
        try await failSend(store)
        #expect(store.replyingPlanID == nil)
        #expect(store.error == nil)
        #expect(store.retryAction == nil)
        store.resume(plan)
        #expect(store.error != nil)
        #expect(store.draft == "First idea")
        let retry = try #require(store.retryAction)
        store.error = nil
        retry()
        defer { store.stop() }
        #expect(store.liveReply?.question.text == "First idea")
    }

    @Test @MainActor func lessonActionsCanRetryOnlyInTheOriginalLesson() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try connectedStore(file)
        try #require(store.update { try $0.addTestPlan(TestPlans.course) })
        store.choose(try #require(store.providers.models.first))
        store.explainLesson()
        try await failSend(store)
        #expect(store.error != nil)
        #expect(store.draft.isEmpty)
        let retry = try #require(store.retryAction)
        store.moveTo(1, lesson: 2)
        #expect(store.retryAction == nil)
        retry()
        #expect(!store.busy)
    }

    @Test @MainActor func retriesAndExistingTransportsCannotFollowAModelIDToANewAddress() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = try connectedStore(file)
        let model = try #require(store.selectedModel)
        let transport = try await store.providers.transport(for: model)
        try #require(
            store.update { try $0.record(AgentReply(text: "Answer"), for: $0.turn(text: "First", model: model)) })
        store.draft = "Private idea"
        store.send()
        try await failSend(store)
        let retry = try #require(store.retryAction)
        var api = APIProviders()
        api.compatible = try CompatibleAPI(
            address: "https://second.test/v1", key: "another", models: "test",
            existing: store.providers.api.compatible)
        store.providers.restoreAPI(api)
        let replacement = try #require(store.providers.models.first)
        #expect(store.selectedModel == nil)
        #expect(store.shouldAskAboutHistory(replacement))
        #expect(store.retryAction == nil)
        retry()
        #expect(!store.busy)
        #expect(store.draft == "Private idea")
        await #expect(throws: AppError.self) {
            _ = try await store.providers.transport(for: model)
        }
        await #expect(throws: CancellationError.self) {
            try await transport(Data()) { _ in false }
        }
        store.choose(replacement)
        #expect(store.canSend && !store.busy)
        #expect(store.messages.map(\.text) == ["First", "Answer"])
        #expect(!store.shouldAskAboutHistory(replacement))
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
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        store.send()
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
            #expect(!store.busy)
        }
        #expect(store.library.drafts.count == GoalExample.allCases.count)
        var api = APIProviders()
        api.compatible = try CompatibleAPI(address: "https://example.test/v1", key: "stub", models: "one,two")
        providers.restoreAPI(api)
        #expect(store.selectedModel == nil)
        let selected = try #require(providers.models.last)
        store.choose(selected)
        #expect(store.canSend)
        #expect(!store.busy)
        #expect(store.messages.isEmpty)
        let original = store.plan
        #expect(store.draft == GoalExample.habit.goal)
        store.send()
        #expect(store.liveReply?.question.text == GoalExample.habit.goal)
        store.stop()
        #expect(store.draft == GoalExample.habit.goal)
        try #require(store.startPlan())
        #expect(store.draft.isEmpty)
        store.resume(original.id)
        #expect(store.draft == GoalExample.habit.goal)
        #expect(store.selectedModel == selected)
        #expect(!store.busy)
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
        try #require(store.busy)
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
        #expect(updated.serverID == saved.serverID)
        #expect(updated.modelIDs == ["a", "b", "c"])
        for changed in ["https://different.test/v1", "https://example.test/other", "https://example.test:8443/v1"]
        {
            #expect(throws: AppError.self) {
                try CompatibleAPI(address: changed, key: " ", models: "a", existing: saved)
            }
        }
    }
}
