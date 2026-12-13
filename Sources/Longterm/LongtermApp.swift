import SwiftUI

// Command Line Tools can omit the State macro plug-in.
typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct LongtermApp: App {
    @ViewState private var page: Page = .today
    @ViewState private var settings: SettingsTab?
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("language") private var language = AppLanguage.chinese
    @StateObject private var store = ChatStore(
        directory: URL.applicationSupportDirectory.appending(path: "Longterm")
    )

    var body: some Scene {
        Window(Bundle.appName, id: "main") {
            WorkspaceView(store: store, page: $page, settings: $settings)
                .id(language)
                .font(Typography.interface)
                .lineSpacing(Typography.detailSpacing)
                .environment(\.locale, Locale(identifier: language.rawValue))
                .frame(minWidth: 760, minHeight: 530)
                .preferredColorScheme(appearance == "system" ? nil : appearance == "dark" ? .dark : .light)
                .onAppear {
                    if store.phase == .offline {
                        store.start()
                        if store.library.active.isEmpty { page = .plan }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) {
                    _ in
                    store.close()
                }
        }
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(language.string("新建计划")) {
                    settings = nil
                    store.startPlan()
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
