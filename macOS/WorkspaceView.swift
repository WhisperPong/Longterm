import SwiftUI

enum Page: Equatable {
    case today, plan
    case editor(Proposal)
}

enum SettingsTab: Equatable {
    case general
    case providers(Provider?)
}

struct WorkspaceView: View {
    @ObservedObject var store: ChatStore
    @Binding var page: Page
    @Binding var settings: SettingsTab?
    @ViewState private var columns = NavigationSplitViewVisibility.all
    @ViewState private var showPlanPanel = false
    @ViewState private var choosingModel = false

    private var panelSession: UUID? {
        guard settings == nil, page == .plan else { return nil }
        let chat = store.current
        return chat.brief != nil || chat.proposal != nil || store.plan.route != nil ? chat.id : nil
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar(store: store, page: $page, settings: $settings)
                .navigationSplitViewColumnWidth(min: 205, ideal: 246, max: 330)
        } detail: {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    Color(nsColor: .textBackgroundColor).ignoresSafeArea()
                    if settings == nil {
                        LinearGradient(
                            colors: [.indigo.opacity(page == .today ? 0.095 : 0.035), .teal.opacity(0.018)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ).ignoresSafeArea()
                    }
                }
                .toolbar {
                    if settings == nil && page == .plan {
                        ToolbarItem(placement: .navigation) {
                            Text(store.conversationTitle).font(Typography.section).lineLimit(1).padding(
                                .leading, 12)
                        }
                        .sharedBackgroundVisibility(.hidden)
                        ToolbarSpacer(.flexible, placement: .primaryAction)
                        ToolbarItemGroup(placement: .primaryAction) {
                            let sessions = store.library.currentPlanSessions
                            if sessions.count > 1 {
                                Menu {
                                    ForEach(sessions) { session in
                                        Button(session.title.isEmpty ? localized("未命名记录") : session.title) {
                                            store.select(session.id)
                                        }
                                    }
                                } label: {
                                    Label(localized("过往记录"), systemImage: "clock.arrow.circlepath")
                                }
                            }
                            if !store.plan.isDraft {
                                Button {
                                    page = .editor(store.plan.editableOutline)
                                } label: {
                                    Label(localized("计划详情"), systemImage: "slider.horizontal.3")
                                        .labelStyle(.titleAndIcon)
                                        .padding(.horizontal, 5)
                                }
                                .help(localized("计划详情"))
                            }
                            if panelSession != nil {
                                Button {
                                    showPlanPanel.toggle()
                                } label: {
                                    Label(panelTitle, systemImage: "sidebar.right")
                                }
                                .help(showPlanPanel ? localized("收起侧栏") : panelTitle)
                            }
                        }
                    }
                }
        }
        .inspector(isPresented: $showPlanPanel) {
            if let panelSession {
                PlanInspector(store: store, open: $showPlanPanel)
                    .id(panelSession)
                    .inspectorColumnWidth(min: 300, ideal: 350, max: 510)
            }
        }
        .onChange(of: panelSession, initial: true) {
            showPlanPanel = panelSession != nil && store.current.proposal != nil
        }
        .onChange(of: store.generatingPlan) {
            if store.generatingPlan, let panelSession, store.replying == panelSession { showPlanPanel = true }
        }
        .onChange(of: store.current.proposal != nil) {
            if panelSession != nil { showPlanPanel = store.current.proposal != nil }
        }
        .onChange(of: settings) { if settings != nil { columns = .all } }
        .onChange(of: page) { choosingModel = false }
        .alert(
            localized("Longterm 提示"),
            isPresented: Binding(
                get: { page == .today && settings == nil && store.localError != nil },
                set: { if !$0 { store.error = nil } })
        ) {
            Button(localized("好"), role: .cancel) {}
        } message: {
            Text(store.localError ?? "")
        }
    }

    private var panelTitle: String {
        if store.current.proposal != nil { return localized("查看草案") }
        if store.plan.isDraft { return localized("了解起点") }
        return store.plan.route?.isCourse == true ? localized("课程目录") : localized("计划侧栏")
    }

    private var returnToChat: ((Provider) -> Void)? {
        guard page == .plan else { return nil }
        return { provider in
            settings = nil
            choosingModel = store.selectedModel?.service != provider
        }
    }

    @ViewBuilder private var content: some View {
        switch settings {
        case .general: GeneralSettings(directory: store.url.deletingLastPathComponent())
        case .providers(let provider):
            ProviderSettings(provider: provider, preferred: store.preferredAPIProvider, returnToChat: returnToChat)
        case nil:
            switch page {
            case .today: TodayView(store: store, page: $page)
            case .plan:
                ChatView(
                    store: store, settings: $settings, choosingModel: $choosingModel, showPanel: $showPlanPanel)
            case .editor(let draft): PlanEditor(store: store, proposal: draft, page: $page)
            }
        }
    }
}

private struct Sidebar: View {
    @ObservedObject var store: ChatStore
    @Binding var page: Page
    @Binding var settings: SettingsTab?
    @ViewState private var search = ""
    @ViewState private var searching = false
    @ViewState private var removing: Plan?
    @FocusState private var searchFocused: Bool

