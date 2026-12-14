import SwiftUI

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

struct CodeSnippet: View {
    let language: String
    let source: String
    var reveal: TextReveal?
    @ViewState private var wrap = true

    private var title: String {
        switch language.lowercased() {
        case "": localized("代码")
        case "js", "javascript": "JavaScript"
        case "ts", "typescript": "TypeScript"
        case "sql", "html", "json", "css", "yaml": language.uppercased()
        default: language.prefix(1).uppercased() + language.dropFirst()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(title)
                Spacer()
                Button {
                    wrap.toggle()
                } label: {
                    Image(systemName: "return")
                        .frame(width: 25, height: 24)
                        .background(.primary.opacity(wrap ? 0.055 : 0), in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(wrap ? localized("横向滚动") : localized("自动换行"))
                .accessibilityLabel(wrap ? localized("横向滚动") : localized("自动换行"))
                CopyButton(text: source, label: localized("复制代码"), showText: true)
            }
            .foregroundStyle(.secondary).font(Typography.caption)
            .padding(.leading, 13).padding(.trailing, 7).padding(.vertical, 5)
            .background(.primary.opacity(0.025))
            let code = Text(CodeHighlight.render(source, language: language))
                .streamingText(reveal)
                .font(Typography.code)
                .foregroundStyle(Color.primary.opacity(0.9)).textSelection(.enabled)
            if wrap {
                code.fixedSize(horizontal: false, vertical: true).padding(16)
            } else {
                ScrollView(.horizontal) { code.fixedSize().padding(16) }
            }
        }
        .background(.primary.opacity(0.034))
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.055)) }
    }
}

struct CopyButton: View {
    let text: String
    let label: String
    var showText = false
    @ViewState private var copied = false
    @ViewState private var hovered = false

    var body: some View {
        Button {
            #if os(iOS)
                UIPasteboard.general.string = text
                copied = true
            #else
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(text, forType: .string)
            #endif
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                if showText { Text(copied ? localized("已复制") : label) }
            }
            .padding(.horizontal, 6).frame(minWidth: 25, minHeight: 24)
            .background(.primary.opacity(hovered ? 0.07 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? localized("已复制") : label).help(label)
        .onHover { hovered = $0 }
        .task(id: copied) {
            if copied {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
    }
}

// A lightweight lexical pass for the most common teaching examples. Copy always uses the original source.
enum CodeHighlight {
    private static let tokens = try! NSRegularExpression(
        pattern: [
            #""(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'"#,
            #"(?:#|//)[^\n]*"#,
            #"\b(?:as|async|await|break|case|catch|class|const|def|else|enum|export|extension|false|for|from|func|function|guard|if|import|in|let|new|nil|not|null|private|public|return|struct|switch|throw|true|try|var|while|yield|False|None|True)\b"#,
            #"\b\d+(?:\.\d+)?\b"#,
        ].map { "(" + $0 + ")" }.joined(separator: "|"))

    static func render(_ source: String, language: String) -> AttributedString {
        let text = source.hasSuffix("\n") ? String(source.dropLast()) : source
        var result = AttributedString(text)
        guard
            ["python", "py", "swift", "js", "javascript", "ts", "typescript", "json"].contains(
                language.lowercased())
        else { return result }
        let colors: [Color] = [.teal, .secondary, .purple, .blue]
        for match in tokens.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), let span = Range(range, in: result) else { continue }
            if let kind = colors.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound }) {
                result[span].swiftUI.foregroundColor = colors[kind]
            }
        }
        return result
    }
}
