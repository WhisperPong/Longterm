import Foundation
import JavaScriptCore

struct AgentReply {
    var text = ""
    var brief: PlanBrief?
    var diagnostic: Bool?
    var answeredDiagnostic: Bool?
    var proposal: Proposal?
    var progress: ProgressUpdate?
    var digest: ConversationDigest?
}

private struct AgentEvent: Decodable {
    let request: String?
    let delta: String?
    let stages: [StagePreview]?
    let brief: PlanBrief?
    let feedback: String?
    let diagnostic: Bool?
    let answeredDiagnostic: Bool?
    let proposal: Proposal?
    let progress: ProgressUpdate?
    let digest: ConversationDigest?
    let summarizing: Bool?
    let done: Bool?
    let error: String?
}

// Keep JavaScriptCore and the ordered SSE callbacks on the same executor, off the UI thread.
@globalActor
actor AgentActor {
    static let shared = AgentActor()
}

@AgentActor
final class AgentBridge {
    typealias Transport =
        @AgentActor (_ body: Data, _ receive: @AgentActor (String) throws -> Bool) async throws -> Void
    private let context: JSContext
    private let failure = AppError(localized("模型回复不完整，请重试。"))

    init(bundle: Bundle = .appResources) throws {
        guard let context = JSContext(), let script = bundle.url(forResource: "LongtermAgent", withExtension: "js")
        else { throw AppError(localized("找不到内置的 Pi 组件。")) }
        self.context = context
        // JavaScriptCore lacks these two web primitives. Neither bridge performs I/O.
        let utf8: @convention(block) (String) -> [NSNumber] = { $0.utf8.map { NSNumber(value: $0) } }
        let resolve: @convention(block) (String, String) -> [String: String] = { target, base in
            guard let url = URL(string: target, relativeTo: URL(string: base))?.absoluteURL else { return [:] }
            return ["href": url.absoluteString, "hash": url.fragment.map { "#" + $0 } ?? "", "pathname": url.path]
        }
        context.setObject(utf8, forKeyedSubscript: "toUTF8" as NSString)
        context.setObject(resolve, forKeyedSubscript: "resolveURL" as NSString)
        context.evaluateScript(try String(contentsOf: script, encoding: .utf8), withSourceURL: script)
        guard context.exception == nil else { throw failure }
    }

    private func events(_ method: String, _ data: String) throws -> [AgentEvent] {
        context.objectForKeyedSubscript(method).call(withArguments: [data])
        guard context.exception == nil,
            let json = context.objectForKeyedSubscript("takeEvents").call(withArguments: [])?.toString()
        else { throw failure }
        return try JSONDecoder().decode([AgentEvent].self, from: Data(json.utf8))
    }

    func run(
        _ turn: AgentTurn, transport: Transport, update: @escaping @AgentActor (String, [StagePreview]) -> Void
    ) async throws -> AgentReply {
        var reply = AgentReply()
        var feedback = ""
        var preview = [StagePreview]()
        var request: String?
        var done = false
        var summarizing = false
        var refresh: Task<Void, Never>?
        var changed = false
        defer { refresh?.cancel() }

        func publish() {
            changed = false
            update(reply.text, preview)
        }

        func process(_ messages: [AgentEvent]) throws {
            for event in messages {
                if event.error == "context" {
                    throw AppError(localized("这次内容超过模型的上下文长度，请缩短输入或改用更大的模型。"))
                }
                if event.error != nil { throw failure }
                if let digest = event.digest { reply.digest = digest }
                if let progress = event.progress { reply.progress = progress }
                if let body = event.request {
                    request = body
                    summarizing = event.summarizing == true
                }
                if let delta = event.delta {
                    reply.text += delta
                    changed = true
                }
                if let stages = event.stages {
                    preview = stages
                    changed = true
                }
                if let brief = event.brief {
                    reply.brief = brief
                    reply.diagnostic = event.diagnostic
                    reply.answeredDiagnostic = event.answeredDiagnostic
                    feedback = event.feedback ?? ""
                }
                if let proposal = event.proposal {
                    guard proposal.complete else { throw failure }
                    reply.proposal = proposal
                }
                if event.done == true { done = true }
            }
            guard changed else { return }
            if done {
                publish()
            } else if refresh == nil {
                // Show the first fragment now. Each tick takes the latest complete snapshot.
                publish()
                refresh = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(50))
                        guard !Task.isCancelled, changed else { break }
                        publish()
                    }
                    refresh = nil
                }
            }
        }

        let input = String(decoding: try JSONEncoder().encode(turn), as: UTF8.self)
        try process(events("beginTurn", input))
        // Bounded tool loop, including at most one optional summary request.
        for _ in 0..<6 {
            try Task.checkCancellation()
            guard let body = request else { throw failure }
            request = nil
            do {
                try await transport(Data(body.utf8)) { data in
                    try Task.checkCancellation()
                    try process(self.events("acceptEvent", data))
                    return done || request != nil
                }
            } catch {
                try Task.checkCancellation()
                guard summarizing, !(error is CancellationError) else { throw error }
                try process(events("skipSummary", ""))
                continue
            }
            if done {
                if reply.brief != nil || reply.proposal != nil {
                    let next =
                        reply.proposal == nil
                        ? reply.brief?.question ?? ""
                        : localized("草案已准备好，你可以先查看，再决定是否采用。")
                    let message =
                        feedback.isBlank ? reply.text.trimmingCharacters(in: .whitespacesAndNewlines) : feedback
                    reply.text =
                        message.hasSuffix(next)
                        ? message
                        : [message, next].filter { !$0.isBlank }.joined(separator: "\n\n")
                }
                guard !reply.text.isBlank else { throw failure }
                return reply
            }
        }
        throw failure
    }
}
