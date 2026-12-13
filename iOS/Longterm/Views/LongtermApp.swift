import SwiftUI

typealias ViewState<Value> = SwiftUI.State<Value>

extension Color {
    static let sprig = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.43, green: 0.84, blue: 0.69, alpha: 1)
                : UIColor(red: 0.08, green: 0.40, blue: 0.33, alpha: 1)
        })
}

@main
struct LongtermApp: App {
    @StateObject private var store = MobileStore()
    @StateObject private var providers = MobileProviders()
    @AppStorage("language") private var language = AppLanguage.chinese
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WorkspaceView(language: language)
                .environment(\.locale, Locale(identifier: language.rawValue))
                .environmentObject(store)
                .environmentObject(providers)
                .tint(Color.sprig)
                .task { await providers.load() }
                .onChange(of: scenePhase) {
                    if scenePhase != .active { store.save() }
                }
        }
    }
}

struct WorkspaceView: View {
    let language: AppLanguage
    @EnvironmentObject private var store: MobileStore
    @State private var column = NavigationSplitViewColumn.detail
    @State private var settings = false
    @State private var removing: Plan?

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            List(
                selection: Binding<UUID?>(
                    get: { store.plan.id },
                    set: { id in
                        guard let id else { return }
                        store.update { $0.resume(id) }
                        column = .detail
                    }
                )
            ) {
                if let draft = store.workspace.library.plans.first(where: \.isDraft) {
                    Section {
                        NavigationLink(value: draft.id) {
                            let pending = store.workspace.library.sessions.first { $0.planID == draft.id }
                            Label(
                                pending?.title.isEmpty == false ? localized("正在构思") : localized("新建计划"),
                                systemImage: "square.and.pencil")
                        }
                        .swipeActions { removeButton(draft) }
                    }
                }
                if !store.workspace.library.active.isEmpty {
                    Section(localized("长期计划")) {
                        ForEach(store.workspace.library.active) { plan in
                            NavigationLink(value: plan.id) {
                                PlanRow(plan: plan).id(plan.route?.position)
                            }
                            .swipeActions { removeButton(plan) }
                            .contextMenu { removeButton(plan) }
                        }
                    }
                }
                Section {
                    Button {
                        settings = true
                    } label: {
                        Label(localized("设置"), systemImage: "gearshape")
                    }.foregroundStyle(.primary)
                }
            }
            .navigationTitle("Longterm")
            .toolbar {
                if !store.plan.isDraft {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(localized("新建计划"), systemImage: "plus") { start() }
                    }
                }
            }
        } detail: {
            ConversationView(settings: $settings)
                .id(store.plan.id)
                .navigationTitle(store.plan.isDraft ? localized("新建计划") : store.plan.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        if store.plan.isDraft && store.workspace.session.brief == nil {
                            Button(localized("设置"), systemImage: "gearshape") { settings = true }
                        } else {
                            Button(localized("计划详情"), systemImage: "list.bullet") { store.showDetails.toggle() }
                        }
                    }
                }
                .inspector(isPresented: $store.showDetails) {
                    PlanDetails()
                        .inspectorColumnWidth(min: 300, ideal: 355, max: 430)
                        .presentationDetents([.medium, .large])
                }
        }
        .navigationSplitViewStyle(.balanced)
        .id(language.rawValue)
        .sheet(isPresented: $settings) { ProviderSettings() }
        .confirmationDialog(
            localized("移除这个计划和本机记录？"),
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing
        ) { plan in
            Button(localized("移除"), role: .destructive) {
                store.update { $0.removePlan(plan.id) }
            }
        }
        .alert(
            localized("Longterm 提示"),
            isPresented: Binding(
                get: { store.error != nil }, set: { if !$0 { store.error = nil } }
            )
        ) {
            Button(localized("好"), role: .cancel) {}
        } message: {
            Text(store.error ?? "")
        }
    }

    private func start() {
        store.update { $0.startPlan() }
        column = .detail
    }

    private func removeButton(_ plan: Plan) -> some View {
        Button(localized("移除"), systemImage: "trash", role: .destructive) { removing = plan }
    }
}

private struct PlanRow: View {
    let plan: Plan

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 5) {
                Text(plan.name).lineLimit(2)
                if let position = plan.route?.position {
                    Text(position).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 5)
        } icon: {
            Image(systemName: plan.route?.isCourse == true ? "book" : "pencil.and.outline")
        }
    }
}
