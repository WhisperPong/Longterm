import SwiftUI

struct ChatView: View {
    private static let readingWidth: CGFloat = 672

    @ObservedObject var store: ChatStore
    @Binding var settings: SettingsTab?
    @FocusState private var focused: Bool
    @ViewState private var pendingModel: Model?
    @ViewState private var nearBottom = true
    @ViewState private var recording = false

    var body: some View {
        VStack(spacing: 12) {
            if !store.plan.isDraft {
                PlanPosition(
                    plan: store.plan, busy: store.busy || store.current.proposal != nil,
                    canExplainLesson: store.canExplainLesson,
                    explainLesson: store.explainLesson, startActivity: store.startActivity, moveTo: store.moveTo
                )
                .frame(maxWidth: Self.readingWidth).padding(.horizontal, 32).padding(.top, 16)
            }
            if store.messages.isEmpty {
                welcome.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                transcript.id(store.current.id)
            }
            VStack(spacing: 14) {
                if let error = store.error {
                    HStack {
                        Text(error).foregroundStyle(.red).lineLimit(4).textSelection(.enabled)
                        Spacer()
                        Button(localized("关闭")) { store.error = nil }
                    }
                } else if let model = pendingModel {
                    switchNotice(model)
                }
                composer
            }
            .frame(maxWidth: Self.readingWidth)
            .padding(.horizontal, 32)
            .padding(.bottom, 15)
        }
        .modifier(SendPermission(store: store))
        .sheet(isPresented: $recording) { NoteEditor().deferSyncWhileEditing() }
        .onChange(of: store.current.id, initial: true) {
            pendingModel = nil
            focused = true
        }
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            BrandMark().padding(.bottom, 10)
            if store.plan.isDraft {
                Text(localized("你想长期投入什么？")).font(Typography.welcome)
                Text(localized("先聊聊你的目标和起点，再一起定下路线。"))
                    .messageTypography().foregroundStyle(.secondary)
            } else {
                let route = store.plan.outline.route
                Text(route.position ?? store.plan.name).font(Typography.pageTitle)
                Text(route.next.isEmpty ? route.goal : route.next)
                    .messageTypography().foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 540).padding(.horizontal, 28)
    }

