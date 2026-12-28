import Foundation
import Testing

@testable import Longterm

struct SyncTests {
    @Test func firstSyncUnitesExistingPlansAndKeepsLocalSelection() throws {
        var mac = Workspace()
        var phone = Workspace()
        try mac.addTestPlan(TestPlans.course)
        try phone.addTestPlan(TestPlans.practice)
        let course = mac.plan
        let practice = phone.plan
        mac.trackChanges()
        phone.trackChanges()

        try phone.merge([mac.syncSnapshot()])
        try mac.merge([phone.syncSnapshot()])
        try mac.merge([phone.syncSnapshot()])

        #expect(mac.plan == course)
        #expect(phone.plan == practice)
        #expect(mac.library.active == [course, practice])
        #expect(phone.library.active == [practice, course])
        #expect(mac.library.sessions.count == 2)
        phone.resume(course.id)
        #expect(phone.session.id == mac.session.id)
    }

    @Test func draftRoundtripIncludesConversationAndMemoryButNoPrivateFields() throws {
        var mac = Workspace()
        let model = Model(provider: "private-provider", id: "personal-model")
        try mac.record(
            AgentReply(text: "What have you tried?", diagnostic: true),
            for: mac.turn(text: "Music", model: model))
        let start = PlanBrief(
            goal: "Music", baseline: "Piano", evidence: "notes", constraints: "30 min", kind: .course)
        try mac.record(
            AgentReply(text: "Draft", brief: start, proposal: TestPlans.course),
            for: mac.turn(text: "I can read notes", model: model))
        mac.note("private-note")
        mac.draft = "unsent-draft"
        mac.library.current.digest = ConversationDigest(through: mac.entries[1].id, text: "local-summary")
        mac.journal.memory = "Learning goals"
        mac.trackChanges()
        let data = try JSONEncoder().encode(mac.syncSnapshot())
        let json = String(decoding: data, as: UTF8.self)
        for secret in ["private-note", "unsent-draft", "private-provider", "personal-model", "local-summary"] {
            #expect(!json.contains(secret))
        }

        var phone = Workspace()
        phone.trackChanges()
        try phone.merge([JSONDecoder().decode(SyncSnapshot.self, from: data)])
        let syncedDraft = try #require(phone.library.drafts.first)
        phone.resume(syncedDraft.id)
        #expect(phone.session.proposal == mac.session.proposal)
        #expect(phone.session.brief == start)
        #expect(phone.plan.id == mac.plan.id)
        #expect(phone.journal.memory == "Learning goals")
        #expect(phone.entries == Array(mac.entries.prefix(4)))
        #expect(phone.library.plans.count == 1)
        #expect(phone.session.model == nil)
        #expect(phone.draft.isEmpty)
        let local = Model(provider: "openai", id: "other")
        phone.library.lastModel = local
        #expect(Model.selected(in: phone.library, from: [local], account: "chatgpt") == nil)
    }

    @Test func twoOfflineLessonsMergeIndependentlyOfCursorAndCourseEdit() throws {
        var mac = Workspace()
        try mac.addTestPlan(TestPlans.course)
        mac.trackChanges()
        let first = try #require(mac.plan.route?.topicID)
        var phone = Workspace()
        phone.trackChanges()
        try phone.merge([mac.syncSnapshot()])
        phone.resume(mac.plan.id)
        let a = mac
        let b = phone
        phone.move(to: 2, lesson: 2)
        let last = try #require(phone.plan.route?.topicID)
        phone.saveProgress(ProgressRecord(state: .inProgress, learned: "Exploring"), for: last)
        phone.journal.memory = "Morning"
        phone.trackChanges(from: b, at: .now.addingTimeInterval(5))

        var course = mac.plan.outline
        course.name = "Revised course"
        try mac.editPlan(course)
        mac.saveProgress(ProgressRecord(state: .completed, learned: "Done"), for: first)
        mac.journal.memory = "Afternoon"
        mac.trackChanges(from: a, at: .now.addingTimeInterval(10))
        let left = mac.syncSnapshot()
        let right = phone.syncSnapshot()
        try mac.merge([right])
        try phone.merge([left])

        for space in [mac, phone] {
            #expect(space.plan.name == "Revised course")
            #expect(space.plan.route?.topicID == last)
            #expect(space.plan.completion.completed == 1)
            #expect(space.progressRecord(for: first).learned == "Done")
            #expect(space.progressRecord(for: last).learned == "Exploring")
            #expect(space.journal.memory == "Afternoon")
        }
        #expect(mac.plan == phone.plan)
    }

