import SwiftUI

struct PlanWelcome: View {
    let insert: (String) -> Void
    @EnvironmentObject private var store: ChatStore

    var body: some View {
        VStack(spacing: 13) {
            #if os(macOS)
                BrandMark().padding(.bottom, 5)
            #else
                Image(systemName: "leaf").font(.system(size: 36, weight: .light))
                    .foregroundStyle(.teal).accessibilityHidden(true)
            #endif
            Text(localized("你想学什么，或做成什么？"))
                #if os(iOS)
                    .font(.title2.weight(.medium))
                #else
                    .font(Typography.welcome.weight(.medium))
                #endif
                .accessibilityAddTraits(.isHeader)
            Text(
                localized("写下目标，Longterm 会先了解你的起点，再和你定计划。") + "\n"
                    + localized("确认后，回到「今日」就能继续下一步。")
            )
            .font(Typography.message).foregroundStyle(.secondary)
            .lineSpacing(4).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 415)
            WalkthroughButton(useExample: store.draft.isBlank ? insert : nil)
            if store.draft.isBlank {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { examples }.fixedSize()
                    VStack(spacing: 6) { examples }
                }
                .padding(.top, 5)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 560)
    }

    @ViewBuilder private var examples: some View {
        ForEach(GoalExample.allCases, id: \.self) { example in
            Button {
                guard store.draft.isBlank else { return }
                insert(example.goal)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: example.symbol).foregroundStyle(example.tint)
                    Text(example.title)
                }
                .font(Typography.interface.weight(.regular))
                .padding(.horizontal, 14)
                #if os(iOS)
                    .frame(minHeight: 44)
                #else
                    .frame(minHeight: 36)
                #endif
                .background(.background.opacity(0.65), in: .capsule)
                .overlay { Capsule().strokeBorder(.primary.opacity(0.12)) }
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .help(example.goal).accessibilityHint(localized("将示例填入输入框，可编辑后发送。"))
        }
    }
}

struct PlanStarter: View {
    let course: Bool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: course ? "book" : "checklist")
                .font(.title).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(course ? localized("从一个例子开始") : localized("先试试上面这一步"))
                .font(Typography.pageTitle)
            Text(
                course
                    ? localized("点「讲解本节」看一个例子。也可以直接提问，或从「学习活动」选一次测验。")
                    : localized("在对话里说说遇到的困难，或点「记录进展」写下这次做了什么。")
            )
            .messageTypography().foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center).frame(maxWidth: 420).padding(.horizontal, 28)
    }
}

#if os(macOS)
    struct BrandMark: View {
        private static let mark = appIcon("mark")

        var body: some View {
            if let mark = Self.mark {
                Image(nsImage: mark).resizable().scaledToFit().frame(width: 48, height: 48).accessibilityHidden(
                    true)
            }
        }
    }
#endif
