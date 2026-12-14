import Foundation
import Observation

@MainActor @Observable
final class LiveReply {
    let session: UUID
    let question: ChatEntry
    private(set) var blocks = [MarkdownBlock]()
    @ObservationIgnored private(set) var reveals = [Int: TextReveal]()
    private(set) var stages = [StagePreview]()

    init(session: UUID, text: String) {
        self.session = session
        question = ChatEntry(role: .user, text: text)
    }

    private typealias Frame = (blocks: [MarkdownBlock], stages: [StagePreview])

    func run(_ turn: AgentTurn, transport: AgentBridge.Transport) async throws -> AgentReply {
        // Only presentation snapshots can be skipped. The agent consumes every event in order.
        let (frames, output) = AsyncStream<Frame>.makeStream(bufferingPolicy: .bufferingNewest(1))
        async let answer = Self.generate(turn, transport: transport, output: output)
        for await frame in frames {
            try Task.checkCancellation()
            updateReveals(for: frame.blocks)
            blocks = frame.blocks
            if stages != frame.stages { stages = frame.stages }
        }
        return try await answer
    }

    private func updateReveals(for next: [MarkdownBlock]) {
        let now = ProcessInfo.processInfo.systemUptime
        // A preview extends the last block and can introduce new ones in the same packet.
        let tail = max(0, min(blocks.count, next.count) - 1)
        reveals = reveals.filter { id, reveal in
            id < next.count && (id >= tail || (reveal.end > now && blocks[id] == next[id]))
        }
        for block in next.dropFirst(tail) {
            reveals[block.id, default: TextReveal()].update(to: block.characterCount, at: now)
        }
    }

    @AgentActor
    private static func generate(
        _ turn: AgentTurn, transport: AgentBridge.Transport, output: AsyncStream<Frame>.Continuation
    ) async throws -> AgentReply {
        defer { output.finish() }
        var markdown = StreamingMarkdown()
        return try await AgentBridge().run(turn, transport: transport) { text, stages in
            output.yield((text.isEmpty ? [] : markdown.render(text), stages))
        }
    }
}