    private var removalTitle: String {
        guard let plan = removing else { return "" }
        if plan.isDraft {
            let draft = store.library.drafts.first { $0.id == plan.id }
            return String(format: localized("移除草案「%@」？"), draft?.title ?? localized("计划草案"))
        }
        return String(format: localized("移除计划「%@」？"), plan.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let settings {
                row(localized("返回应用"), "arrow.left") { self.settings = nil }
                    .foregroundStyle(.secondary).padding(.bottom, 12)
                row(localized("通用"), "gearshape", selected: settings == .general) { self.settings = .general }
                row(localized("模型服务商"), "square.stack.3d.up", selected: settings != .general) {
                    self.settings = .providers(nil)
                }
                Spacer()
            } else {
                row(localized("今日"), "sun.max", selected: page == .today) { page = .today }
                    .help(localized("今日 ⌘1"))
                row(
                    localized("新建计划"), "plus.circle",
                    selected: page != .today && store.plan.isDraft && !store.current.hasPlanContent
                ) {
                    guard store.startPlan() else { return }
                    page = .plan
                    endSearch()
                }.help(localized("新建计划 ⌘N"))
                if !store.library.isEmpty || searching {
                    planList.padding(.top, 15)
                } else {
                    Spacer()
                }
                row(localized("设置"), "gearshape") { settings = .general }.help(localized("设置 ⌘,"))
            }
        }
        .font(Typography.interface)
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .confirmationDialog(
            removalTitle,
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { plan in
            Button(localized("移除"), role: .destructive) {
                let current = store.plan.id == plan.id
                if store.removePlan(plan.id), current {
                    endSearch()
                    page = .today
                }
            }
            Button(localized("取消"), role: .cancel) {}
        } message: { _ in
            Text(
                store.workspace.syncIndex == nil
                    ? localized("相关对话、笔记、进度和每日安排也会从本机移除。此操作无法撤销。")
                    : localized("相关对话、笔记、进度和每日安排也会移除。此操作无法撤销，并会在下次同步时影响其他设备。"))
        }
    }

    private var planList: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if searching {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(localized("搜索计划"), text: $search).textFieldStyle(.plain).focused($searchFocused)
                        .onExitCommand { endSearch() }.onAppear { searchFocused = true }
                    Button(action: endSearch) { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel(localized("清除搜索"))
                } else {
                    Text(
                        store.library.active.isEmpty
                            ? localized("准备中的计划")
                            : page == .today ? localized("计划进度") : localized("长期计划")
                    ).font(Typography.caption)
                    Spacer()
                    if !store.library.isEmpty {
                        Button {
                            searching = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .keyboardShortcut("f").help(localized("搜索计划")).accessibilityLabel(localized("搜索计划"))
                    }
                }
            }
            .foregroundStyle(.secondary).buttonStyle(.plain)
            .padding(.horizontal, 10).frame(height: 25)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    let current = store.current
                    let replyingPlanID = store.replyingPlanID
                    let plans = store.library.active.filter {
                        search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                    }
                    let drafts = store.library.drafts(matching: search)
                    if plans.isEmpty && drafts.isEmpty && !search.isEmpty {
                        Text(localized("没有匹配的计划"))
                            .foregroundStyle(.tertiary).padding(.leading, 10).frame(height: 29)
                    }
                    if page == .today && !searching {
                        ForEach(plans) { plan in
                            PlanBranch(
                                plan: plan, last: plan.id == plans.last?.id, busy: store.busy,
                                today: { store.scheduleBinding(for: DailySchedule.key(for: Date())) },
                                open: { stage, lesson in
                                    if store.resume(plan.id, stage: stage, lesson: lesson) { page = .plan }
                                },
                                details: {
                                    if store.resume(plan.id) { page = .editor(store.plan.editableOutline) }
                                },
                                remove: { removing = plan })
                        }
                    } else {
                        ForEach(plans) { plan in
                            Button {
                                guard store.resume(plan.id) else { return }
                                page = .plan
                                endSearch()
                            } label: {
                                HStack(spacing: 9) {
                                    PlanSymbol(plan: plan).frame(width: 17)
                                    Text(plan.name).lineLimit(1)
                                    Spacer(minLength: 2)
                                    if replyingPlanID == plan.id {
                                        ProgressView().controlSize(.mini)
                                    }
                                }
                            }
                            .buttonStyle(SidebarStyle(selected: page != .today && plan.id == current.planID))
                            .help(plan.name)
                            .contextMenu { removeButton(plan) }
                        }
                    }
                    if !drafts.isEmpty {
                        if !store.library.active.isEmpty || searching {
                            Text(localized("准备中的计划")).font(Typography.caption).foregroundStyle(.secondary)
                                .padding(.leading, 10).padding(.top, plans.isEmpty ? 0 : 14).frame(minHeight: 24)
                        }
                        ForEach(drafts) { draft in
                            row(
                                draft.title, "doc.text",
                                selected: page != .today && current.planID == draft.id && current.hasPlanContent
                            ) {
                                guard store.resume(draft.id) else { return }
                                page = .plan
                                endSearch()
                            }
                            .contextMenu { removeButton(draft.plan) }
                        }
                    }
                }
            }
        }
    }

    private func removeButton(_ plan: Plan) -> some View {
        Button(localized("移除"), systemImage: "trash", role: .destructive) { removing = plan }
    }

    private func row(
        _ title: String, _ symbol: String, selected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 13.5, weight: .light)).frame(width: 17)
                Text(title).lineLimit(1)
            }
        }.buttonStyle(SidebarStyle(selected: selected))
    }

    private func endSearch() {
        search = ""
        searching = false
    }
}

struct SidebarStyle: ButtonStyle {
    var selected: Bool
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .padding(.horizontal, 10)
            .background(
                Color.primary.opacity(selected || configuration.isPressed ? 0.09 : hovered ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .contentShape(.rect)
            .onHover { hovered = $0 }
    }
}
