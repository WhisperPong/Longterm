import SwiftUI

@main
struct LongtermApp: App {
    @ViewState private var page: Page
    @ViewState private var settings: SettingsTab?
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("language") private var language = AppLanguage.chinese
    @StateObject private var store: ChatStore

    init() {
        let store = ChatStore()
        _store = StateObject(wrappedValue: store)
        _page = ViewState(initialValue: store.library.isEmpty ? .plan : .today)
    }

    var body: some Scene {
        Window(Bundle.appName, id: "main") {
            WorkspaceView(store: store, page: $page, settings: $settings)
                .id(language)
                .syncWhenActive()
                .environmentObject(store)
                .environmentObject(store.providers)
                .font(Typography.interface)
                .lineSpacing(Typography.detailSpacing)
                .environment(\.locale, Locale(identifier: language.rawValue))
                .frame(minWidth: 760, minHeight: 530)
                .preferredColorScheme(appearance == "system" ? nil : appearance == "dark" ? .dark : .light)
                .task { await store.providers.load() }
                .onReceive(store.providers.$browser) { page in
                    if let page, !NSWorkspace.shared.open(page.url) {
                        store.providers.cancelLogin()
                        store.providers.error = localized("无法打开登录页，请重试。")
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) {
                    _ in
                    store.save()
                }
        }
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(language.string("新建计划")) {
                    settings = nil
                    guard store.startPlan() else { return }
                    page = .plan
                }.keyboardShortcut("n")
                Button(language.string("今日")) {
                    settings = nil
                    page = .today
                }.keyboardShortcut("1")
            }
            CommandGroup(replacing: .appSettings) {
                Button(language.string("设置…")) { settings = .general }.keyboardShortcut(",")
            }
        }
    }
}
