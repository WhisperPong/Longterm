import SwiftUI

struct ModelPicker: View {
    @ObservedObject var store: ChatStore
    private var models: [Model] { store.models }
    private var choice: Model? { store.selectedModel }
    @Binding var settings: SettingsTab?
    let choose: (Model) -> Void
    @ViewState private var open = false
    @ViewState private var query = ""
    @FocusState private var searching: Bool

    private var results: [Model] {
        models.filter {
            let provider = Provider(rawValue: $0.provider)?.name ?? $0.provider
            return query.isEmpty || "\(provider) \($0.label) \($0.id)".localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 7) {
                if let choice, let provider = Provider(rawValue: choice.provider) {
                    ProviderIcon(provider: provider, size: 16)
                } else {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 14))
                }
                Text(choice?.label ?? localized("选择模型")).font(Typography.interface).lineLimit(1).truncationMode(
                    .middle)
                Image(systemName: "chevron.down").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(minHeight: 32).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(localized("选择模型"))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                if let warning = store.catalogWarning {
                    Text(warning).font(Typography.caption).foregroundStyle(.secondary).padding(8)
                    Button(localized("刷新模型"), systemImage: "arrow.clockwise", action: refresh)
                        .buttonStyle(SidebarStyle(selected: false))
                    Divider()
                }
                if models.isEmpty {
                    Text(localized("选择服务商以添加模型")).font(Typography.caption).foregroundStyle(.secondary).padding(8)
                    if !store.codexConnected {
                        codexLogin
                        Divider()
                    }
                    ForEach(Provider.apiProviders, id: \.self) { provider in
                        Button {
                            open = false
                            settings = .providers(provider)
                        } label: {
                            HStack(spacing: 10) {
                                ProviderIcon(provider: provider, size: 17)
                                Text(provider.name)
                                Spacer()
                                Image(systemName: "plus").foregroundStyle(.secondary)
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
                        if store.codexConnected && store.catalogWarning == nil {
                            Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                                .accessibilityLabel(localized("刷新模型")).help(localized("刷新模型"))
                        }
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
                    if !store.codexConnected { codexLogin }
                    Button(localized("管理服务商…")) {
                        open = false
                        settings = .providers(nil)
                    }.buttonStyle(.plain).padding(8)
                }
            }
            .font(Typography.interface).padding(6)
            .frame(width: models.isEmpty ? 285 : 330)
            .onDisappear { query = "" }
        }
    }

    private func refresh() {
        open = false
        store.refreshModels()
    }

    private var codexLogin: some View {
        Button {
            open = false
            settings = .providers(nil)
            store.connectCodex(signIn: true)
        } label: {
            HStack(spacing: 9) {
                ProviderIcon(provider: .codex, size: 18)
                Text(Provider.codex.name)
                Spacer()
                Text(localized("登录")).foregroundStyle(.secondary)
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
