import SwiftUI

private struct PrivacyView: View {
    var body: some View {
        List {
            Section(localized("本机内容")) {
                Text(localized("默认保存在本机。开启同步后，所选文件夹中的文件包含计划、起点、对话、进度、记忆和每日安排。移除计划也会同步到其他设备。清空本机内容不会退出模型账户。"))
            }
            Section(localized("使用模型时")) {
                Text(localized("发起对话或学习活动时，所选模型可收到当前计划和草案、起点、记忆、相关进度、会话原文与摘要。自动总结可能产生额外用量。其他计划和私人笔记不会发送。"))
                Text(localized("连接 ChatGPT 会请求账户授权并读取可用模型。服务商依据各自的隐私政策处理你的请求。退出登录会清除本机令牌，忘记账户会移除注册关联。"))
                Link(
                    localized("OpenAI 隐私政策"),
                    destination: URL(string: "https://openai.com/policies/privacy-policy/")!)
            }
            Section {
                NavigationLink(localized("开源许可")) {
                    ScrollView {
                        Text(notices).font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding()
                    }.navigationTitle(localized("开源许可"))
                }
            }
        }.navigationTitle(localized("数据与隐私"))
    }

    private var notices: String {
        guard let url = Bundle.main.url(forResource: "Notices", withExtension: "txt") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

struct GeneralSettings: View {
    let openProviders: () -> Void
    let cleared: () -> Void
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var providers: ModelProviders
    @State private var erase = false

    var body: some View {
        SettingsPage(title: localized("通用")) {
            InterfacePreferences()
            ConversationPreferences()
            SyncSettings()
            SettingsSection(title: localized("模型服务商")) {
                Button(action: openProviders) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.stack.3d.up")
                        Text(localized("管理服务商…"))
                        Spacer()
                        ForEach(Provider.allCases.filter(connected), id: \.self) { provider in
                            ProviderIcon(provider: provider, size: 20)
                        }
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 50).contentShape(.rect)
                }.buttonStyle(.plain)
            }
            SettingsSection(title: localized("本机数据")) {
                NavigationLink {
                    PrivacyView()
                } label: {
                    HStack {
                        Label(localized("数据与隐私"), systemImage: "hand.raised")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                    }.frame(minHeight: 52).contentShape(.rect)
                }.buttonStyle(.plain)
                Divider()
                SettingRow(title: localized("存储位置"), detail: localized("清空本机会停止同步，其他设备和同步文件夹不受影响。")) {
                    Button(localized("清空本机计划和记录"), role: .destructive) { erase = true }
                        .disabled(store.busy).frame(minHeight: 44)
                }
            }
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text(Bundle.appName + "  " + version).font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .confirmationDialog(
            localized("清空所有计划、对话、草稿和笔记？此操作无法撤销。"),
            isPresented: $erase, titleVisibility: .visible
        ) {
            Button(localized("清空"), role: .destructive) {
                if store.clearLocalWorkspace() { cleared() }
            }
        }
    }

    private func connected(_ provider: Provider) -> Bool {
        provider == .codex ? providers.connected : providers.api.connected(provider)
    }
}
