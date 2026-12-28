import SwiftUI

struct ChatView: View {
    private static let readingWidth: CGFloat = 672

    @ObservedObject var store: ChatStore
    @Binding var settings: SettingsTab?
    @Binding var choosingModel: Bool
    @Binding var showPanel: Bool
    @FocusState private var focused: Bool
    @ViewState private var pendingModel: Model?
    @ViewState private var nearBottom = true
    @ViewState private var recording = false
    private var starting: Bool { store.plan.isDraft && !store.hasTranscript }

    var body: some View {
        VStack(spacing: 12) {
            if !store.plan.isDraft {
                PlanPosition(choosingModel: $choosingModel)
                    .disabled(pendingModel != nil)
                    .frame(maxWidth: Self.readingWidth).padding(.horizontal, 32).padding(.top, 16)
            }
            if !store.hasTranscript {
                ScrollView {
                    if starting {
                        VStack(spacing: 20) {
                            PlanWelcome { text in
                                store.draft = text
                                focused = true
                            }
                            .padding(.horizontal, 26)
                            inputSection
                        }
                        .padding(.top, 12).padding(.bottom, 20)
                        .frame(maxWidth: .infinity)
                    } else {
                        PlanStarter(course: store.plan.route?.isCourse == true)
                            .frame(maxWidth: .infinity)
                    }
                }
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.center, for: .alignment)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                transcript.id(store.current.id)
            }
            if !starting { inputSection }
        }
        .modifier(SendPermission(store: store))
        .sheet(isPresented: $recording) { NoteEditor().deferSyncWhileEditing() }
        .onChange(of: store.current.id, initial: true) {
            pendingModel = nil
            focused = !choosingModel
        }
        .onChange(of: store.replying) { previous, next in
            if previous == store.current.id && next == nil && store.current.proposal == nil && !recording {
                focused = true
            }
        }
        .onChange(of: store.pending?.session) { if store.pending == nil && !store.busy { focused = true } }
        .onChange(of: choosingModel) { if !choosingModel && pendingModel == nil { focused = true } }
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    let messages = store.messages
                    let latest = messages.last?.id
                    ForEach(messages) { message in
                        MessageRow(message: message, latest: message.id == latest).equatable()
                    }
                    if let reply = store.liveReply {
                        LiveReplyView(reply: reply)
                    } else if let confirmation = store.confirmation {
                        ConfirmationLabel(message: confirmation).font(Typography.interface)
                    } else if !showPanel {
                        if store.current.proposal != nil {
                            Button(localized("查看草案"), systemImage: "doc.text.magnifyingglass") {
                                showPanel = true
                            }.buttonStyle(.glassProminent).controlSize(.large)
                        } else if store.current.readyToDraft {
                            Button(localized("生成计划草案"), action: store.generatePlan)
                                .buttonStyle(.glassProminent).controlSize(.large).disabled(!store.canGeneratePlan)
                        }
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
            .followTranscript(using: scroll, end: "end", threshold: 48, following: $nearBottom)
            .onChange(of: store.liveReply?.question.id ?? store.workspace.lastEntry?.id, initial: true) {
                nearBottom = true
                scroll.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: store.confirmation) {
                if store.confirmation != nil { scroll.scrollTo("end", anchor: .bottom) }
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

    private var inputSection: some View {
        VStack(spacing: 14) {
            if let model = pendingModel {
                switchNotice(model)
            } else if let error = store.error {
                HStack {
                    Text(error).foregroundStyle(.red).lineLimit(4).textSelection(.enabled)
                    Spacer()
                    if let retry = store.retryAction { Button(localized("重试"), action: retry) }
                    Button(localized("关闭")) { store.error = nil }
                }
            }
            composer
        }
        .frame(maxWidth: Self.readingWidth)
        .padding(.horizontal, 32)
        .padding(.bottom, 15)
    }

    private var composer: some View {
        VStack(spacing: 9) {
            HStack(alignment: .bottom, spacing: 12) {
                TextField(store.composerPlaceholder, text: store.composerText, axis: .vertical)
                    .disabled(store.replying == store.current.id)
                    .lineLimit(2...8)
                    .messageTypography()
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { submit() }
                    .padding(.vertical, 5)
                if store.replying == store.current.id {
                    Button(action: store.stop) {
                        Image(systemName: "stop.fill")
                    }
                    .help(localized("停止生成")).accessibilityLabel(localized("停止生成"))
                } else if store.selectedModel != nil {
                    Button(action: submit) {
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
                        .labelStyle(.titleAndIcon).buttonStyle(.borderless).fixedSize()
                        .frame(minHeight: 30).help(localized("笔记只留在本机，不会发给模型。")).disabled(store.busy)
                }
                ModelPicker(store: store, settings: $settings, open: $choosingModel) { model in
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
                } else if store.selectedModel == nil {
                    Text(store.providers.setupHint)
                        .font(Typography.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                } else if !store.draft.isBlank {
                    Text("⌘ ↩").font(Typography.caption).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 5)
        }
    }

    private func submit() {
        guard store.canSubmit, pendingModel == nil else { return }
        if store.selectedModel == nil {
            choosingModel = true
        } else {
            store.send()
        }
    }

    private func switchNotice(_ model: Model) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let provider = store.providers.destination(model)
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
    @ViewState private var hovered = false

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.latest == rhs.latest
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
                    CopyButton(text: message.text, label: localized("复制回复"))
                        .font(Typography.caption).foregroundStyle(.secondary)
                        .padding(.leading, -5).opacity(latest || hovered ? 1 : 0)
                        .padding(.bottom, latest ? 0 : -14)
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
