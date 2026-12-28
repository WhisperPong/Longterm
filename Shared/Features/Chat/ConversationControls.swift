import SwiftUI

extension ChatStore {
    var composerText: Binding<String> {
        let session = current.id
        // A text field can write its displayed value back when it loses focus.
        // Keep the empty, disabled field independent of the draft until record() succeeds.
        guard replying != session else { return .constant("") }
        return Binding(
            get: { self.current.id == session ? self.draft : "" },
            set: { text in
                guard self.current.id == session, self.replying != session else { return }
                self.draft = text
            })
    }

    var hasTranscript: Bool {
        liveReply != nil || confirmation != nil || current.proposal != nil || workspace.lastEntry != nil
    }

    var conversationTitle: String {
        if !plan.isDraft { return plan.name }
        if current.proposal != nil { return localized("确认草案") }
        return current.brief == nil ? localized("新建计划") : localized("了解起点")
    }

    var composerPlaceholder: String {
        if current.proposal != nil {
            return plan.isDraft ? localized("草案里有哪些地方想调整？") : localized("这次调整还有哪里想改？")
        }
        if plan.isDraft {
            return workspace.lastEntry == nil ? localized("写下你想学或想做的事…") : localized("说说你的想法，不确定也可以…")
        }
        if let route = plan.route, let last = workspace.lastEntry?.topicID,
            last != route.topicID, let title = route.currentLesson?.title ?? route.current
        {
            return String(format: localized("关于「%@」，你想先聊什么？"), title)
        }
        return localized("提问、记录进展，或调整方向…")
    }

    func scheduleBinding(for day: String) -> Binding<DailySchedule> {
        Binding(
            get: { self.library.schedule(for: day) },
            set: { schedule in self.update { $0.setSchedule(schedule, for: day) } })
    }
}

struct SendPermission: ViewModifier {
    @ObservedObject var store: ChatStore

    private var isPresented: Binding<Bool> {
        Binding {
            store.pending != nil
        } set: { visible in
            guard !visible, let item = store.pending else { return }
            // SwiftUI can dismiss the alert during a view update. Clear only that request afterwards.
            Task { @MainActor in
                if store.pending == item { store.pending = nil }
            }
        }
    }

    func body(content: Content) -> some View {
        content.alert(
            localized("允许将内容发送给所选模型？"),
            isPresented: isPresented,
            presenting: store.pending
        ) { item in
            Button(localized("取消"), role: .cancel) {}
            Button(localized("允许并发送")) { store.allow(item) }
        } message: { item in
            Text(
                String(
                    format: localized(
                        "本次使用期间，%@ 可收到本计划的输入、目标、草案、起点、记忆、相关进度和会话内容。长对话可自动生成摘要，可能产生额外用量。其他计划和私人笔记不会发送。可在设置中关闭摘要或撤回授权。"
                    ),
                    item.destination))
        }
    }
}

struct ConversationPreferences: View {
    @EnvironmentObject private var providers: ModelProviders
    @AppStorage("disableSummaries") private var disabled = false

    var body: some View {
        SettingsSection(title: localized("对话与记忆")) {
            SettingRow(
                title: localized("自动总结长对话"), detail: localized("接近模型长度上限时，用所选模型总结较早的对话，可能产生额外用量。原文始终保留在本机。")
            ) {
                Toggle(localized("自动总结长对话"), isOn: Binding(get: { !disabled }, set: { disabled = !$0 }))
                    .labelsHidden().toggleStyle(.switch)
            }
            if providers.canInfer || providers.api.connected(.openai) {
                Text(localized("使用 ChatGPT 或 OpenAI 官方 API 时，消息和当前计划的相关内容会直接发送给 OpenAI。"))
                    .font(Typography.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
            }
            if !providers.allowed.isEmpty {
                Divider()
                Button(localized("下次向第三方服务发送前重新询问")) { providers.revokePermissions() }
                    .buttonStyle(.plain).foregroundStyle(.tint).padding(.vertical, 12)
            }
        }
    }
}
