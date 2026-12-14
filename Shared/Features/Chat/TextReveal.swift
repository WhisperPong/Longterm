import SwiftUI

// Only the trailing glyphs have a clock. A burst never queues up the rest of the reply.
struct TextReveal: Equatable {
    private static let duration = 0.19
    private static let maxStagger = 0.10
    private static let tailLimit = 80
    private var count = 0
    private var starts = [TimeInterval]()

    var end: TimeInterval { starts.last.map { $0 + Self.duration } ?? 0 }

    mutating func update(to length: Int, at now: TimeInterval) {
        let added = length - count
        count = length
        guard added > 0 else {
            starts.removeLast(min(-added, starts.count))
            return
        }

        let visible = min(added, Self.tailLimit)
        starts.removeAll { $0 + Self.duration <= now }
        starts.removeFirst(max(0, starts.count + visible - Self.tailLimit))
        let available = now + Self.maxStagger - max(now, starts.last ?? now)
        let step = min(0.018, available / Double(visible))
        let start = starts.last.map { max(now, $0 + step) } ?? now
        for index in 0..<visible {
            starts.append(start + Double(index) * step)
        }
    }

    // Tables share one sequence of start times, split across cells in reading order.
    func cells(in rows: [[AttributedString]]) -> [[TextReveal?]] {
        var index = starts.count - count
        return rows.map { row in
            row.map { cell in
                let length = cell.characters.count
                let lower = max(0, index)
                index += length
                guard index > lower else { return nil }
                return TextReveal(count: length, starts: Array(starts[lower..<index]))
            }
        }
    }

    func opacity(fromEnd offset: Int, at now: TimeInterval) -> Double {
        guard offset < starts.count else { return 1 }
        let elapsed = now - starts[starts.count - 1 - offset]
        let progress = min(1, max(0, elapsed / Self.duration))
        return progress * progress * (3 - 2 * progress)
    }
}

extension View {
    @ViewBuilder func streamingText(_ reveal: TextReveal?) -> some View {
        if let reveal {
            modifier(RevealingText(reveal: reveal))
        } else {
            self
        }
    }
}

private struct RevealingText: ViewModifier {
    let reveal: TextReveal
    @ViewState private var settled: TimeInterval = 0

    func body(content: Content) -> some View {
        if settled >= reveal.end {
            content
        } else {
            // Keep the transcript's layout independent of the animation clock.
            content.hidden().overlay(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
                    let now = ProcessInfo.processInfo.systemUptime
                    content.textRenderer(ReplyTextRenderer(reveal: reveal, now: now))
                        .onChange(of: now >= reveal.end, initial: true) {
                            if now >= reveal.end { settled = reveal.end }
                        }
                }
            }
            // In a selectable Mac transcript, the system otherwise bypasses TextRenderer.
            .textSelection(.disabled)
        }
    }
}

private struct ReplyTextRenderer: TextRenderer {
    let reveal: TextReveal
    let now: TimeInterval

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // Draw settled lines and run prefixes in one pass, even for long code blocks.
        var offset = 0
        for line in layout.reversed() {
            if reveal.opacity(fromEnd: offset, at: now) == 1 {
                context.draw(line)
                continue
            }
            for run in line.reversed() {
                for index in run.indices.reversed() {
                    let opacity = reveal.opacity(fromEnd: offset, at: now)
                    if opacity == 1 {
                        context.draw(run[run.startIndex...index])
                        break
                    }
                    var glyph = context
                    glyph.opacity *= opacity
                    glyph.draw(run[index])
                    offset += 1
                }
            }
        }
    }
}
