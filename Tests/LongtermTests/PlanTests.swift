import Foundation
import SwiftUI
import Testing

@testable import Longterm

@Test func startingPointNeedsAnAnswerAndNoOpenQuestions() {
    var brief = PlanBrief(goal: "A report", baseline: "Can summarize", constraints: "Weekly", kind: .course)
    #expect(!brief.ready)
    brief.evidence = "I made a pivot table"
    brief.question = "What part was difficult?"
    #expect(!brief.ready)
    brief.question = ""
    #expect(brief.ready)
    brief.constraints = " \n"
    #expect(!brief.ready)
}

@Test func legacyOutlineRemainsAvailableForReview() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let legacy = #"""
        {"name":"Writing","route":{"goal":"A short story","stage":2,"stages":["Outline","Write"],"next":"A scene"}}
        """#
    let proposal = try JSONDecoder().decode(Proposal.self, from: Data(legacy.utf8))
    #expect(proposal.route.current == "Write")
    #expect(proposal.canSave)
    #expect(!proposal.complete)

    var library = Library()
    library.confirm(proposal)
    library.startPlan()
    library.current.proposal = proposal
    library.current.draft = "My next question"
    try library.save(to: dir)
    let restored = try Library.load(from: dir)
    #expect(restored.active.first?.outline == proposal)
    #expect(restored.current.proposal == nil)
    #expect(restored.current.brief == PlanBrief(goal: proposal.route.goal))
    #expect(restored.current.previousProposal == proposal)
    #expect(restored.current.draft == "My next question")
}

@Test func detailedRouteKeepsEditsAcrossRestarts() throws {
    let brief = PlanBrief(
        goal: "Write", baseline: "Can outline", evidence: "I outlined a story", constraints: "Flexible")
    let stage = PlanStage(
        title: "Write", outcome: "Opening scene", steps: ["Name a place", "Describe the scene"],
        checkpoint: "Read it back", pace: "One day")
    var route = Route(
        goal: brief.goal, stages: [PlanStage(title: "Explore"), stage], next: "Explore", brief: brief)
    route.move(to: 2)
    #expect(route.next == "Name a place")
    var proposal = Proposal(name: "Writing", route: route)
    #expect(!proposal.complete)
    proposal.route.stages[0] = stage
    proposal.route.stages[0].title = "Explore"
    #expect(proposal.complete)
    var library = Library()
    library.current.brief = brief
    library.current.proposal = proposal
    library.current.proposal?.route.stages[0].checkpoint = "A new checkpoint"
    let data = try JSONEncoder().encode(library)
    var restored = try JSONDecoder().decode(Library.self, from: data)
    #expect(restored.current.proposal == library.current.proposal)
    #expect(restored.current.brief == brief)
    restored.current.revisitStart()
    #expect(restored.current.previousProposal == library.current.proposal)
    #expect(restored.current.proposal == nil)
    #expect(restored.current.brief == brief)
}

@Test func markdownRepliesKeepInlineAndBlockStructure() throws {
    let source = """
        ## 判断依据

        用 **样本量** 解释差异。

        1. 观察
           - 找分母
        2. 验证

        > 用自己的话描述。

        | 名称 | 总数 | 备注 |
        | --- | ---: | --- |
        | A | | 已知 |
        | B | 10 | 待核对 |

        ---
        ```swift
        let count = 10
        ```
        """
    let blocks = MarkdownBlock.parse(source)
    try #require(
        blocks.map(\.kind) == [
            .heading(2), .paragraph, .paragraph, .paragraph, .paragraph,
            .paragraph, .table, .rule, .code("swift"),
        ])
    #expect(String(blocks[0].text.characters) == "判断依据")
    #expect(blocks[1].text.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
    #expect(blocks.compactMap(\.marker) == ["1.", "•", "2."])
    #expect(blocks[3].indent == 2)
    #expect(blocks[5].quoted)
    #expect(blocks[6].columns == [.leading, .trailing, .leading])
    #expect(
        blocks[6].rows.map { $0.map { String($0.characters) } } == [
            ["名称", "总数", "备注"], ["A", "", "已知"], ["B", "10", "待核对"],
        ])
    #expect(String(blocks[8].text.characters) == "let count = 10\n")
    #expect(Set(blocks.map(\.id)).count == blocks.count)
}

@Test @MainActor func replySpacingDistinguishesLinesItemsAndParagraphs() throws {
    func height(_ text: String) throws -> Int {
        let reply = MarkdownReply(text: text).lineSpacing(Typography.detailSpacing).frame(width: 300)
        let renderer = ImageRenderer(content: reply)
        renderer.scale = 2
        return try #require(renderer.cgImage).height
    }

    let lines = try height("第一行  \n第二行")
    let items = try height("- 第一行\n- 第二行")
    let paragraphs = try height("第一行\n\n第二行")
    #expect(lines < items)
    #expect(items < paragraphs)
    let headingBefore = try height("### 主题\n\n说明")
    let headingAfter = try height("说明\n\n### 主题")
    #expect(headingBefore < headingAfter)
}

@Test func markdownEmphasisKeepsLinksAndOtherInlineStyles() throws {
    let source = "**[阅读原文](https://example.org)** 与 ***例子***"
    let block = try #require(MarkdownBlock.parse(source).first)
    let text = block.text.replyStyle(size: Typography.messageSize)
    #expect(String(text.characters) == "阅读原文 与 例子")
    #expect(text.runs.first?.link?.absoluteString == "https://example.org")
    let emphasis = Font.system(size: Typography.messageSize, weight: .regular, design: .default)
    #expect(text.runs.first?.swiftUI.font == emphasis)
    #expect(!text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    #expect(text.runs.contains { $0.inlinePresentationIntent == .emphasized })
}

@Test func codeHighlightPreservesSourceAndIndentation() {
    let source = "def hello():\n    return \"你好\" # 记录 3 次\n"
    let code = CodeHighlight.render(source, language: "Python")
    #expect(String(code.characters) == String(source.dropLast()))
    #expect(code.runs.contains { $0.swiftUI.foregroundColor != nil })
    let plain = CodeHighlight.render(source, language: "text")
    #expect(String(plain.characters) == String(code.characters))
    #expect(plain.runs.count == 1)
}

@Test func formulasPreserveScriptsFractionsAndCode() throws {
    let source = #"""
        分数 \(x_i\) 与 \(y^2\)。

        \[
        P_i=\frac{e^{z_i/T}}{\sum_j e^{z_j/T}}
        \]

        $$a^2+b^2=c^2$$

        ```text
        \[x_i\]
        ```
        """#
    let blocks = MarkdownBlock.parse(source)
    try #require(blocks.map(\.kind) == [.paragraph, .formula, .formula, .code("text")])
    #expect(String(blocks[0].text.characters) == "分数 xi 与 y2。")
    #expect(blocks[0].text.runs.contains { ($0.swiftUI.baselineOffset ?? 0) < 0 })
    let terms = try #require(Formula.terms(String(blocks[1].text.characters)))
    try #require(terms.count == 2)
    let denominator = try #require(terms.last?.denominator)
    #expect(String(terms[1].text.characters) == "ezi/T")
    #expect(String(denominator.characters) == "∑j ezj/T")
    #expect(String(blocks[3].text.characters).contains(#"\[x_i\]"#))
    #expect(Formula.terms(#"\frac{1}{"#) == nil)
    #expect(Formula.terms(#"\begin{matrix}a&b\end{matrix}"#) == nil)
    let nested = try #require(MarkdownBlock.parse(#"值 \(x_{i_1}\)"#).first)
    #expect(String(nested.text.characters) == "值 xi1")
}

@Test func removingLessonsPreservesTheSelectedTopic() {
    var route = Route(
        stages: [
            PlanStage(title: "A", lessons: [Lesson(title: "A1")]),
            PlanStage(
                title: "B",
                lessons: [Lesson(title: "B1"), Lesson(title: "B2"), Lesson(title: "B3", objective: "Third")]),
        ], stage: 2, next: "Second", lesson: 2)
    route.removeLesson(at: 0, from: 2)
    #expect(route.currentLesson?.title == "B2")
    #expect(route.next == "Second")
    route.removeStage(at: 0)
    #expect(route.stage == 1)
    #expect(route.currentLesson?.title == "B2")
    route.removeLesson(at: 0, from: 1)
    #expect(route.currentLesson?.title == "B3")
    #expect(route.next == "Third")
    route.removeLesson(at: 0, from: 1)
    #expect(route.currentLesson == nil)
    #expect(!Proposal(name: "B", route: route).complete)
}

@Test @MainActor func deletedEditorCannotChangeItsNeighbor() {
    var values = ["First", "Second"]
    let fields = Binding(get: { values }, set: { values = $0 })
    let first = fields.row(at: 0, value: values[0], count: values.count)
    let second = fields.row(at: 1, value: values[1], count: values.count)
    first.wrappedValue = "Editing"
    #expect(values.first == "Editing")
    values.removeFirst()
    #expect(second.wrappedValue == "Second")
    first.wrappedValue = "Delayed change"
    #expect(values == ["Second"])
}
