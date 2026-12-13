import SwiftUI

private struct PrivacyView: View {
    var body: some View {
        List {
            Section(localized("本机内容")) {
                Text(localized("计划、起点、对话、记忆和笔记保存在应用内。可以单独移除计划，或在设置里清空内容。清空内容不会退出模型账户。"))
            }
            Section(localized("使用模型时")) {
                Text(localized("经你同意，所选服务商会收到本次消息、当前计划及草案、计划记忆和最近 20 条对话。一次回答可能需要多次模型请求。仅保存在本机的笔记和其他计划不会随消息发出。"))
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
    @EnvironmentObject private var store: MobileStore
    @EnvironmentObject private var providers: MobileProviders
    @State private var erase = false

    var body: some View {
        SettingsPage(title: localized("通用")) {
            InterfacePreferences()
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
                if !providers.allowed.isEmpty {
                    Button(localized("下次发送前重新询问")) { providers.revokePermissions() }
                        .frame(minHeight: 52)
                    Divider()
                }
                SettingRow(title: localized("存储位置"), detail: localized("本机独立保存。不会与 Mac 或其他设备同步。")) {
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
                if store.update({ $0 = MobileWorkspace() }) {
                    providers.revokePermissions()
                    cleared()
                }
            }
        }
    }

    private func connected(_ provider: Provider) -> Bool {
        provider == .codex ? providers.connected : providers.api.connected(provider)
    }
}
