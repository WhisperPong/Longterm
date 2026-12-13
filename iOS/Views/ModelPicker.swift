import SwiftUI

struct ModelPicker: View {
    let choice: Model?
    let manage: (Provider?) -> Void
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var providers: ModelProviders
    @Binding var open: Bool
    @State private var search = ""
    @State private var pending: Model?

    var body: some View {
        Button {
            search = ""
            open = true
        } label: {
            HStack(spacing: 7) {
                if let service = choice?.service {
                    ProviderIcon(provider: service, size: 17)
                } else {
                    Image(systemName: "square.stack.3d.up")
                }
                Text(choice?.label ?? localized("选择模型")).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.subheadline).foregroundStyle(.secondary)
            .padding(.horizontal, 9).frame(minHeight: 44).contentShape(.rect)
        }
        .accessibilityLabel(localized("选择模型"))
        .accessibilityValue(choice?.label ?? "")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            NavigationStack {
                if providers.models.isEmpty {
                    addProvider
                        .navigationTitle(localized("选择模型"))
                        .navigationBarTitleDisplayMode(.inline)
                } else {
                    modelList
                        .navigationTitle(localized("选择模型"))
                        .navigationBarTitleDisplayMode(.inline)
                        .searchable(text: $search, prompt: localized("搜索模型或服务商"))
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) { RefreshModelsButton() }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(localized("管理服务商…"), systemImage: "gearshape") { configure(nil) }
                            }
                        }
                }
            }
            .task { await providers.refreshModels(ifStale: true) }
            .confirmationDialog(
                localized("切换模型服务商"),
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                presenting: pending
            ) { model in
                Button(localized("带上历史")) {
                    store.choose(model)
                    open = false
                }
                Button(localized("不带历史")) {
                    store.useOnlyPlan(with: model)
                    open = false
                }
                Button(localized("取消"), role: .cancel) {}
            } message: { model in
                Text(
                    String(
                        format: localized("切换到 %@ 后，是否在下次发送时带上历史记录？已确认的计划和记忆会保留。"),
                        providers.destination(model)))
            }
            .frame(idealWidth: 385, idealHeight: 480)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var addProvider: some View {
        List {
            Section(localized("选择服务商以添加模型")) {
                ForEach(Provider.allCases, id: \.self) { provider in
                    Button {
                        configure(provider == .codex ? nil : provider)
                    } label: {
                        HStack(spacing: 12) {
                            ProviderIcon(provider: provider, size: 20)
                            Text(provider.name)
                            Spacer()
                            Image(systemName: provider == .codex ? "arrow.up.right" : "plus")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 36).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }
        }.listStyle(.plain)
    }

    private var modelList: some View {
        let results = providers.models.filter { item in
            search.isEmpty
                || "\(item.service?.name ?? "") \(item.label) \(item.id)".localizedCaseInsensitiveContains(search)
        }
        let groups = Dictionary(grouping: results, by: \.provider)
        return List {
            ForEach(Provider.allCases, id: \.self) { service in
                if let models = groups[service.rawValue] {
                    Section {
                        ForEach(models, id: \.self) { item in
                            Button {
                                if store.shouldAskAboutHistory(item) {
                                    pending = item
                                } else {
                                    store.choose(item)
                                    open = false
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.label)
                                        if item.label != item.id {
                                            Text(item.id).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if item == choice {
                                        Image(systemName: "checkmark").foregroundStyle(Color.sprig)
                                    }
                                }
                                .frame(minHeight: 36).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item == choice ? .isSelected : [])
                        }
                    } header: {
                        HStack {
                            ProviderIcon(provider: service, size: 16)
                            Text(service.name).textCase(nil)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if groups.isEmpty { Text(localized("没有匹配的模型")).foregroundStyle(.secondary) }
        }
    }

    private func configure(_ provider: Provider?) {
        open = false
        manage(provider)
    }
}
