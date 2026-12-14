import SwiftUI

// Foundation keeps the inline attributes and supplies the block hierarchy, including nested lists.
struct MarkdownBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case paragraph
        case heading(Int)
        case code(String)
        case rule, table, formula
    }

    let id: Int
    var kind = Kind.paragraph
    var text: AttributedString
    var marker: String?
    var indent = 0
    var quoted = false
    var rows: [[AttributedString]] = []
    var columns: [TextAlignment] = []

    var characterCount: Int {
        if kind == .table {
            return rows.joined().reduce(0) { $0 + $1.characters.count }
        }
        return text.characters.count
    }

    static func parse(
        _ source: String, startingAt base: Int = 0, onBlockStart: ((Int, String.Index) -> Void)? = nil
    ) -> [Self] {
        let math = source.contains(#"\["#) || source.contains("$$") || source.contains(#"\("#)
        let options = AttributedString.MarkdownParsingOptions(
            appliesSourcePositionAttributes: math || onBlockStart != nil)
        guard let document = try? AttributedString(markdown: source, options: options) else {
            return [Self(id: base, text: AttributedString(source))]
        }
        var blocks = [Self]()
        var previousItem: Int?
        var previousRoot: Int?
        var currentTable: Int?
        for (intent, range) in document.runs[\.presentationIntent] {
            guard let path = intent?.components, let leaf = path.first else { continue }
            var text = AttributedString(document[range])
            if let onBlockStart, let root = path.last, root.identity != previousRoot {
                previousRoot = root.identity
                if !blocks.isEmpty, let position = text.runs.first?.markdownSourcePosition,
                    let range = Range(position, in: source)
                {
                    onBlockStart(blocks.count, range.lowerBound)
                }
            }
            text.presentationIntent = nil
            if case .tableCell(let column) = leaf.kind,
                let table = path.first(where: { if case .table = $0.kind { true } else { false } })
            {
                if currentTable != table.identity {
                    currentTable = table.identity
                    guard case .table(let columns) = table.kind else { continue }
                    let alignment = columns.map { column -> TextAlignment in
                        switch column.alignment {
                        case .right: .trailing
                        case .center: .center
                        default: .leading
                        }
                    }
                    blocks.append(Self(id: base + blocks.count, kind: .table, text: "", columns: alignment))
                }
                let index = blocks.count - 1
                let row =
                    path.compactMap { node -> Int? in
                        if case .tableRow(let number) = node.kind { return number }
                        return nil
                    }.first ?? 0
                while blocks[index].rows.count <= row {
                    blocks[index].rows.append(Array(repeating: "", count: blocks[index].columns.count))
                }
                text.markdownSourcePosition = nil
                blocks[index].rows[row][column] = text
                continue
            }

            var block = Self(id: base + blocks.count, text: text)
            var listItem: (id: Int, ordinal: Int)?
            for component in path {
                switch component.kind {
                case .header(let level): block.kind = .heading(level)
                case .codeBlock(let language): block.kind = .code(language ?? "")
                case .thematicBreak: block.kind = .rule
                case .blockQuote: block.quoted = true
                case .listItem(let ordinal):
                    if listItem == nil { listItem = (component.identity, ordinal) }
                    block.indent += 1
                case .orderedList, .unorderedList:
                    if let listItem, previousItem != listItem.id, block.marker == nil {
                        block.marker = component.kind == .orderedList ? "\(listItem.ordinal)." : "•"
                    }
                default: break
                }
            }
            previousItem = listItem?.id
            if math && block.kind == .paragraph {
                if let formula = Formula.displaySource(text, in: source) {
                    block.kind = .formula
                    block.text = AttributedString(formula)
                } else {
                    block.text = Formula.inline(text, in: source)
                }
            }
            block.text.markdownSourcePosition = nil
            blocks.append(block)
        }
        return blocks.isEmpty ? [Self(id: base, text: AttributedString(source))] : blocks
    }
}

extension AttributedString {
    // Override Markdown's default bold face without losing italic, links or strikethrough.
    func replyStyle(size: CGFloat) -> AttributedString {
        var styled = self
        for (intent, range) in runs[\.inlinePresentationIntent] {
            guard var intent else { continue }
            let strong = intent.contains(.stronglyEmphasized)
            let code = intent.contains(.code)
            guard strong || code else { continue }
            intent.subtract([.stronglyEmphasized, .code])
            styled[range].inlinePresentationIntent = intent.isEmpty ? nil : intent
            styled[range].swiftUI.font = .system(
                size: code ? size * 0.92 : size, weight: .regular, design: code ? .monospaced : .default)
            if code {
                styled[range].swiftUI.backgroundColor = Color.secondary.opacity(0.12)
            }
        }
        return styled
    }
}