    private var placeholder: String {
        if !store.plan.isDraft { return localized("提问、记录进展，或调整方向…") }
        return store.messages.isEmpty ? localized("说说你想做的事…") : localized("继续补充你的想法…")
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    let messages = store.messages
                    let latest = messages.last?.id
                    ForEach(messages) { message in
                        MessageRow(
                            message: message, latest: message.id == latest,
                            streaming: message.id == latest && store.replying == store.current.id
                        )
                        .equatable()
                    }
                    if let brief = store.current.brief, store.current.proposal == nil, !brief.ready,
                        !store.busy && !brief.choices.isEmpty && store.draft.isEmpty
                    {
                        AnswerChoices(choices: brief.choices) { answer in
                            store.draft = answer
                            focused = true
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: Self.readingWidth)
                .padding(.horizontal, 32).padding(.top, 32)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: TranscriptLayout.self) { geometry in
                TranscriptLayout(
                    content: geometry.contentSize, viewport: geometry.containerSize,
                    atEnd: geometry.contentSize.height - geometry.visibleRect.maxY < 48)
            } action: { old, new in
                // Reflow from opening the inspector or streaming a block isn't a user scroll.
                if nearBottom && (old.content != new.content || old.viewport != new.viewport) {
                    scroll.scrollTo("end", anchor: .bottom)
                } else {
                    nearBottom = new.atEnd
                }
            }
            .onChange(of: store.messages.last?.id, initial: true) {
                nearBottom = true
                scroll.scrollTo("end", anchor: .bottom)
            }
            .overlay(alignment: .bottom) {
                if !nearBottom {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { scroll.scrollTo("end", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down").frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                    .help(localized("回到最新回复")).accessibilityLabel(localized("回到最新回复"))
                    .padding(.bottom, 4)
                }
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 9) {
            HStack(alignment: .bottom, spacing: 12) {
                TextField(
                    placeholder,
                    text: Binding(
                        get: { store.replying == store.current.id ? "" : store.draft },
                        set: { store.draft = $0 }), axis: .vertical
                )
                .disabled(store.replying == store.current.id)
                .lineLimit(2...8)
                .messageTypography()
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { if pendingModel == nil { store.send() } }
                .padding(.vertical, 5)
                if store.replying == store.current.id {
                    Button(action: store.stop) {
                        Image(systemName: "stop.fill")
                    }
                    .help(localized("停止生成")).accessibilityLabel(localized("停止生成"))
                } else {
                    Button(action: store.send) {
                        Image(systemName: "arrow.up")
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!store.canSend || pendingModel != nil)
                    .help(localized("发送 ⌘↩")).accessibilityLabel(localized("发送"))
                }
            }
            .buttonStyle(SendButtonStyle())
            .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            HStack(spacing: 8) {
                if !store.plan.isDraft {
                    Button(localized("记一笔"), systemImage: "square.and.pencil") { recording = true }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .frame(width: 30, height: 30).help(localized("记一笔")).disabled(store.busy)
                }
                ModelPicker(store: store, settings: $settings) { model in
                    if store.shouldAskAboutHistory(model) {
                        pendingModel = model
                    } else {
                        pendingModel = nil
                        store.choose(model)
                    }
                    focused = true
                }
                .disabled(store.busy)
                Spacer()
                if let running = store.replying, running != store.current.id {
                    Button(localized("查看当前回复")) { store.select(running) }.buttonStyle(.link)
                } else if store.providers.busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("⌘ ↩").font(Typography.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 5)
        }
    }

    private func switchNotice(_ model: Model) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let provider = Provider(rawValue: model.provider)?.name ?? model.provider
            Text(String(format: localized("切换到 %@ 后，是否在下次发送时带上历史记录？已确认的计划和记忆会保留。"), provider))
            HStack {
                Button(localized("取消")) { pendingModel = nil }
                Spacer()
                Button(localized("不带历史")) {
                    store.useOnlyPlan(with: model)
                    pendingModel = nil
                }
                Button(localized("带上历史")) {
                    store.choose(model)
                    pendingModel = nil
                }
                .buttonStyle(.glassProminent)
            }
            .buttonStyle(.glass).controlSize(.large)
        }
        .padding(14).settingsGroup()
    }
}

private struct TranscriptLayout: Equatable {
    let content: CGSize
    let viewport: CGSize
    let atEnd: Bool
}

private struct SendButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .regular))
            .frame(width: 35, height: 35)
            .foregroundStyle(Color(nsColor: .textBackgroundColor))
            .background(Color.primary.opacity(enabled ? 1 : 0.3), in: Circle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

private struct MessageRow: View, Equatable {
    let message: ChatEntry
    let latest: Bool
    let streaming: Bool
    @ViewState private var hovered = false

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.latest == rhs.latest && lhs.streaming == rhs.streaming
    }

    var body: some View {
        if message.role == .note {
            LocalNote(entry: message)
        } else if message.role == .user {
            Text(message.text)
                .messageTypography()
                .foregroundStyle(Color.primary.opacity(0.92))
                .padding(.horizontal, 15).padding(.vertical, 10)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: 536, alignment: .trailing)
                .padding(.leading, 48)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .textSelection(.enabled)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty {
                    MarkdownReply(text: message.text)
                    if !streaming {
                        CopyButton(text: message.text, label: localized("复制回复"))
                            .font(Typography.caption).foregroundStyle(.secondary)
                            .padding(.leading, -5).opacity(latest || hovered ? 1 : 0)
                            .padding(.bottom, latest ? 0 : -14)
                    }
                } else if streaming {
                    ProgressView().controlSize(.small)
                }
            }
            .onHover { hovered = $0 }
        }
    }
}

private struct AnswerChoices: View {
    let choices: [String]
    let choose: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { options }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 10) { options }
        }
    }

    private var options: some View {
        ForEach(choices.indices, id: \.self) { index in
            Button {
                choose(choices[index])
            } label: {
                HStack(spacing: 8) {
                    Text(choices[index])
                    Image(systemName: "arrow.down.left").font(.caption).foregroundStyle(.secondary)
                }
                .font(Typography.interface).padding(.horizontal, 14).padding(.vertical, 9)
                .background(.primary.opacity(0.025), in: .capsule)
                .overlay { Capsule().strokeBorder(.primary.opacity(0.11)) }
                .contentShape(.capsule)
            }.buttonStyle(.plain)
        }
    }
}

struct BrandMark: View {
    private static let mark = appIcon("mark")

    var body: some View {
        if let mark = Self.mark {
            Image(nsImage: mark).resizable().scaledToFit().frame(width: 48, height: 48).accessibilityHidden(true)
        }
    }
}
