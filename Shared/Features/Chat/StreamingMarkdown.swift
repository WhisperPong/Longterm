import Foundation

// Each preview extends the same reply. The saved message is parsed once as a complete document.
struct StreamingMarkdown {
    private(set) var stable = [MarkdownBlock]()
    private var offset = 0

    mutating func render(_ text: String) -> [MarkdownBlock] {
        let source = String(decoding: text.utf8.dropFirst(offset), as: UTF8.self)
        let lastNewline = source.lastIndex(where: \.isNewline)
        var boundary = (count: 0, bytes: 0)
        let tail = MarkdownBlock.parse(source, startingAt: stable.count) { count, index in
            // Only split before a new top-level block. Blank lines can also occur inside code and lists.
            // A partial line like "2" can still turn into another item of the preceding list.
            guard let lastNewline, index < lastNewline,
                let newline = source[..<index].lastIndex(where: \.isNewline),
                source[..<newline].last?.isNewline == true
            else { return }
            let start = source.index(after: newline)
            boundary = (count, source[..<start].utf8.count)
        }
        let blocks = stable + tail
        stable.append(contentsOf: tail.prefix(boundary.count))
        offset += boundary.bytes
        return blocks
    }
}
