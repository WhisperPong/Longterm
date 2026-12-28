import SwiftUI

extension Color {
    static let sprig = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.43, green: 0.84, blue: 0.69, alpha: 1)
                : UIColor(red: 0.08, green: 0.40, blue: 0.33, alpha: 1)
        })
}

struct CompactGlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.sprig)
            .padding(.horizontal, 11)
            .frame(minWidth: 32, minHeight: 32)
            .glassEffect(.regular.interactive(), in: .capsule)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
    }
}

@main
struct LongtermApp: App {
    @StateObject private var store = ChatStore()
    @AppStorage("language") private var language = AppLanguage.chinese
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WorkspaceView(language: language, openToday: !store.library.isEmpty)
                .environment(\.locale, Locale(identifier: language.rawValue))
                .syncWhenActive()
                .environmentObject(store)
                .environmentObject(store.providers)
                .tint(Color.sprig)
                .preferredColorScheme(appearance == "system" ? nil : appearance == "dark" ? .dark : .light)
                .task { await store.providers.load() }
                .onChange(of: scenePhase) {
                    if scenePhase != .active { store.save() }
                }
        }
    }
}

enum MobileSettings: Equatable {
    case general
    case providers(Provider?)
}

struct WorkspaceView: View {
    let language: AppLanguage
    @EnvironmentObject private var store: ChatStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var column = NavigationSplitViewColumn.detail
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var today: Bool
    @State private var settings: MobileSettings?
    @State private var choosingModel = false
    @State private var removing: Plan?
    @State private var search = ""
    @State private var searching = false
    @FocusState private var searchFocused: Bool

    private var library: Library { store.workspace.library }
    private var compact: Bool { sizeClass == .compact }

    init(language: AppLanguage, openToday: Bool) {
        self.language = language
        _today = State(initialValue: openToday)
    }

