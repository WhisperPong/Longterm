import Foundation
import Testing

@testable import Longterm

extension CoreTests {
    @Test static func today() throws {
        var workspace = Workspace()
        let today = "2026-12-13"
        let tomorrow = "2026-12-14"
        let file = FileManager.default.temporaryDirectory.appending(path: "longterm-day-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try expect(workspace.library.schedule(for: today).tasks.isEmpty, "Draft on Today")
        try workspace.addTestPlan(TestPlans.course)
        let course = workspace.plan
        try workspace.addTestPlan(TestPlans.practice)
        let practice = workspace.plan
        workspace.startPlan()
        workspace.draft = "unfinished"
        let draftID = workspace.plan.id
        var schedule = workspace.library.schedule(for: today)
        try expect(schedule.ordered.map(\.planID) == [course.id, practice.id], "Missing current steps")
        var first = schedule.tasks[0]
        first.startMinute = 570
        first.priority = .high
        first.toggleCompletion(in: course)
        schedule.save(first)
        let extra = DailyTask(planID: course.id, title: "Private session", startMinute: 580)
        schedule.save(extra)
        try expect(schedule.overlaps(extra) && schedule.tracks.count == 2, "Overlapping time blocks")
        schedule.remove(schedule.tasks[1])
        schedule.move(extra.id, to: first.id)
        workspace.setSchedule(schedule, for: today)
        workspace.resume(course.id)
        workspace.move(to: 1, lesson: 2)
        workspace.startPlan()
        try expect(workspace.plan.id != draftID && workspace.draft.isEmpty, "New plan reused an occupied draft")
        workspace.resume(draftID)
        try expect(workspace.draft == "unfinished", "Returning to a draft lost its input")
        try workspace.save(file)
        workspace = try Workspace.load(file)
        let restored = workspace.library.schedule(for: today)
        try expect(restored.order == .manual && restored.tasks == [extra, first], "Lost order or removed plan")
        let newDay = workspace.library.schedule(for: tomorrow)
        try expect(newDay.tasks.count == 2 && newDay.tasks.allSatisfy { !$0.done }, "Day did not roll over")
        workspace.resume(course.id)
        try expect(first.headline(in: workspace.plan) == course.route?.position, "Completed step changed")
        try expect(
            newDay.tasks[0].headline(in: workspace.plan) == workspace.plan.route?.position, "Stale next step")
        workspace.removePlan(course.id)
        try workspace.save(file)
        let remaining = try String(contentsOf: file, encoding: .utf8)
        try expect(!remaining.contains(extra.title), "Deleted plan left a private schedule entry")
        try expect(workspace.library.schedule(for: today).tasks.isEmpty, "Skipped task reappeared")
        try expect(
            workspace.library.schedule(for: tomorrow).tasks.map(\.planID) == [practice.id], "Lost other plan")
    }

    @Test static func apiCatalog() throws {
        var api = APIProviders()
        try api.loadCatalog()
        try expect(api.models.isEmpty, "Unconfigured models selectable")
        let endpoints: [Provider: String] = [
            .openai: "https://api.openai.com/v1/responses",
            .anthropic: "https://api.anthropic.com/v1/messages",
            .google: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
            .deepseek: "https://api.deepseek.com/chat/completions",
            .openrouter: "https://openrouter.ai/api/v1/chat/completions",
            .compatible: "https://example.org/v1/chat/completions",
        ]
        for service in Provider.apiProviders where service != .compatible {
            api.keys[service] = "example-\(service.rawValue)"
        }
        api.compatible = try CompatibleAPI(
            address: "https://example.org/v1", key: "example-compatible", models: "test")
        try expect(Set(api.models).count == api.models.count, "Model identifiers collide")
        try expect(
            Set(api.models.compactMap(\.service)) == Set(Provider.apiProviders), "Missing or extra provider")
        for service in Provider.apiProviders {
            let model = api.models.first { $0.service == service }!
            let request = try api.request(for: model, body: Data("{}".utf8))
            try expect(request.url?.absoluteString == endpoints[service], "Wrong request destination")
            let bearer = request.value(forHTTPHeaderField: "Authorization")
            let apiKey = request.value(forHTTPHeaderField: "x-api-key")
            if service == .anthropic {
                try expect(apiKey == "example-anthropic" && bearer == nil, "Anthropic header")
                try expect(
                    request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01", "Messages version")
            } else {
                try expect(
                    bearer == "Bearer example-\(service.rawValue)" && apiKey == nil, "Key crossed providers")
            }
        }
        let removed = api.models.first { $0.service == .google }!
        api.keys[.google] = nil
        try expect(
            !api.models.contains(removed) && api.connected(.openai), "Removing one provider affected others")
        try mustThrow("Removed key reused") { _ = try api.request(for: removed, body: Data()) }
    }
}
