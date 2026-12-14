import Foundation
import SwiftUI
import Testing

@testable import Longterm

@AgentActor
struct StreamingTests {
    @Test func streamingDoesNotNeedTheMainThread() async throws {
        var workspace = Workspace()
        try workspace.addTestPlan(TestPlans.course)
        let turn = workspace.turn(text: "讲解", model: Model(provider: "chatgpt", id: "test"))
        let result = try await AgentBridge().run(turn) { _, receive in
            #expect(pthread_main_np() == 0)
            _ = try receive(json(["type": "response.output_text.delta", "delta": "你好"]))
            _ = try receive(json(["type": "response.completed", "response": ["output": []]]))
        } update: { _, _ in
            #expect(pthread_main_np() == 0)
        }
        #expect(result.text == "你好")
    }

    @Test func aBurstShowsTheFirstDeltaAndTheCompleteReplyWithoutReplayingEveryToken() async throws {
        var workspace = Workspace()
        try workspace.addTestPlan(TestPlans.course)
        let turn = workspace.turn(text: "讲解", model: Model(provider: "chatgpt", id: "test"))
        let first = try json(["type": "response.output_text.delta", "delta": "起点"])
        let piece = try json(["type": "response.output_text.delta", "delta": " → 学习"])
        let finished = try json(["type": "response.completed", "response": ["output": []]])
        var shown = [String]()
        let answer = try await AgentBridge().run(turn) { _, receive in
            _ = try receive(first)
            #expect(shown == ["起点"])
            for _ in 0..<320 { _ = try receive(piece) }
            _ = try receive(finished)
        } update: { text, _ in
            shown.append(text)
        }
        #expect(shown.count < 32)
        #expect(shown.last == answer.text)
        #expect(answer.text == "起点" + String(repeating: " → 学习", count: 320))
    }
}

@Test func streamingMarkdownKeepsFencesListsAndTablesTogether() throws {
    let heading = "## 例子\n\n"
    let code = "```swift\nlet a = 1\n\nlet b = 2\n"
    let list = "1. 第一项\n\n2. 第二项\n\n"
    let table = "|甲|乙|\n|--|--|\n|一|二|\n"
    var parser = StreamingMarkdown()
    let first = parser.render(heading + code)
    #expect(first.map(\.kind) == [.heading(2), .code("swift")])
    #expect(parser.stable.map(\.kind) == [.heading(2)])
    let source = heading + code + "```\n\n" + list + table
    let blocks = parser.render(source)
    #expect(blocks.map(\.kind) == [.heading(2), .code("swift"), .paragraph, .paragraph, .table])
    #expect(blocks.compactMap(\.marker) == ["1.", "2."])
    #expect(parser.stable.count == 4)
    let next = parser.render(source + "|三|四|\n\n小结")
    #expect(next[4].rows.count == 3)
    #expect(String(next[4].rows[2][0].characters) == "三")
    #expect(String(next[1].text.characters) == "let a = 1\n\nlet b = 2\n")
    #expect(Set(next.map(\.id)).count == next.count)
}

