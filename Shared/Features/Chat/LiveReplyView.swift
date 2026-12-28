import SwiftUI

struct LiveReplyView: View {
    let reply: LiveReply
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reply.blocks.isEmpty {
            ReplyBlocks(blocks: reply.blocks, reveals: reduceMotion ? [:] : reply.reveals)
        } else {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                if let stage = reply.stages.last {
                    Text(localized("正在整理草案…") + "  \(reply.stages.count). " + stage.title)
                        .lineLimit(2)
                } else {
                    Text(localized("正在思考…"))
                }
            }
            .font(Typography.interface).foregroundStyle(.secondary)
        }
        #if os(iOS)
            ForEach(Array(reply.stages.enumerated()), id: \.offset) { index, stage in
                Label("\(index + 1)  \(stage.title)", systemImage: "text.alignleft")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        #endif
    }
}

private struct TranscriptLayout: Equatable {
    let content: CGSize
    let viewport: CGSize
    let atEnd: Bool
}

extension View {
    func followTranscript(
        using reader: ScrollViewProxy, end: String, threshold: CGFloat, following: Binding<Bool>
    ) -> some View {
        onScrollGeometryChange(for: TranscriptLayout.self) { geometry in
            TranscriptLayout(
                content: geometry.contentSize, viewport: geometry.containerSize,
                atEnd: geometry.contentSize.height - geometry.visibleRect.maxY < threshold)
        } action: { old, new in
            // Growing text and window resizes change the layout without a user scroll.
            if following.wrappedValue && (old.content != new.content || old.viewport != new.viewport) {
                reader.scrollTo(end, anchor: .bottom)
            } else {
                following.wrappedValue = new.atEnd
            }
        }
    }
}
