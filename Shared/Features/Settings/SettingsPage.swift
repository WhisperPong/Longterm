import SwiftUI

struct SettingsPage<Content: View>: View {
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
        private var sideInset: CGFloat { sizeClass == .compact ? 22 : 40 }
    #else
        private var sideInset: CGFloat { 44 }
    #endif
    let title: String
    var subtitle: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: subtitle == nil ? 36 : 21) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(title).font(Typography.pageTitle)
                    if let subtitle {
                        Text(subtitle).foregroundStyle(.secondary)
                    }
                }
                content()
            }
            .frame(maxWidth: 704, alignment: .leading)
            .padding(.horizontal, sideInset).padding(.top, 28).padding(.bottom, 56)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Typography.section).padding(.bottom, 5)
            content()
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    let detail: String
    var icon: Provider?
    @ViewBuilder let control: () -> Control

    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
        @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    private var layout: AnyLayout {
        #if os(iOS)
            if sizeClass == .compact || typeSize.isAccessibilitySize {
                return AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            }
        #endif
        return AnyLayout(HStackLayout(spacing: 24))
    }

    var body: some View {
        layout {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    if let icon { ProviderIcon(provider: icon, size: 18) }
                    Text(title).font(Typography.interface)
                }
                Text(detail).font(Typography.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.vertical, 14)
    }
}

struct SettingMenu<Content: View>: View {
    let value: String
    var icon: Provider?
    @ViewBuilder let content: () -> Content
    @ViewState private var hovered = false

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 8) {
                if let icon { ProviderIcon(provider: icon, size: 17) }
                Text(value).font(Typography.interface)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            #if os(iOS)
                .frame(minHeight: 44)
            #else
                .frame(height: 30)
            #endif
            .background(.primary.opacity(hovered ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(value)
    }
}

struct InterfacePreferences: View {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("language") private var language = AppLanguage.chinese

    private var appearanceName: String {
        switch appearance {
        case "light": localized("浅色")
        case "dark": localized("深色")
        default: localized("跟随系统")
        }
    }

    var body: some View {
        SettingsSection(title: localized("界面")) {
            SettingRow(title: localized("语言"), detail: localized("选择应用的显示语言。")) {
                SettingMenu(value: language == .chinese ? "简体中文" : "English") {
                    Picker(localized("语言"), selection: $language) {
                        Text("简体中文").tag(AppLanguage.chinese)
                        Text("English").tag(AppLanguage.english)
                    }.pickerStyle(.inline).labelsHidden()
                }
            }
            Divider()
            SettingRow(title: localized("外观"), detail: localized("选择浅色、深色或跟随系统外观。")) {
                SettingMenu(value: appearanceName) {
                    Picker(localized("外观"), selection: $appearance) {
                        Text(localized("跟随系统")).tag("system")
                        Text(localized("浅色")).tag("light")
                        Text(localized("深色")).tag("dark")
                    }.pickerStyle(.inline).labelsHidden()
                }
            }
        }
    }
}

#if os(macOS)
    struct GeneralSettings: View {
        let directory: URL

        var body: some View {
            SettingsPage(title: localized("通用")) {
                InterfacePreferences()
                ConversationPreferences()
                SyncSettings()
                SettingsSection(title: localized("本机数据")) {
                    SettingRow(title: localized("存储位置"), detail: localized("计划、记忆和历史记录保存在这台 Mac 上。")) {
                        Button {
                            NSWorkspace.shared.open(directory)
                        } label: {
                            HStack(spacing: 7) {
                                Text(localized("在 Finder 中显示"))
                                Image(systemName: "arrow.up.right").font(.system(size: 11))
                            }
                        }
                        .buttonStyle(.plain).fixedSize().padding(.trailing, 9)
                    }
                }
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                {
                    Text(Bundle.appName + "  " + version)
                        .font(Typography.caption).foregroundStyle(.tertiary)
                }
            }
        }
    }
#endif

extension View {
    func settingsGroup() -> some View {
        overlay { RoundedRectangle(cornerRadius: 14).stroke(.quaternary).allowsHitTesting(false) }
    }
}