@Test func partialMarkdownMatchesTheSameTextParsedAsAWhole() throws {
    let source = #"""
        ## 观察 🧑‍💻

        用 **两次** 计算比较 \(x_i\) 和 \(y^2\)。

        1. 预测

        2. 计算
           - 子项

        > 解释

        ```swift
        let a = 1

        let b = 2
        ```

        | 名称 | 总数 |
        |:---|---:|
        | 一 | 1 |

        \[
        \frac{x}{2}
        \]

        结束。
        """#
    var parser = StreamingMarkdown()
    for end in Array(source.indices.dropFirst()) + [source.endIndex] {
        let text = String(source[..<end])
        let preview = parser.render(text)
        let expected = MarkdownBlock.parse(text)
        try #require(preview == expected, "Different preview at \(text.suffix(24))")
    }
}

@Test @MainActor func liveReplyCatchesUpWithTheLastFragmentBeforeFinishing() async throws {
    var workspace = Workspace()
    try workspace.addTestPlan(TestPlans.course)
    let turn = workspace.turn(text: "讲解", model: Model(provider: "chatgpt", id: "test"))
    let live = LiveReply(session: workspace.session.id, text: turn.prompt.text)
    let answer = try await live.run(turn) { _, receive in
        for text in ["## 例子", "\n\n", "正文和", "**结论**"] {
            _ = try receive(json(["type": "response.output_text.delta", "delta": text]))
        }
        _ = try receive(json(["type": "response.completed", "response": ["output": []]]))
    }
    #expect(answer.text == "## 例子\n\n正文和**结论**")
    #expect(live.blocks == MarkdownBlock.parse(answer.text))
    #expect(live.stages.isEmpty)
}

@Test @MainActor func aPausedStreamShowsPendingTextAndStopsWithoutFinishing() async throws {
    var workspace = Workspace()
    try workspace.addTestPlan(TestPlans.course)
    let turn = workspace.turn(text: "讲解", model: Model(provider: "chatgpt", id: "test"))
    let live = LiveReply(session: workspace.session.id, text: turn.prompt.text)
    let generation = Task {
        try await live.run(turn) { _, receive in
            for text in ["第一段", "\n\n第二段"] {
                _ = try receive(json(["type": "response.output_text.delta", "delta": text]))
            }
            try await Task.sleep(for: .seconds(5))
        }
    }
    let deadline = ContinuousClock.now + .seconds(2)
    while live.blocks.count < 2 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    generation.cancel()
    do {
        _ = try await generation.value
        Issue.record("A cancelled preview must not produce a completed turn")
    } catch is CancellationError {}
    #expect(live.blocks.map { String($0.text.characters) } == ["第一段", "第二段"])
}

@Test func newLettersFadeInBetweenPacketsWithoutRestartingEarlierOnes() {
    var reveal = TextReveal()
    reveal.update(to: 6, at: 1)
    let first = reveal.opacity(fromEnd: 5, at: 1.04)
    #expect(first > 0 && first < 1)
    #expect(first > reveal.opacity(fromEnd: 0, at: 1.04))
    let previous = reveal.opacity(fromEnd: 1, at: 1.05)
    reveal.update(to: 11, at: 1.05)
    #expect(reveal.opacity(fromEnd: 6, at: 1.05) == previous)
    #expect(reveal.opacity(fromEnd: 6, at: 1.07) > previous)
    #expect(reveal.opacity(fromEnd: 0, at: 1.05) == 0)
    #expect(reveal.opacity(fromEnd: 0, at: 1.4) == 1)
}

@Test func aLongBurstOrMarkdownCorrectionNeverBuildsUpAPlaybackQueue() {
    var reveal = TextReveal()
    reveal.update(to: 24, at: 1)
    reveal.update(to: 20, at: 1.04)
    #expect(reveal.opacity(fromEnd: 0, at: 1.5) == 1)
    reveal.update(to: 21, at: 2)
    #expect(reveal.opacity(fromEnd: 1, at: 2) == 1)
    for count in 22...250 { reveal.update(to: count, at: 2.01) }
    reveal.update(to: 10_000, at: 2.02)
    #expect(reveal.opacity(fromEnd: 500, at: 2.02) == 1)
    #expect(reveal.end < 2.35)
    #expect(reveal.opacity(fromEnd: 0, at: 2.35) == 1)
}

@Test func cellsRevealOnlyNewContentsInReadingOrder() throws {
    var reveal = TextReveal()
    reveal.update(to: 2, at: 1)
    reveal.update(to: 6, at: 2)
    let cells = reveal.cells(in: [["甲", "乙"], ["中文", "🌱问"], ["", ""]])
    #expect(cells[0] == [nil, nil])
    #expect(cells[2] == [nil, nil])
    let first = try #require(cells[1][0])
    let last = try #require(cells[1][1])
    #expect(first.opacity(fromEnd: 0, at: 2.05) > last.opacity(fromEnd: 0, at: 2.05))
}

@Test @MainActor func streamingLettersKeepTheFinalLineBreaksAndSpacing() throws {
    let text = """
        ## 观察一下

        1. 这是一段 **跨行** 的例子，包含 emoji 🌱 和 `SwiftUI`。
        2. 确认说明和表格都能对齐。

        | 输入 | 输出 |
        |--|--|
        | 甲乙 | 123 |
        """
    let blocks = MarkdownBlock.parse(text)
    var reveals = [Int: TextReveal]()
    for block in blocks {
        reveals[block.id, default: TextReveal()].update(
            to: block.characterCount, at: ProcessInfo.processInfo.systemUptime)
    }
    func height(_ timings: [Int: TextReveal]) throws -> Int {
        let reply = ReplyBlocks(blocks: blocks, reveals: timings).frame(width: 220)
        return try #require(ImageRenderer(content: reply).cgImage).height
    }
    let streamed = try height(reveals)
    let final = try height([:])
    #expect(streamed == final)
}