    @Test func offlineAnswersStayPairedAndPrivateSessionRemainsIsolated() throws {
        let model = Model(provider: "compatible", id: "private")
        var mac = Workspace()
        try mac.addTestPlan(TestPlans.practice)
        mac.trackChanges()
        var phone = Workspace()
        phone.trackChanges()
        try phone.merge([mac.syncSnapshot()])
        phone.resume(mac.plan.id)
        let a = mac
        let b = phone
        try mac.record(AgentReply(text: "Mac answer"), for: mac.turn(text: "Mac", model: model))
        try phone.record(AgentReply(text: "Phone answer"), for: phone.turn(text: "Phone", model: model))
        let now = Date()
        mac.journal.entries[0].date = now
        mac.journal.entries[1].date = now.addingTimeInterval(3)
        phone.journal.entries[0].date = now.addingTimeInterval(1)
        phone.journal.entries[1].date = now.addingTimeInterval(2)
        phone.library.current.digest = ConversationDigest(through: phone.entries[1].id, text: "Phone only")
        phone.draft = "Unsent"
        phone.note("Local")
        mac.choose(model, carryingHistory: false)
        try mac.record(AgentReply(text: "Separate answer"), for: mac.turn(text: "Separate", model: model))
        mac.trackChanges(from: a)
        phone.trackChanges(from: b)
        try phone.merge([mac.syncSnapshot()])
        try mac.merge([phone.syncSnapshot()])
        #expect(
            phone.entries.filter { $0.role != .note }.map(\.text) == [
                "Mac", "Mac answer", "Phone", "Phone answer",
            ])
        #expect(phone.entries.contains { $0.text == "Local" })
        #expect(phone.session.digest == nil)
        #expect(phone.draft == "Unsent")
        #expect(mac.entries.map(\.text) == ["Separate", "Separate answer"])
        phone.library.select(mac.session.id)
        #expect(phone.entries == mac.entries)
        #expect(phone.turn(text: "Next", model: model).history == mac.entries)
    }

    @Test func dailyTasksMergeByIDIncludingSkippedPlansAndManualOrder() throws {
        let today = "2026-12-14"
        var mac = Workspace()
        try mac.addTestPlan(TestPlans.practice)
        let practice = mac.plan
        try mac.addTestPlan(TestPlans.course)
        let course = mac.plan
        mac.trackChanges()
        var phone = Workspace()
        phone.trackChanges()
        try phone.merge([mac.syncSnapshot()])
        let a = mac
        let b = phone

        var morning = mac.library.schedule(for: today)
        var task = try #require(morning.tasks.first { $0.id == practice.id })
        task.startMinute = 540
        task.priority = .high
        morning.save(task)
        let extra = DailyTask(planID: practice.id, title: "More")
        morning.save(extra)
        morning.move(extra.id, to: task.id)
        mac.setSchedule(morning, for: today)
        mac.trackChanges(from: a)

        var afternoon = phone.library.schedule(for: today)
        afternoon.remove(try #require(afternoon.tasks.first { $0.id == course.id }))
        phone.setSchedule(afternoon, for: today)
        phone.trackChanges(from: b)
        try mac.merge([phone.syncSnapshot()])
        try phone.merge([mac.syncSnapshot()])
        for space in [mac, phone] {
            let schedule = space.library.schedule(for: today)
            #expect(schedule.order == .manual)
            #expect(schedule.ordered == [extra, task])
            #expect(space.library.schedule(for: "2026-12-15").tasks.count == 2)
        }
    }

    @Test func deletedPlanStaysDeletedWhenAnOfflineDeviceRejoins() throws {
        var mac = Workspace()
        try mac.addTestPlan(TestPlans.course)
        let removed = mac.plan.id
        let day = "2026-12-14"
        var schedule = mac.library.schedule(for: day)
        schedule.save(DailyTask(planID: removed, title: "Practice"))
        mac.setSchedule(schedule, for: day)
        mac.trackChanges()
        let original = mac.syncSnapshot()
        var phone = Workspace()
        phone.trackChanges()
        try phone.merge([original])
        phone.resume(removed)
        let old = mac
        mac.removePlan(removed)
        mac.trackChanges(from: old)
        let before = phone
        phone.journal.memory = "Offline change"
        try phone.record(
            AgentReply(text: "Old"), for: phone.turn(text: "Stale", model: Model(provider: "test", id: "x")))
        phone.trackChanges(from: before)
        let stale = phone.syncSnapshot()
        try phone.merge([mac.syncSnapshot()])
        try mac.merge([stale, original])
        var pad = Workspace()
        pad.trackChanges()
        try pad.merge([stale, mac.syncSnapshot(), original])
        for var workspace in [mac, phone, pad] {
            #expect(workspace.library.active.isEmpty)
            #expect(workspace.plan.isDraft)
            #expect(workspace.library.sessions.allSatisfy { $0.planID != removed })
            #expect(workspace.library.schedule(for: day).tasks.isEmpty)
            #expect(
                !String(decoding: try JSONEncoder().encode(workspace.syncSnapshot()), as: UTF8.self).contains(
                    "Stale"))
            #expect(try !workspace.merge([original, stale]))
        }
    }

    @Test func invalidOrNewerReplicaCannotPartiallyReplaceLocalData() throws {
        var mac = Workspace()
        try mac.addTestPlan(TestPlans.practice)
        mac.trackChanges()
        var phone = Workspace()
        try phone.addTestPlan(TestPlans.course)
        phone.trackChanges()
        let original = phone.plan
        let valid = mac.syncSnapshot()
        var future = valid
        future.format += 1
        var incomplete = valid
        incomplete.changes.removeAll { if case .session = $0.item { true } else { false } }
        for broken in [future, incomplete] {
            #expect(throws: (any Error).self) { try phone.merge([valid, broken]) }
            #expect(phone.library.active == [original])
        }
    }

    @Test func threeDevicesShareAFolderAndRestartWithoutRewritingUnchangedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Shared")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("unrelated".utf8).write(to: folder.appending(path: "notes.json"))
        var mac = Workspace()
        try mac.addTestPlan(TestPlans.course)
        mac.note("do not sync")
        mac.draft = "keep typing"
        mac.trackChanges()
        let location = try SyncFolder(selected: folder)
        let result = try await location.exchange(mac)
        #expect(result.wrote)
        let local = root.appending(path: "Mac/workspace.json")
        try mac.save(local)
        var phone = Workspace()
        phone.trackChanges()
        phone = try await location.exchange(phone).workspace
        phone.resume(mac.plan.id)
        let before = phone
        phone.journal.memory = "Added on iPhone"
        phone.trackChanges(from: before)
        _ = try await location.exchange(phone)
        var pad = Workspace()
        pad.trackChanges()
        pad = try await location.exchange(pad).workspace
        pad.resume(mac.plan.id)
        #expect(pad.journal.memory == "Added on iPhone")
        #expect(pad.entries.isEmpty)
        #expect(pad.draft.isEmpty)

        let restored = try JSONDecoder().decode(SyncFolder.self, from: JSONEncoder().encode(location))
        mac = try await restored.exchange(Workspace.load(local)).workspace
        #expect(mac.draft == "keep typing")
        #expect(mac.entries.first?.text == "do not sync")
        #expect(mac.journal.memory == "Added on iPhone")
        let unchanged = try await restored.exchange(mac)
        #expect(!unchanged.wrote)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.count == 4)
        #expect(try String(contentsOf: folder.appending(path: "notes.json"), encoding: .utf8) == "unrelated")
    }

    @Test func syncRejectsLinksOutsideTheSelectedFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appending(path: "Shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        var outside = Workspace()
        try outside.addTestPlan(TestPlans.course)
        outside.trackChanges()
        let external = root.appending(path: "other.json")
        try JSONEncoder().encode(outside.syncSnapshot()).write(to: external)
        let link = shared.appending(path: "Longterm-\(UUID().uuidString).json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: external)
        var local = Workspace()
        local.trackChanges()
        let folder = try SyncFolder(selected: shared)
        await #expect(throws: (any Error).self) { try await folder.exchange(local) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: shared.path).count == 1)
    }

    @MainActor @Test func chatStoreOptInPersistsAndErasingOneDeviceNeverDeletesOtherPlans() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appending(path: "Shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        let mac = ChatStore(url: root.appending(path: "Mac/workspace.json"))
        let phoneURL = root.appending(path: "iPhone/workspace.json")
        let phone = ChatStore(url: phoneURL)
        #expect(mac.syncFolder == nil)
        #expect(mac.update { try $0.addTestPlan(TestPlans.course) })
        #expect(try FileManager.default.contentsOfDirectory(atPath: shared.path).isEmpty)
        await mac.connectSync(to: shared)
        await phone.connectSync(to: shared)
        #expect(phone.library.active == mac.library.active)
        phone.resume(mac.plan.id)
        #expect(phone.update { $0.journal.memory = "Change offline" })
        let restarted = ChatStore(url: phoneURL)
        #expect(restarted.syncFolder?.name == "Shared")
        await restarted.syncNow()
        await mac.syncNow()
        #expect(mac.workspace.journal.memory == "Change offline")
        #expect(restarted.clearLocalWorkspace())
        #expect(restarted.syncFolder == nil)
        #expect(restarted.library.active.isEmpty)
        await mac.syncNow()
        #expect(mac.library.active.count == 1)
        #expect(mac.disconnectSync())
        #expect(mac.syncFolder == nil)
        #expect(mac.workspace.journal.memory == "Change offline")
    }

    @Test func simultaneousDraftsRemainSelectableAndConfirmationDoesNotDuplicateAPlan() throws {
        var mac = Workspace()
        var phone = Workspace()
        let model = Model(provider: "compatible", id: "test")
        try mac.record(AgentReply(text: "Question", diagnostic: true), for: mac.turn(text: "Music", model: model))
        try phone.record(
            AgentReply(text: "Question", diagnostic: true), for: phone.turn(text: "English", model: model))
        mac.trackChanges()
        phone.trackChanges()
        let music = mac.plan.id
        let english = phone.plan.id
        try mac.merge([phone.syncSnapshot()])
        try phone.merge([mac.syncSnapshot()])
        #expect(mac.library.drafts.map(\.title) == ["Music", "English"])
        #expect(phone.library.drafts.map(\.id) == [english, music])
        let previous = mac
        mac.resume(english)
        let brief = PlanBrief(
            goal: "English", baseline: "Level", evidence: "words", constraints: "Time", kind: .course)
        try mac.record(
            AgentReply(text: "Ready", brief: brief, proposal: TestPlans.course),
            for: mac.turn(text: "I know words", model: model))
        try mac.confirm(try #require(mac.session.proposal))
        mac.trackChanges(from: previous)
        try phone.merge([mac.syncSnapshot()])
        #expect(phone.library.drafts.map(\.id) == [music])
        #expect(phone.library.active.map(\.id) == [english])
        #expect(phone.session.proposal == nil)
        #expect(phone.plan == mac.plan)
    }

    @MainActor @Test func remoteRemovalWaitsForOpenEditorAndDoesNotDiscardOtherEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Sync")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mac = ChatStore(url: root.appending(path: "Mac/workspace.json"))
        let phone = ChatStore(url: root.appending(path: "Phone/workspace.json"))
        #expect(mac.update { try $0.addTestPlan(TestPlans.course) })
        let course = mac.plan.id
        #expect(mac.update { try $0.addTestPlan(TestPlans.practice) })
        let practice = mac.plan.id
        await mac.connectSync(to: folder)
        await phone.connectSync(to: folder)
        mac.beginLocalEdit()
        #expect(phone.update { $0.removePlan(practice) })
        await phone.syncNow()
        await mac.syncNow()
        #expect(mac.plan.id == practice)
        mac.endLocalEdit()
        await mac.syncNow()
        #expect(mac.plan.id == course)
        #expect(mac.library.active.count == 1)
    }

    @MainActor @Test func ordinaryEditsPublishAutomaticallyAndDisconnectStopsPublication() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Shared")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = ChatStore(url: root.appending(path: "Mac/workspace.json"))
        await store.connectSync(to: folder)
        #expect(store.update { try $0.addTestPlan(TestPlans.course) })
        #expect(store.update { $0.journal.memory = "Published automatically" })
        let plan = store.plan.id
        let reader = try SyncFolder(selected: folder)
        var phone = Workspace()
        phone.trackChanges()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        repeat {
            try await Task.sleep(for: .milliseconds(120))
            phone = try await reader.exchange(phone).workspace
            phone.resume(plan)
        } while phone.journal.memory.isEmpty && clock.now < deadline
        #expect(phone.journal.memory == "Published automatically")
        #expect(store.disconnectSync())
        #expect(store.update { $0.journal.memory = "Disconnected" })
        await store.syncNow()
        phone = try await reader.exchange(phone).workspace
        #expect(phone.journal.memory == "Published automatically")
    }
}
