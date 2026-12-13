import Combine
import Foundation

@MainActor
final class MobileStore: ObservableObject {
    @Published private(set) var workspace = MobileWorkspace()
    @Published private(set) var outgoing: String?
    @Published private(set) var reply = ""
    @Published private(set) var preview: [StagePreview] = []
    @Published var error: String?
    @Published var showDetails = false
    private let url: URL
    private var canSave = false
    private var autosave: Task<Void, Never>?
    private var sending: Task<Void, Never>?

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Longterm/workspace.json")) {
        self.url = url
        do {
            workspace = try MobileWorkspace.load(url)
            canSave = true
        } catch { self.error = error.localizedDescription }
    }

    var draft: String {
        get { workspace.draft }
        set {
            workspace.draft = newValue
            autosave?.cancel()
            autosave = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { save() }
            }
        }
    }

    var busy: Bool { outgoing != nil }
    var plan: Plan { workspace.plan }

    func save() {
        guard canSave else { return }
        do { try workspace.save(url) } catch { self.error = error.localizedDescription }
    }

    @discardableResult
    func update(_ change: (inout MobileWorkspace) throws -> Void) -> Bool {
        guard canSave else {
            error = localized("本机数据读取失败，已停止写入。")
            return false
        }
        do {
            var next = workspace
            try change(&next)
            try next.save(url)
            if next.plan.id != plan.id {
                stop()
                showDetails = false
            }
            workspace = next
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func send(_ text: String, using model: Model, providers: MobileProviders) {
        guard !busy, !text.isBlank, canSave else { return }
        let turn = workspace.turn(text: text, model: model)
        outgoing = text
        error = nil
        save()
        sending = Task {
            defer { if !Task.isCancelled { clearLiveReply() } }
            do {
                let transport = try await providers.transport(for: model, in: plan.id)
                let answer = try await AgentBridge().run(turn, transport: transport) { text, stages in
                    self.reply = text
                    self.preview = stages
                }
                try Task.checkCancellation()
                if update({ try $0.record(answer, for: turn) }), answer.proposal != nil { showDetails = true }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stop() {
        sending?.cancel()
        clearLiveReply()
    }

    private func clearLiveReply() {
        sending = nil
        outgoing = nil
        reply = ""
        preview = []
    }
}
