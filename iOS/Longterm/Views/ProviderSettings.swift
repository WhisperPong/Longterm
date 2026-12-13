import SafariServices
import SwiftUI

struct ProviderSettings: View {
    @EnvironmentObject private var providers: MobileProviders
    @EnvironmentObject private var store: MobileStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("language") private var language = AppLanguage.chinese
    @State private var erase = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(localized("语言"), selection: $language) {
                        Text("简体中文").tag(AppLanguage.chinese)
                        Text("English").tag(AppLanguage.english)
                    }
                }
                Section {
                    if providers.connected {
                        Label(
                            providers.canInfer ? localized("已连接 ChatGPT") : localized("尚未授权使用 ChatGPT 额度"),
                            systemImage: providers.canInfer
                                ? "checkmark.circle" : "person.crop.circle.badge.exclamationmark")
                        if providers.canInfer {
                            Button {
                                Task { await providers.reloadCatalog() }
                            } label: {
                                LabeledContent(
                                    localized("刷新模型"),
                                    value: String(format: localized("%d 个模型"), providers.catalog.count))
                            }
                            Link(localized("管理用量"), destination: ServiceClient.usage)
                        }
                        Button(localized("退出登录"), role: .destructive) {
                            Task { await providers.disconnect(forget: false) }
                        }
                    }
                    if !providers.canInfer {
                        Button {
                            providers.connect()
                        } label: {
                            HStack {
                                Spacer()
                                Text(localized("使用 ChatGPT 继续")).font(.body.weight(.medium))
                                Spacer()
                            }.frame(minHeight: 36).contentShape(.rect)
                        }
                        .foregroundStyle(.primary)
                    }
                    if providers.registration.clientID != nil && !providers.connected {
                        Button(localized("忘记此账户"), role: .destructive) {
                            Task { await providers.disconnect(forget: true) }
                        }
                    }
                    if providers.busy { ProgressView().frame(maxWidth: .infinity) }
                    if let error = providers.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("ChatGPT")
                } footer: {
                    Text(localized("通过浏览器连接 OpenAI。符合条件的请求会使用你的 ChatGPT 额度。未连接时也可以浏览本机计划、复述和记录。"))
                }
                .disabled(providers.busy || store.busy)
                Section {
                    NavigationLink {
                        APIEditor()
                    } label: {
                        LabeledContent(
                            localized("OpenAI 兼容"), value: providers.compatible?.base.host() ?? localized("添加"))
                    }
                } header: {
                    Text(localized("其他模型服务"))
                }.disabled(store.busy)
                Section {
                    NavigationLink(localized("数据与隐私")) { PrivacyView() }
                    if !providers.allowed.isEmpty {
                        Button(localized("下次发送前重新询问")) { providers.revokePermissions() }
                    }
                    Button(localized("清空本机计划和记录"), role: .destructive) { erase = true }
                        .disabled(store.busy)
                } footer: {
                    Text(localized("本机独立保存。不会与 Mac 或其他设备同步。"))
                }
            }
            .navigationTitle(localized("设置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("完成"), systemImage: "checkmark") { dismiss() }
                }
            }
            .confirmationDialog(
                localized("清空所有计划、对话、草稿和笔记？此操作无法撤销。"),
                isPresented: $erase, titleVisibility: .visible
            ) {
                Button(localized("清空"), role: .destructive) {
                    if store.update({ $0 = MobileWorkspace() }) {
                        providers.revokePermissions()
                        dismiss()
                    }
                }
            }
            .sheet(
                item: Binding(
                    get: { providers.browser },
                    set: { if $0 == nil && providers.browser != nil { providers.cancelLogin() } }
                )
            ) { page in
                LoginBrowser(url: page.url).ignoresSafeArea()
            }
        }
    }
}

private struct LoginBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct APIEditor: View {
    @EnvironmentObject private var providers: MobileProviders
    @Environment(\.dismiss) private var dismiss
    @State private var address = "https://api.openai.com/v1"
    @State private var key = ""
    @State private var models = ""
    @State private var error: String?
    @State private var remove = false

    var body: some View {
        Form {
            Section {
                TextField(localized("服务地址"), text: $address).keyboardType(.URL)
                SecureField(localized("API 密钥"), text: $key)
                TextField(localized("模型 ID"), text: $models, axis: .vertical)
            } footer: {
                Text(
                    localized(
                        "填写 HTTPS 基础地址和模型 ID，多个 ID 用逗号分隔。模型需支持流式 Chat Completions 和工具调用。密钥仅保存在本机钥匙串，修改时需重新输入。"))
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            if providers.compatible != nil {
                Button(localized("移除服务商"), role: .destructive) { remove = true }
            }
        }
        .navigationTitle(localized("OpenAI 兼容"))
        .onAppear {
            if let saved = providers.compatible {
                address = saved.base.absoluteString
                models = saved.modelIDs.joined(separator: ", ")
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(localized("保存")) {
                    do {
                        try providers.saveAPI(address: address, key: key, models: models)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.disabled(address.isBlank || models.isBlank || key.isBlank)
            }
        }
        .confirmationDialog(localized("移除此服务商和本机密钥？"), isPresented: $remove, titleVisibility: .visible) {
            Button(localized("移除"), role: .destructive) {
                providers.removeAPI()
                dismiss()
            }
        }
    }
}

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
