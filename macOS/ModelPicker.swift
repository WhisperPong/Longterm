import SwiftUI

struct ModelPicker: View {
    @ObservedObject var store: ChatStore
    private var models: [Model] { store.providers.models }
    private var choice: Model? { store.selectedModel }
    @Binding var settings: SettingsTab?
    @Binding var open: Bool
    let choose: (Model) -> Void
    @ViewState private var query = ""
    @FocusState private var searching: Bool

    private var results: [Model] {
        models.filter {
            let provider = Provider(rawValue: $0.provider)?.name ?? $0.provider
            return query.isEmpty || "\(provider) \($0.label) \($0.id)".localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        Group {
            if let choice {
                Button {
                    open = true
                } label: {
                    HStack(spacing: 7) {
                        if let provider = choice.service { ProviderIcon(provider: provider, size: 16) }
                        Text(choice.label).font(Typography.interface).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 32).contentShape(.rect)
                }
                .buttonStyle(.plain).help(localized("选择模型"))
            } else {
                Button(store.providers.setupTitle, systemImage: models.isEmpty ? "link" : "chevron.down") {
                    open = true
                }
                .buttonStyle(.glassProminent).controlSize(.large).fixedSize()
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                if let warning = store.providers.error {
                    Text(warning).font(Typography.caption).foregroundStyle(.secondary).padding(8)
                    if models.isEmpty {
                        Button(localized("刷新模型"), systemImage: "arrow.clockwise") {
                            Task { await store.providers.refreshModels() }
                        }.buttonStyle(SidebarStyle(selected: false))
                    }
                    Divider()
                }
                if models.isEmpty {
                    if store.providers.canInfer {
                        Button(localized("检查 ChatGPT 设置"), systemImage: "person.crop.circle") {
                            open = false
                            settings = .providers(nil)
                        }.buttonStyle(SidebarStyle(selected: false))
                    } else {
                        codexLogin
                    }
                    Divider()
                    Text(localized("使用 API 密钥")).font(Typography.caption).foregroundStyle(.secondary).padding(8)
                    ForEach(Provider.apiProviders, id: \.self) { provider in
                        Button {
                            open = false
                            settings = .providers(provider)
                        } label: {
                            HStack(spacing: 10) {
                                ProviderIcon(provider: provider, size: 17)
                                Text(provider.name)
                                Spacer()
                                if store.providers.api.connected(provider) {
                                    Text(localized("检查设置")).font(Typography.caption).foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: "plus").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(SidebarStyle(selected: false))
                    }
                } else {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(localized("搜索模型或服务商"), text: $query)
                            .textFieldStyle(.plain)
                            .focused($searching).onAppear { searching = true }
                            .onSubmit { if let first = results.first { select(first) } }
                        RefreshModelsButton().buttonStyle(.plain).foregroundStyle(.secondary)
                    }.padding(9)
                    Divider()
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            let grouped = Dictionary(grouping: results, by: \.provider)
                            ForEach(grouped.keys.sorted(), id: \.self) { name in
                                HStack {
                                    if let provider = Provider(rawValue: name) {
                                        ProviderIcon(provider: provider, size: 14)
                                    }
                                    Text(Provider(rawValue: name)?.name ?? name)
                                        .font(Typography.caption).foregroundStyle(.secondary)
                                }.padding(9)
                                ForEach(grouped[name] ?? [], id: \.self) { model in
                                    Button {
                                        select(model)
                                    } label: {
                                        HStack {
                                            Text(model.label).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            if model == choice { Image(systemName: "checkmark") }
                                        }
                                    }
                                    .buttonStyle(SidebarStyle(selected: model == choice))
                                    .help(model.id)
                                }
                            }
                            if grouped.isEmpty { Text(localized("没有匹配的模型")).foregroundStyle(.secondary).padding() }
                        }
                    }.frame(height: 255)
                    Divider()
                    if !store.providers.canInfer { codexLogin }
                    Button(localized("管理服务商…")) {
                        open = false
                        settings = .providers(nil)
                    }.buttonStyle(.plain).padding(8)
                }
            }
            .font(Typography.interface).padding(6)
            .frame(width: models.isEmpty ? 285 : 330)
            .task { await store.providers.refreshModels(ifStale: true) }
            .onDisappear { query = "" }
        }
    }

    private var codexLogin: some View {
        Button {
            open = false
            settings = .providers(nil)
            store.providers.connect()
        } label: {
            HStack(spacing: 9) {
                ProviderIcon(provider: .codex, size: 18)
                Text(localized("使用 ChatGPT 登录"))
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(SidebarStyle(selected: false))
        .help(localized("使用 ChatGPT 登录"))
    }

    private func select(_ model: Model) {
        open = false
        choose(model)
    }
}
