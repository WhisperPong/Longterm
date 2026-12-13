import SwiftUI

extension ChatStore {
    func scheduleBinding(for day: String) -> Binding<DailySchedule> {
        Binding(
            get: { self.library.schedule(for: day) },
            set: { schedule in self.update { $0.setSchedule(schedule, for: day) } })
    }
}

struct SendPermission: ViewModifier {
    @ObservedObject var store: ChatStore

    func body(content: Content) -> some View {
        content.alert(
            localized("允许将内容发送给所选模型？"),
            isPresented: Binding(get: { store.pending != nil }, set: { if !$0 { store.pending = nil } }),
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
                    store.providers.destination(item.model)))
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
            if !providers.allowed.isEmpty {
                Divider()
                Button(localized("下次发送前重新询问")) { providers.revokePermissions() }
                    .buttonStyle(.plain).foregroundStyle(.tint).padding(.vertical, 12)
            }
        }
    }
}
