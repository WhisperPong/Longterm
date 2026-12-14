import SwiftUI

struct LiveReplyView: View {
    let reply: LiveReply
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reply.blocks.isEmpty {
            ReplyBlocks(blocks: reply.blocks, reveals: reduceMotion ? [:] : reply.reveals)
        } else {
            #if os(iOS)
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(reply.stages.isEmpty ? localized("正在思考…") : localized("正在编排章节与例子…"))
                }
                .font(.subheadline).foregroundStyle(.secondary)
            #else
                ProgressView().controlSize(.small)
            #endif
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
