import SwiftUI

// Foundation keeps the inline attributes and supplies the block hierarchy, including nested lists.
struct MarkdownBlock: Identifiable {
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

    static func parse(_ source: String) -> [Self] {
        let math = source.contains(#"\["#) || source.contains("$$") || source.contains(#"\("#)
        let options = AttributedString.MarkdownParsingOptions(appliesSourcePositionAttributes: math)
        guard let document = try? AttributedString(markdown: source, options: options) else {
            return [Self(id: 0, text: AttributedString(source))]
        }
        var blocks = [Self]()
        var previousItem: Int?
        for (intent, range) in document.runs[\.presentationIntent] {
            guard let path = intent?.components, let leaf = path.first else { continue }
            var text = AttributedString(document[range])
            text.presentationIntent = nil
            if case .tableCell(let column) = leaf.kind,
                let table = path.first(where: { if case .table = $0.kind { true } else { false } })
            {
                if blocks.last?.id != table.identity {
                    guard case .table(let columns) = table.kind else { continue }
                    let alignment = columns.map { column -> TextAlignment in
                        switch column.alignment {
                        case .right: .trailing
                        case .center: .center
                        default: .leading
                        }
                    }
                    blocks.append(Self(id: table.identity, kind: .table, text: "", columns: alignment))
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
                blocks[index].rows[row][column] = text
                continue
            }

            var block = Self(id: leaf.identity, text: text)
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
            blocks.append(block)
        }
        return blocks.isEmpty ? [Self(id: 0, text: AttributedString(source))] : blocks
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
    #if os(iOS)
        @ScaledMetric private var bodySize: CGFloat = 17
    #else
        private let bodySize = Typography.messageSize
    #endif

    var body: some View {
        let blocks = MarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    if block.indent > 0 {
                        Text(block.marker ?? "")
                            .font(block.marker == "•" ? Typography.caption : Typography.message.monospacedDigit())
                            .foregroundStyle(Color.primary.opacity(0.72))
                            .fixedSize().frame(minWidth: 16, alignment: .trailing)
                    }
                    content(block)
                }
                .padding(.leading, CGFloat(max(0, block.indent - 1)) * 25)
                .padding(.leading, block.quoted ? 15 : 0)
                .padding(.vertical, block.quoted ? 6 : 0)
                .overlay(alignment: .leading) {
                    if block.quoted { Capsule().fill(.primary.opacity(0.17)).frame(width: 2) }
                }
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

    @ViewBuilder private func content(_ block: MarkdownBlock) -> some View {
        switch block.kind {
        case .paragraph:
            Text(block.text.replyStyle(size: bodySize))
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
                .font(.system(size: scaled, weight: .regular))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .rule:
            Divider()
        case .code(let language):
            CodeSnippet(language: language, source: String(block.text.characters))
        case .table:
            ReplyTable(block: block)
        case .formula:
            FormulaView(source: String(block.text.characters))
        }
    }
}

private struct ReplyTable: View {
    let block: MarkdownBlock

    var body: some View {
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