    private var returnToChat: ((Provider) -> Void)? {
        guard !today else { return nil }
        return { provider in
            settings = nil
            column = .detail
            choosingModel = store.selectedModel?.service != provider
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $column) {
            sidebar.navigationSplitViewColumnWidth(min: 230, ideal: 268, max: 360)
        } detail: {
            NavigationStack {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        Color(.systemBackground).ignoresSafeArea()
                        if settings == nil {
                            LinearGradient(
                                colors: [.indigo.opacity(today ? 0.095 : 0.035), .teal.opacity(0.018)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ).ignoresSafeArea()
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .inspector(
            isPresented: Binding(
                get: { !today && settings == nil && store.showDetails },
                set: { store.showDetails = $0 }
            )
        ) {
            PlanDetails().id(store.plan.id)
                .inspectorColumnWidth(min: 300, ideal: 355, max: 430)
                .presentationDetents([.medium, .large])
        }
        .id(language)
        .onChange(of: today) { choosingModel = false }
        .confirmationDialog(
            store.workspace.syncIndex == nil ? localized("移除这个计划和本机记录？") : localized("从所有同步设备移除这个计划及其记录？"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { plan in
            Button(localized("移除"), role: .destructive) {
                let current = store.plan.id == plan.id
                if store.removePlan(plan.id), current { goHome() }
            }
        }
        .alert(
            localized("Longterm 提示"),
            isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
        ) {
            if let retry = store.retryAction { Button(localized("重试"), action: retry) }
            Button(localized("好"), role: .cancel) {}
        } message: {
            Text(store.error ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        if let settings {
            Group {
                switch settings {
                case .general:
                    GeneralSettings(openProviders: { showSettings(.providers(nil)) }, cleared: goHome)
                case .providers(let provider):
                    ProviderSettings(
                        provider: provider, preferred: store.preferredAPIProvider, returnToChat: returnToChat)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(localized("返回应用"), systemImage: "xmark") { self.settings = nil }
                }
            }
        } else if today {
            TimelineView(.everyMinute) { context in
                let day = DailySchedule.key(for: context.date)
                DailyBoard(
                    date: context.date, plans: library.active, drafts: library.drafts,
                    schedule: store.scheduleBinding(for: day),
                    newPlan: start(goal:)
                ) { plan, details in
                    open(plan, details: details)
                }
                .id(day)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !library.active.isEmpty {
                        Button(localized("新建计划"), systemImage: "square.and.pencil", action: start)
                    }
                    if compact || columns == .detailOnly {
                        Button(localized("设置"), systemImage: "gearshape") { showSettings(.general) }
                    }
                }
            }
        } else {
            ConversationView(choosingModel: $choosingModel) { provider in showSettings(.providers(provider)) }
                .id(store.current.id)
                .navigationTitle(store.conversationTitle)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if !store.plan.isDraft && (compact || columns == .detailOnly) {
                            Button(localized("今日"), systemImage: "sun.max", action: goHome)
                        }
                        if store.plan.isDraft && store.current.brief == nil && !library.hasHistory {
                            Button(localized("设置"), systemImage: "gearshape") { showSettings(.general) }
                        } else {
                            Button(localized("计划详情"), systemImage: "sidebar.right") {
                                store.showDetails.toggle()
                            }
                        }
                    }
                }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let settings {
                row(localized("返回应用"), "arrow.left") {
                    self.settings = nil
                    column = .detail
                }.foregroundStyle(.secondary).padding(.bottom, 10)
                row(localized("通用"), "gearshape", selected: settings == .general) {
                    showSettings(.general)
                }
                row(localized("模型服务商"), "square.stack.3d.up", selected: settings != .general) {
                    showSettings(.providers(nil))
                }
                Spacer()
            } else {
                row(localized("今日"), "sun.max", selected: today, action: goHome).keyboardShortcut("1")
                row(
                    localized("新建计划"), "plus.circle",
                    selected: !today && store.plan.isDraft && !store.current.hasPlanContent, action: start
                )
                .keyboardShortcut("n")
                if !library.isEmpty || searching {
                    planHeading.padding(.top, 12)
                    planList
                } else {
                    Spacer()
                }
                row(localized("设置"), "gearshape") { showSettings(.general) }.keyboardShortcut(",")
            }
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .navigationTitle(settings == nil ? "Longterm" : localized("设置"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var planHeading: some View {
        HStack(spacing: 8) {
            if searching {
                Image(systemName: "magnifyingglass")
                TextField(localized("搜索计划"), text: $search)
                    .focused($searchFocused).onAppear { searchFocused = true }
                Button(localized("清除搜索"), systemImage: "xmark.circle.fill", action: endSearch)
                    .labelStyle(.iconOnly)
            } else {
                Text(
                    library.active.isEmpty
                        ? localized("准备中的计划")
                        : today ? localized("计划进度") : localized("长期计划")
                ).font(.subheadline)
                Spacer()
                if !library.isEmpty {
                    Button(localized("搜索计划"), systemImage: "magnifyingglass") { searching = true }
                        .labelStyle(.iconOnly).keyboardShortcut("f")
                }
            }
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).frame(minHeight: 42).padding(.horizontal, 10)
    }

    private var planList: some View {
        let plans = library.active.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                let current = store.current
                let replyingPlanID = store.replyingPlanID
                let drafts = library.drafts(matching: search)
                if plans.isEmpty && drafts.isEmpty && !search.isEmpty {
                    Text(localized("没有匹配的计划"))
                        .foregroundStyle(.tertiary).font(.subheadline).padding(.horizontal, 10)
                }
                ForEach(plans) { plan in
                    if today && !searching {
                        PlanBranch(
                            plan: plan, last: plan.id == plans.last?.id, busy: store.busy,
                            today: { store.scheduleBinding(for: DailySchedule.key(for: Date())) },
                            open: { stage, lesson in open(plan, stage: stage, lesson: lesson) },
                            details: { open(plan, details: true) },
                            remove: { removing = plan })
                    } else {
                        Button {
                            open(plan)
                        } label: {
                            HStack(spacing: 11) {
                                PlanSymbol(plan: plan).frame(width: 20)
                                Text(plan.name).lineLimit(2)
                                if replyingPlanID == plan.id {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                        .buttonStyle(SidebarItem(selected: !today && plan.id == current.planID))
                        .contextMenu {
                            Button(localized("计划详情"), systemImage: "sidebar.right") { open(plan, details: true) }
                            removeButton(plan)
                        }
                    }
                }
                if !drafts.isEmpty {
                    if !library.active.isEmpty || searching {
                        Text(localized("准备中的计划")).font(.subheadline).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.top, plans.isEmpty ? 0 : 12).frame(minHeight: 35)
                    }
                    ForEach(drafts) { draft in
                        row(
                            draft.title, "doc.text",
                            selected: !today && current.planID == draft.id && current.hasPlanContent
                        ) {
                            open(draft.plan)
                        }.contextMenu { removeButton(draft.plan) }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func row(
        _ title: String, _ symbol: String, selected: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.body.weight(.light)).frame(width: 20)
                Text(title)
            }
        }.buttonStyle(SidebarItem(selected: selected))
    }

    private func endSearch() {
        search = ""
        searching = false
    }

    private func goHome() {
        endSearch()
        store.showDetails = false
        settings = nil
        today = true
        column = .detail
    }

    private func start() { start(goal: "") }

    private func start(goal: String) {
        guard store.startPlan(goal: goal) else { return }
        endSearch()
        today = false
        column = .detail
    }

    private func open(_ plan: Plan, stage: Int? = nil, lesson: Int = 1, details: Bool = false) {
        guard store.resume(plan.id, stage: stage, lesson: lesson) else { return }
        endSearch()
        today = false
        store.showDetails = details || (plan.isDraft && store.current.proposal != nil)
        column = .detail
    }

    private func showSettings(_ tab: MobileSettings) {
        endSearch()
        store.showDetails = false
        settings = tab
        columns = .all
        column = .detail
    }

    private func removeButton(_ plan: Plan) -> some View {
        Button(localized("移除"), systemImage: "trash", role: .destructive) { removing = plan }
    }
}

private struct SidebarItem: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10)
            .background(
                Color.primary.opacity(selected || configuration.isPressed ? 0.085 : 0),
                in: .rect(cornerRadius: 12)
            )
            .contentShape(.rect)
    }
}
