import SwiftUI

struct ConversationView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var providers: ModelProviders
    let manage: (Provider?) -> Void
    @Environment(\.verticalSizeClass) private var heightClass
    @FocusState private var focused: Bool
    @State private var recording = false
    @State private var follow = true
    @State private var choosingModel = false

    private var model: Model? { store.selectedModel }
    private var session: PlanSession { store.workspace.session }
    private var entries: [ChatEntry] { store.workspace.entries }
    var body: some View {
        VStack(spacing: 0) {
            if !store.plan.isDraft && !(focused && heightClass == .compact) {
                PlanPosition(
                    plan: store.plan, busy: store.busy || session.proposal != nil,
                    canExplainLesson: !store.busy && !providers.busy && session.proposal == nil
                        && store.draft.isBlank,
                    explainLesson: {
                        if let text = store.plan.route?.explanationRequest { send(text) }
                    },
                    startActivity: { activity in
                        focused = false
                        guard model != nil else { return selectModel() }
                        store.startActivity(activity)
                    },
                    moveTo: { stage, lesson in
                        store.update { $0.move(to: stage, lesson: lesson) }
                    }
                )
                .padding(.horizontal, 20).padding(.top, 8)
                .frame(maxWidth: 740)
            }
            if store.plan.isDraft && entries.isEmpty && !store.busy {
                welcome
            } else {
                conversation
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .sheet(isPresented: $recording) { NoteEditor().deferSyncWhileEditing() }
        .modifier(SendPermission(store: store))
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "leaf")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Color.sprig)
                    .accessibilityHidden(true)
                Text(localized("想把什么事做下去？"))
                    .font(.title2.weight(.medium))
                Text(localized("说说想做到什么。我们会从你的实际起点，一起理出第一步。"))
                    .font(.body).lineSpacing(5)
                    .foregroundStyle(.secondary).frame(maxWidth: 320)
            }
            .padding(24).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical) { size, _ in max(size * 0.85, 310) }
        }.scrollDismissesKeyboard(.interactively)
    }

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(entries) { entry in EntryView(entry: entry) }
                    if store.replying == session.id, let outgoing = store.outgoing {
                        UserMessage(text: outgoing)
                        if !store.reply.isEmpty {
                            MarkdownReply(text: store.reply)
                        } else {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text(store.preview.isEmpty ? localized("正在思考…") : localized("正在编排章节与例子…"))
                            }.font(.subheadline).foregroundStyle(.secondary)
                        }
                        if !store.preview.isEmpty {
                            ForEach(Array(store.preview.enumerated()), id: \.offset) { index, stage in
                                Label("\(index + 1)  \(stage.title)", systemImage: "text.alignleft")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    } else if session.proposal != nil {
                        Button(localized("查看草案"), systemImage: "doc.text.magnifyingglass") {
                            store.showDetails = true
                        }
                        .buttonStyle(.glassProminent).controlSize(.large)
                    } else if store.plan.isDraft {
                        interview
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 22).padding(.vertical, 20)
                .frame(maxWidth: 740, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY < 100
            } action: { _, atBottom in
                follow = atBottom
            }
            .onChange(of: store.reply) {
                if follow { reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: store.outgoing) {
                if store.outgoing != nil || follow { reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: entries.last?.id) { reader.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: store.plan.route?.position) { reader.scrollTo("bottom", anchor: .bottom) }
            .overlay(alignment: .bottom) {
                if !follow {
                    Button(localized("回到最新回复"), systemImage: "arrow.down") {
                        withAnimation { reader.scrollTo("bottom", anchor: .bottom) }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large).padding(.bottom, 8)
                }
            }
        }
    }

    @ViewBuilder private var interview: some View {
        if let brief = session.brief {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(brief.choices, id: \.self) { choice in
                    Button(choice) { compose(choice) }
                        .buttonStyle(.glass).controlSize(.large).disabled(!store.draft.isBlank)
                }
                if brief.ready {
                    Button(localized("生成计划草案"), systemImage: "doc.text") {
                        if model != nil { store.generatePlan() } else { selectModel() }
                    }.disabled(!store.draft.isBlank)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField(
                store.plan.isDraft ? localized("说说你想做的事…") : localized("提问、记录进展，或调整方向…"),
                text: Binding(get: { store.replying == session.id ? "" : store.draft }, set: { store.draft = $0 }),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .lineLimit(1...6)
            .focused($focused)
            .disabled(store.busy)
            .padding(.horizontal, 10).padding(.top, 9)
            HStack(spacing: 8) {
                if !store.plan.isDraft {
                    Button(localized("记一笔"), systemImage: "square.and.pencil") { recording = true }
                        .labelStyle(.iconOnly).frame(width: 38, height: 42)
                        .disabled(store.busy)
                }
                modelPicker
                Spacer(minLength: 0)
                if store.replying == session.id {
                    Button(localized("停止生成"), systemImage: "stop.fill") { store.stop() }
                        .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
                } else {
                    Button(localized("发送"), systemImage: "arrow.up") { send(store.draft) }
                        .font(.body.weight(.semibold)).labelStyle(.iconOnly)
                        .buttonStyle(.glassProminent).controlSize(.large)
                        .disabled(store.draft.isBlank || providers.busy || store.busy)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .foregroundStyle(.primary)
            if model?.provider == "chatgpt" {
                Link(destination: ServiceClient.usage) {
                    HStack(spacing: 4) {
                        Text(localized("正在使用 ChatGPT 额度"))
                        Image(systemName: "arrow.up.right")
                    }.font(.caption).foregroundStyle(.secondary)
                }.padding(.leading, 10).padding(.bottom, 4)
            }
        }
        .padding(10).glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal, 14).padding(.bottom, 9).padding(.top, 6)
        .frame(maxWidth: 740).frame(maxWidth: .infinity)
    }

    private var modelPicker: some View {
        ModelPicker(choice: model, manage: manage, open: $choosingModel)
            .disabled(store.busy)
    }

    private func compose(_ text: String) {
        guard store.draft.isBlank else { return }
        store.draft = text
        focused = true
    }

    private func selectModel() {
        if providers.models.isEmpty { manage(nil) } else { choosingModel = true }
    }

    private func send(_ message: String) {
        focused = false
        guard model != nil else { return selectModel() }
        store.request(message)
    }
}

private struct UserMessage: View {
    let text: String

    var body: some View {
        Text(text).textSelection(.enabled)
            .lineSpacing(5)
            .padding(.vertical, 12).padding(.horizontal, 17)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
            .padding(.leading, 32).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct EntryView: View {
    let entry: ChatEntry

    var body: some View {
        switch entry.role {
        case .user: UserMessage(text: entry.text)
        case .assistant:
            MarkdownReply(text: entry.text)
                .contextMenu {
                    Button(localized("复制回复"), systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = entry.text
                    }
                }
        case .note: LocalNote(entry: entry)
        }
    }
}
