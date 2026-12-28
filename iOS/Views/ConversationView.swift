import SwiftUI

struct ConversationView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var providers: ModelProviders
    @Binding var choosingModel: Bool
    let manage: (Provider?) -> Void
    @Environment(\.verticalSizeClass) private var heightClass
    @FocusState private var focused: Bool
    @State private var recording = false
    @State private var follow = true

    private var model: Model? { store.selectedModel }
    private var session: PlanSession { store.workspace.session }
    private var entries: [ChatEntry] { store.workspace.entries }
    var body: some View {
        VStack(spacing: 0) {
            if !store.plan.isDraft && !(focused && heightClass == .compact) {
                PlanPosition(choosingModel: $choosingModel, dismissKeyboard: { focused = false })
                    .padding(.horizontal, 20).padding(.top, 8)
                    .frame(maxWidth: 740)
            }
            if !store.hasTranscript {
                if store.plan.isDraft {
                    welcome
                } else {
                    ScrollView {
                        PlanStarter(course: store.plan.route?.isCourse == true)
                            .padding(.top, 42).frame(maxWidth: .infinity)
                    }.scrollDismissesKeyboard(.interactively)
                }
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
            PlanWelcome(insert: compose).padding(24)
                .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
    }

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(entries) { entry in EntryView(entry: entry) }
                    if let reply = store.liveReply {
                        UserMessage(text: reply.question.text)
                        LiveReplyView(reply: reply)
                    } else if let confirmation = store.confirmation {
                        ConfirmationLabel(message: confirmation).font(Typography.interface)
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
            .followTranscript(using: reader, end: "bottom", threshold: 100, following: $follow)
            .onChange(of: store.liveReply?.question.id) {
                if store.liveReply != nil || follow { reader.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: store.workspace.lastEntry?.id) { reader.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: store.confirmation) {
                if store.confirmation != nil { reader.scrollTo("bottom", anchor: .bottom) }
            }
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
                        focused = false
                        if model != nil { store.generatePlan() } else { choosingModel = true }
                    }.disabled(!store.draft.isBlank)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField(store.composerPlaceholder, text: store.composerText, axis: .vertical)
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
                } else if model != nil {
                    Button(localized("发送"), systemImage: "arrow.up") {
                        focused = false
                        store.send()
                    }
                    .font(.body.weight(.semibold)).labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent).controlSize(.large)
                    .disabled(!store.canSend)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            if model == nil {
                Text(providers.setupHint).foregroundStyle(.secondary).font(.caption)
                    .padding(.horizontal, 10).padding(.bottom, 4)
            } else if model?.service == .codex {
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
