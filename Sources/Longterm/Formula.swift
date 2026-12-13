import SwiftUI

// A deliberately small set of math notation for explanations. Leave unsupported TeX intact.
enum Formula {
    struct Term {
        let text: AttributedString
        var denominator: AttributedString?
    }

    static func displaySource(_ text: AttributedString, in source: String) -> String? {
        guard let first = text.runs.first?.markdownSourcePosition,
            let last = text.runs.last?.markdownSourcePosition,
            let start = Range(first, in: source), let end = Range(last, in: source)
        else { return nil }
        let raw = source[start.lowerBound..<end.upperBound]
        guard raw.count > 4,
            (raw.hasPrefix(#"\["#) && raw.hasSuffix(#"\]"#))
                || (raw.hasPrefix("$$") && raw.hasSuffix("$$"))
        else { return nil }
        return raw.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func inline(_ text: AttributedString, in source: String) -> AttributedString {
        var result = AttributedString()
        for run in text.runs {
            var rest = text[run.range]
            if let position = run.markdownSourcePosition, let range = Range(position, in: source),
                run.inlinePresentationIntent?.contains(.code) != true, run.link == nil
            {
                for match in source[range].matches(of: /\\\((.+?)\\\)/) {
                    // Markdown has already unescaped the parentheses.
                    guard let span = rest.range(of: "(\(match.1))"), let expression = line(match.1, size: 14.5)
                    else { continue }
                    result += rest[..<span.lowerBound]
                    result += expression
                    rest = rest[span.upperBound...]
                }
            }
            result += rest
        }
        return result
    }

    static func terms(_ source: String) -> [Term]? {
        var rest = source[...]
        var terms: [Term] = []
        while let fraction = rest.range(of: #"\frac"#) {
            if rest.startIndex != fraction.lowerBound {
                guard let prefix = line(rest[..<fraction.lowerBound], size: 16) else { return nil }
                terms.append(Term(text: prefix))
            }
            rest = rest[fraction.upperBound...]
            guard let top = rest.takeGroup(), let bottom = rest.takeGroup(),
                let numerator = line(top, size: 15.5), let denominator = line(bottom, size: 15.5)
            else { return nil }
            terms.append(Term(text: numerator, denominator: denominator))
        }
        if !rest.isEmpty {
            guard let text = line(rest, size: 16) else { return nil }
            terms.append(Term(text: text))
        }
        return terms
    }

    private static let symbols = [
        "sum": "∑", "prod": "∏", "int": "∫", "infty": "∞", "cdot": "·", "times": "×", "pm": "±",
        "leq": "≤", "geq": "≥", "neq": "≠", "approx": "≈", "to": "→", "rightarrow": "→", "in": "∈",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "theta": "θ", "lambda": "λ", "mu": "μ",
        "pi": "π", "sigma": "σ", "tau": "τ", "phi": "φ", "omega": "ω", "Delta": "Δ", "nabla": "∇",
        "log": "log", "exp": "exp", "ln": "ln", "sin": "sin", "cos": "cos", "max": "max", "min": "min",
    ]

    private static func line(_ source: Substring, size: CGFloat, offset: CGFloat = 0) -> AttributedString? {
        var result = AttributedString()
        var rest = source
        while let next = rest.popFirst() {
            if next == "^" || next == "_" {
                guard size > 8, let script = rest.first == "{" ? rest.takeGroup() : rest.takeSymbol(),
                    let label = line(
                        script, size: max(8, size * 0.72), offset: offset + size * (next == "^" ? 0.38 : -0.21))
                else { return nil }
                result += label
                continue
            }
            var character = String(next)
            if next == "\\" {
                let key = rest.prefix(while: \.isLetter)
                guard let symbol = symbols[String(key)] else { return nil }
                rest.removeFirst(key.count)
                character = symbol
            } else if "{}$&".contains(next) {
                return nil
            }
            var span = AttributedString(character)
            span.swiftUI.font = .system(size: size, design: .serif)
            span.swiftUI.baselineOffset = offset
            result += span
        }
        return result
    }
}

extension Substring {
    fileprivate mutating func takeGroup() -> Substring? {
        guard popFirst() == "{" else { return nil }
        var depth = 1
        for i in indices {
            if self[i] == "{" { depth += 1 }
            if self[i] == "}" { depth -= 1 }
            if depth == 0 {
                let value = self[..<i]
                self = self[index(after: i)...]
                return value
            }
        }
        return nil
    }

    fileprivate mutating func takeSymbol() -> Substring? {
        guard !isEmpty else { return nil }
        let value = first == "\\" ? prefix(1 + dropFirst().prefix(while: \.isLetter).count) : prefix(1)
        removeFirst(value.count)
        return value
    }
}

struct FormulaView: View {
    let source: String

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                if let terms = Formula.terms(source) {
                    ForEach(terms.indices, id: \.self) { i in
                        let term = terms[i]
                        if let denominator = term.denominator {
                            Grid(verticalSpacing: 5) {
                                Text(term.text)
                                Color.primary.frame(height: 1).gridCellUnsizedAxes(.horizontal)
                                Text(denominator)
                            }
                        } else {
                            Text(term.text)
                        }
                    }
                } else {
                    Text(verbatim: source).font(Typography.code)
                }
            }
            .fixedSize().padding(.horizontal, 12).padding(.vertical, 10)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(source)
    }
}
