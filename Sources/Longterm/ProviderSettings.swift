import SwiftUI

struct ProviderSettings: View {
    @ObservedObject var store: ChatStore
    @ViewState var provider: Provider

    var body: some View {
        SettingsPage(title: localized("模型服务商")) {
            SettingsSection(title: localized("账号")) {
                SettingRow(title: Provider.codex.name, detail: accountDetail, icon: .codex) {
                    if store.phase == .signingIn {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Button(localized("取消"), action: store.reload)
                        }
                    } else if store.codexConnected {
                        HStack(spacing: 16) {
                            Button(localized("刷新模型"), systemImage: "arrow.clockwise", action: store.refreshModels)
                                .buttonStyle(.plain)
                            Button(localized("退出登录")) { store.connectCodex(signIn: false) }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }.disabled(store.busy).fixedSize()
                    } else {
                        Button {
                            store.connectCodex(signIn: true)
                        } label: {
                            HStack(spacing: 7) {
                                Text(localized("使用 ChatGPT 登录"))
                                Image(systemName: "arrow.up.right").font(.system(size: 11))
                            }
                        }
                        .buttonStyle(.plain).disabled(store.busy).fixedSize().padding(.trailing, 9)
                    }
                }
            }
            SettingsSection(title: localized("API 密钥")) {
                SettingRow(title: localized("服务商"), detail: localized("可接入多个服务商，在输入框下方切换模型。")) {
                    SettingMenu(value: provider.name, icon: provider) {
                        ForEach(Provider.apiProviders, id: \.self) { option in
                            Button {
                                provider = option
                            } label: {
                                Label {
                                    Text(option.name)
                                } icon: {
                                    ProviderIcon(provider: option, size: 16)
                                }
                            }
                        }
                    }
                }
                Divider()
                let count = store.models.filter { $0.provider == provider.rawValue }.count
                ProviderEditor(store: store, provider: provider, count: count).id(provider)
            }
            if let error = store.error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
        }
    }

    private var accountDetail: String {
        if store.phase == .signingIn { return localized("请在浏览器中完成登录。") }
        if let warning = store.catalogWarning { return warning }
        if store.codexConnected {
            let count = store.models.filter { $0.provider == Provider.codex.rawValue }.count
            return count == 1 ? localized("已登录 · 1 个可用模型") : String(format: localized("已登录 · %d 个可用模型"), count)
        }
        return localized("在浏览器中授权，无需 API 密钥。")
    }
}

private struct ProviderEditor: View {
    @ObservedObject var store: ChatStore
    let provider: Provider
    let count: Int
    @ViewState private var key = ""
    @ViewState private var address = ""
    @ViewState private var modelIDs = ""
    @ViewState private var error: String?
    @ViewState private var removing = false

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if provider == .compatible {
                SettingRow(title: localized("服务地址"), detail: localized("填写兼容 OpenAI 的 API 基础地址。")) {
                    TextField("https://example.com/v1", text: $address)
                        .accessibilityLabel(localized("服务地址")).entryStyle()
                }
                Divider()
                SettingRow(title: localized("模型 ID"), detail: localized("多个模型 ID 用逗号分隔。")) {
                    TextField("model-1, model-2", text: $modelIDs)
                        .accessibilityLabel(localized("模型 ID")).entryStyle()
                }
                Divider()
            }
            SettingRow(title: localized("API 密钥"), detail: localized("密钥仅保存在本机钥匙串中。")) {
                SecureField(count > 0 ? localized("输入新密钥") : localized("输入 API 密钥"), text: $key)
                    .accessibilityLabel(localized("API 密钥")).entryStyle()
            }
            if let error { Text(error).foregroundStyle(.red).padding(.bottom, 12) }
            HStack(spacing: 15) {
                if store.phase == .loading {
                    ProgressView().controlSize(.small)
                } else if count > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(.green).frame(width: 6, height: 6)
                        Text(count == 1 ? localized("1 个模型") : String(format: localized("%d 个模型"), count))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if count > 0 {
                    Button(removing ? localized("确认移除密钥") : localized("移除密钥")) {
                        if removing { update() } else { removing = true }
                    }
                    .buttonStyle(.plain).foregroundStyle(.red)
                }
                if removing {
                    Button(localized("取消")) { removing = false }.keyboardShortcut(.cancelAction)
                } else {
                    Button(localized("保存"), action: update)
                        .keyboardShortcut("s").disabled(trimmedKey.isEmpty)
                }
            }
            .buttonStyle(.glass).controlSize(.large)
            .disabled(store.busy).padding(.top, 12)
        }
        .onAppear {
            guard provider == .compatible else { return }
            do {
                if let saved = try CompatibleEndpoint.load(from: store.runtime.modelsFile) {
                    address = saved.baseUrl
                    modelIDs = saved.models.map(\.id).joined(separator: ", ")
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func update() {
        do {
            if removing {
                try provider.removeKey()
                if provider == .compatible {
                    try FileManager.default.removeItem(at: store.runtime.modelsFile)
                    address = ""
                    modelIDs = ""
                }
            } else {
                let endpoint =
                    provider == .compatible
                    ? try CompatibleEndpoint(address: address, modelIDs: modelIDs) : nil
                try provider.saveKey(trimmedKey)
                try endpoint?.save(to: store.runtime.modelsFile)
            }
            key = ""
            error = nil
            removing = false
            store.reload()
        } catch { self.error = error.localizedDescription }
    }
}

extension View {
    fileprivate func entryStyle() -> some View {
        textFieldStyle(.plain).padding(.horizontal, 11).frame(minWidth: 160, maxWidth: 286, minHeight: 32)
            .overlay { RoundedRectangle(cornerRadius: 7).stroke(.quaternary).allowsHitTesting(false) }
    }
}
