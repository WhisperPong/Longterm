import SafariServices
import SwiftUI

private struct LoginBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct ProviderSettings: View {
    @State var provider: Provider
    @EnvironmentObject private var providers: MobileProviders
    @EnvironmentObject private var store: MobileStore

    var body: some View {
        SettingsPage(title: localized("模型服务商")) {
            SettingsSection(title: localized("账号")) {
                SettingRow(title: Provider.codex.name, detail: accountDetail, icon: .codex) {
                    accountActions
                }
                .disabled(providers.busy || store.busy)
                if let error = providers.error {
                    Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                }
            }
            SettingsSection(title: localized("API 密钥")) {
                SettingRow(title: localized("服务商"), detail: localized("可接入多个服务商，在输入框下方切换模型。")) {
                    SettingMenu(value: provider.name, icon: provider) {
                        ForEach(Provider.apiProviders, id: \.self) { item in
                            Button {
                                provider = item
                            } label: {
                                Label {
                                    Text(item.name)
                                } icon: {
                                    ProviderIcon(provider: item, size: 18)
                                }
                                if providers.api.connected(item) { Text(localized("已配置")) }
                            }
                        }
                    }
                }
                Divider()
                APIEditor(provider: provider)
                    .id(provider)
                    .disabled(store.busy)
            }
        }
        .font(.callout)
        .sheet(
            item: Binding(
                get: { providers.browser },
                set: { if $0 == nil && providers.browser != nil { providers.cancelLogin() } }
            )
        ) { page in
            LoginBrowser(url: page.url).ignoresSafeArea()
        }
    }

    private var accountDetail: String {
        if providers.browser != nil { return localized("请在浏览器中完成登录。") }
        if !providers.connected { return localized("在浏览器中授权，使用你的 ChatGPT 额度。") }
        if !providers.canInfer { return localized("尚未授权使用 ChatGPT 额度") }
        return providers.catalog.count == 1
            ? localized("已登录 · 1 个可用模型")
            : String(format: localized("已登录 · %d 个可用模型"), providers.catalog.count)
    }

    @ViewBuilder private var accountActions: some View {
        if providers.busy {
            ProgressView()
        } else {
            HStack(spacing: 14) {
                if !providers.canInfer {
                    Button {
                        providers.connect()
                    } label: {
                        HStack(spacing: 7) {
                            Text(localized("使用 ChatGPT 登录"))
                            Image(systemName: "arrow.up.right").font(.caption)
                        }.frame(minHeight: 44).contentShape(.rect)
                    }
                } else {
                    Button(localized("刷新模型"), systemImage: "arrow.clockwise") {
                        Task { await providers.reloadCatalog() }
                    }.frame(minHeight: 44)
                }
                if providers.connected || providers.registration.clientID != nil {
                    Menu {
                        if providers.connected {
                            if providers.canInfer {
                                Link(localized("管理用量"), destination: ServiceClient.usage)
                            }
                            Button(localized("退出登录"), role: .destructive) {
                                Task { await providers.disconnect(forget: false) }
                            }
                        } else {
                            Button(localized("忘记此账户"), role: .destructive) {
                                Task { await providers.disconnect(forget: true) }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
                    }.accessibilityLabel(localized("更多操作"))
                }
            }.buttonStyle(.plain)
        }
    }
}

private struct APIEditor: View {
    let provider: Provider
    @EnvironmentObject private var providers: MobileProviders
    @State private var address = ""
    @State private var key = ""
    @State private var models = ""
    @State private var error: String?
    @State private var remove = false
    @FocusState private var editing: Bool

    private var connected: Bool { providers.api.connected(provider) }
    private var invalid: Bool { key.isBlank || (provider == .compatible && (address.isBlank || models.isBlank)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if provider == .compatible {
                SettingRow(title: localized("服务地址"), detail: localized("填写兼容 OpenAI 的 API 基础地址。")) {
                    TextField("https://example.com/v1", text: $address)
                        .keyboardType(.URL).apiField(localized("服务地址"))
                }
                Divider()
                SettingRow(title: localized("模型 ID"), detail: localized("多个模型 ID 用逗号分隔。")) {
                    TextField("model-1, model-2", text: $models, axis: .vertical)
                        .lineLimit(1...4).apiField(localized("模型 ID"))
                }
                Divider()
            }
            SettingRow(title: localized("API 密钥"), detail: localized("密钥仅保存在本机钥匙串中。")) {
                SecureField(connected ? localized("输入新密钥") : localized("输入 API 密钥"), text: $key)
                    .apiField(localized("API 密钥"))
            }
            if let error { Text(error).foregroundStyle(.red).font(.footnote).padding(.bottom, 10) }
            HStack(spacing: 14) {
                if connected {
                    let count = providers.models.filter { $0.provider == provider.rawValue }.count
                    HStack(spacing: 7) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text(count == 1 ? localized("1 个模型") : String(format: localized("%d 个模型"), count))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if connected {
                    Button(localized("移除密钥"), role: .destructive) { remove = true }.frame(minHeight: 44)
                }
                Button(localized("保存"), action: save)
                    .buttonStyle(.glass).controlSize(.large).disabled(invalid)
                    .keyboardShortcut("s")
            }.padding(.top, 12)
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .focused($editing)
        .onAppear {
            if provider == .compatible, let saved = providers.api.compatible {
                address = saved.base.absoluteString
                models = saved.modelIDs.joined(separator: ", ")
            }
        }
        .confirmationDialog(localized("移除此服务商和本机密钥？"), isPresented: $remove, titleVisibility: .visible) {
            Button(localized("移除"), role: .destructive) {
                do {
                    try providers.removeAPI(provider)
                    address = ""
                    models = ""
                    key = ""
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func save() {
        do {
            try providers.saveAPI(provider, address: address, key: key, models: models)
            key = ""
            error = nil
            editing = false
        } catch { self.error = error.localizedDescription }
    }
}

extension View {
    fileprivate func apiField(_ label: String) -> some View {
        accessibilityLabel(label).textFieldStyle(.plain)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: 320, minHeight: 44)
            .overlay { RoundedRectangle(cornerRadius: 11).stroke(.quaternary).allowsHitTesting(false) }
    }
}
