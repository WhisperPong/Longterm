import SwiftUI

struct ConversationView: View {
    @EnvironmentObject private var store: MobileStore
    @EnvironmentObject private var providers: MobileProviders
    @Binding var settings: Bool
    @FocusState private var focused: Bool
    @State private var permission: Model?
    @State private var recording: RecordKind?
    @State private var follow = true

    private var model: Model? { providers.selected(in: store.workspace.library) }
    private var session: PlanSession { store.workspace.session }
    private var entries: [ChatEntry] { store.workspace.journal.entries }
    private var lessonStart: Int {
        guard let position = store.plan.route?.position else { return entries.count }
        return entries.lastIndex(where: { $0.position != position }).map { $0 + 1 } ?? 0
    }

    var body: some View {
        Group {
            if store.plan.isDraft && entries.isEmpty && !store.busy {
                welcome
            } else {
                conversation
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .sheet(item: $recording) { mode in RecordSheet(mode: mode) }
        .alert(
            localized("允许将内容发送给所选模型？"),
            isPresented: Binding(
                get: { permission != nil }, set: { if !$0 { permission = nil } }
            ), presenting: permission
        ) { model in
            Button(localized("取消"), role: .cancel) {}
            Button(localized("允许并发送")) {
                providers.allow(model, in: store.plan.id)
                submit(model)
            }
        } message: { model in
            Text(
                String(
                    format: localized(
                        "本次使用期间，在此计划中发送消息时，%@ 会收到输入、计划及草案、起点、记忆和最近 20 条对话。一次回答可能有多次请求。其他计划和本地笔记不会发送。可在设置中撤回许可。"
                    ), providers.destination(model)))
        }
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
                Menu {
                    Button(localized("读懂图表"), systemImage: "chart.bar") {
                        store.update { $0.openExample(Examples.course) }
                    }
                    Button(localized("光影摄影"), systemImage: "camera") {
                        store.update { $0.openExample(Examples.practice) }
                    }
                } label: {
                    Label(localized("先看离线示例"), systemImage: "book.pages")
                        .font(.subheadline).padding(.horizontal, 9).padding(.vertical, 6)
                }.buttonStyle(.glass).padding(.top, 10)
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
                    let split = lessonStart
                    ForEach(entries.prefix(split)) { entry in EntryView(entry: entry) }
                    if let route = store.plan.route {
                        CurrentStep(route: route, record: { recording = $0 }, compose: compose)
                            .disabled(store.busy || session.proposal != nil)
                            .id(route.position)
                    }
                    ForEach(entries.dropFirst(split)) { entry in EntryView(entry: entry) }
                    if let outgoing = store.outgoing {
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
                        compose(
                            brief.kind == .course
                                ? localized("请根据当前起点生成完整的章、节课程草案。")
                                : localized("请根据当前起点生成详细的实践计划草案。"))
                    }.disabled(!store.draft.isBlank)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField(
                store.plan.isDraft ? localized("说说你想做的事…") : localized("提问、记录进展，或调整方向…"),
                text: Binding(get: { store.busy ? "" : store.draft }, set: { store.draft = $0 }), axis: .vertical
            )
            .textFieldStyle(.plain)
            .lineLimit(1...6)
            .focused($focused)
            .disabled(store.busy)
            .padding(.horizontal, 10).padding(.top, 9)
            HStack(spacing: 8) {
                if !store.plan.isDraft {
                    Button(localized("记一笔"), systemImage: "square.and.pencil") { recording = .note }
                        .labelStyle(.iconOnly).frame(width: 38, height: 42)
                        .disabled(store.busy)
                }
                modelPicker
                Spacer(minLength: 0)
                if store.busy {
                    Button(localized("停止生成"), systemImage: "stop.fill") { store.stop() }
                        .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
                } else {
                    Button(localized("发送"), systemImage: "arrow.up") { send() }
                        .font(.body.weight(.semibold)).labelStyle(.iconOnly)
                        .buttonStyle(.glassProminent).controlSize(.large)
                        .disabled(store.draft.isBlank || providers.busy)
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
        Menu {
            ForEach(providers.models, id: \.self) { item in
                Button {
                    store.update { $0.choose(item) }
                } label: {
                    if model == item { Label(item.label, systemImage: "checkmark") } else { Text(item.label) }
                    Text(providers.destination(item))
                }
            }
            if !providers.models.isEmpty { Divider() }
            Button(localized("管理服务商…"), systemImage: "gearshape") { settings = true }
        } label: {
            HStack(spacing: 5) {
                Text(model?.label ?? localized("选择模型")).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }.font(.subheadline).foregroundStyle(.secondary)
                .padding(.horizontal, 9).frame(minHeight: 44).contentShape(.rect)
        }
        .disabled(store.busy)
        .accessibilityLabel(localized("选择模型"))
    }

    private func compose(_ text: String) {
        guard store.draft.isBlank else { return }
        store.draft = text
        focused = true
    }

    private func send() {
        focused = false
        guard let model else {
            settings = true
            return
        }
        guard providers.canSend(model, in: store.plan.id) else {
            permission = model
            return
        }
        submit(model)
    }

    private func submit(_ model: Model) {
        store.send(store.draft.trimmingCharacters(in: .whitespacesAndNewlines), using: model, providers: providers)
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
        case .note:
            VStack(alignment: .leading, spacing: 9) {
                Label(entry.position ?? localized("本机笔记"), systemImage: "note.text")
                    .font(.caption).foregroundStyle(.secondary)
                Text(entry.text).lineSpacing(5).textSelection(.enabled)
            }
            .padding(.leading, 15)
            .overlay(alignment: .leading) { Capsule().fill(Color.sprig.opacity(0.45)).frame(width: 3) }
        }
    }
}