struct MarkdownReply: View {
    let text: String

    var body: some View {
        ReplyBlocks(blocks: MarkdownBlock.parse(text))
    }
}

struct ReplyBlocks: View {
    let blocks: [MarkdownBlock]
    var reveals = [Int: TextReveal]()
    #if os(iOS)
        @ScaledMetric private var bodySize: CGFloat = 17
    #else
        private let bodySize = Typography.messageSize
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                ReplyBlockRow(block: block, bodySize: bodySize, reveal: reveals[block.id])
                    .equatable()
                    .padding(.top, index == 0 ? 0 : spacing(before: block, after: blocks[index - 1]))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func spacing(before block: MarkdownBlock, after previous: MarkdownBlock) -> CGFloat {
        if block.quoted && previous.quoted { return 0 }
        if block.kind == .rule || previous.kind == .rule { return 24 }
        if case .heading = block.kind { return 26 }
        if case .heading = previous.kind { return 12 }
        if block.indent > 0 && previous.indent > 0 { return 10 }
        if block.indent > 0 { return 13 }
        return 16
    }
}

private struct ReplyBlockRow: View, Equatable {
    let block: MarkdownBlock
    let bodySize: CGFloat
    let reveal: TextReveal?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            if block.indent > 0 {
                Text(block.marker ?? "")
                    .font(block.marker == "•" ? Typography.caption : Typography.message.monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .fixedSize().frame(minWidth: 16, alignment: .trailing)
            }
            content
        }
        .padding(.leading, CGFloat(max(0, block.indent - 1)) * 25)
        .padding(.leading, block.quoted ? 15 : 0)
        .padding(.vertical, block.quoted ? 6 : 0)
        .overlay(alignment: .leading) {
            if block.quoted { Capsule().fill(.primary.opacity(0.17)).frame(width: 2) }
        }
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .paragraph:
            Text(block.text.replyStyle(size: bodySize))
                .streamingText(reveal)
                .messageTypography()
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Color.primary.opacity(block.quoted ? 0.76 : 0.92))
        case .heading(let level):
            let size: CGFloat =
                switch level {
                case 1: 18
                case 2: 16
                case 3: 15
                default: 14
                }
            let scaled = size * bodySize / Typography.messageSize
            Text(block.text.replyStyle(size: scaled))
                .streamingText(reveal)
                .font(.system(size: scaled, weight: .regular))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .rule:
            Divider()
        case .code(let language):
            CodeSnippet(language: language, source: String(block.text.characters), reveal: reveal)
        case .table:
            ReplyTable(block: block, reveal: reveal)
        case .formula:
            FormulaView(source: String(block.text.characters))
        }
    }
}

private struct ReplyTable: View {
    let block: MarkdownBlock
    let reveal: TextReveal?

    var body: some View {
        let cells = reveal?.cells(in: block.rows)
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(block.rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(block.columns.indices, id: \.self) { column in
                            let alignment = block.columns[column]
                            #if os(iOS)
                                let size: CGFloat = 15
                            #else
                                let size: CGFloat = row == 0 ? 12 : 12.5
                            #endif
                            Text(block.rows[row][column].replyStyle(size: size))
                                .streamingText(cells?[row][column])
                                .font(.system(size: size, weight: row == 0 ? .regular : .light).monospacedDigit())
                                .foregroundStyle(Color.primary.opacity(row == 0 ? 0.76 : 0.92))
                                .multilineTextAlignment(alignment)
                                .frame(
                                    maxWidth: .infinity,
                                    alignment: alignment == .trailing
                                        ? .trailing : alignment == .center ? .center : .leading
                                )
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                        }
                    }.background(Color.primary.opacity(row == 0 ? 0.04 : 0))
                    if row + 1 < block.rows.count {
                        Color.primary.opacity(0.09).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .containerRelativeFrame(.horizontal) { width, _ in max(width, CGFloat(block.columns.count) * 104) }
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)) }
        }
    }
}
