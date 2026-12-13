import SwiftUI
import UniformTypeIdentifiers

struct SyncSettings: View {
    @EnvironmentObject private var store: ChatStore
    @State private var choosing = false
    @State private var stopping = false

    var body: some View {
        SettingsSection(title: localized("设备同步")) {
            if let folder = store.syncFolder {
                SettingRow(title: folder.name, detail: status) {
                    HStack(spacing: 15) {
                        if store.syncStatus == .syncing {
                            ProgressView().controlSize(.small).accessibilityLabel(localized("正在同步…"))
                        } else {
                            Button(localized("立即同步"), systemImage: "arrow.triangle.2.circlepath") {
                                Task { await store.syncNow() }
                            }.disabled(store.busy)
                        }
                        Menu {
                            Button(localized("重新选择文件夹…")) { choosing = true }
                            Button(localized("停止同步")) { stopping = true }
                        } label: {
                            Label(localized("同步选项"), systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly).frame(minWidth: 28, minHeight: 28)
                        }
                        .menuIndicator(.hidden).disabled(store.syncStatus == .syncing)
                    }.frame(minHeight: 44)
                }
                if case .failed(let message) = store.syncStatus {
                    Text(message).font(Typography.caption).foregroundStyle(.orange).textSelection(.enabled)
                        .padding(.bottom, 9)
                }
            } else {
                SettingRow(
                    title: "iCloud Drive",
                    detail: localized("在每台设备上选择同一个私人文件夹。首次连接会合并已有内容，之后自动更新。")
                ) {
                    Button(localized("选择文件夹…")) { choosing = true }
                        .disabled(store.busy).frame(minHeight: 44)
                }
            }
            Text(localized("计划、草案、进度、对话、计划记忆和每日安排会以可读文件保存。私人笔记、未发送的输入、账号和密钥留在本机。"))
                .font(Typography.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): Task { await store.connectSync(to: url) }
            case .failure(let error): store.error = error.localizedDescription
            }
        }
        .confirmationDialog(
            localized("停止这台设备的同步？本机和文件夹中的内容都会保留。"),
            isPresented: $stopping, titleVisibility: .visible
        ) {
            Button(localized("停止同步")) { store.disconnectSync() }
        }
    }

    private var status: String {
        switch store.syncStatus {
        case .idle: return localized("等待同步")
        case .syncing: return localized("正在同步…")
        case .waitingForDrive: return localized("等待 iCloud Drive 完成传输")
        case .ready(let date):
            let time = date.formatted(date: .abbreviated, time: .shortened)
            return String(format: localized("上次与文件夹同步于 %@"), time)
        case .failed: return localized("同步未完成，本机修改已保留。可重试或重新选择文件夹。")
        }
    }
}

private struct SyncLifecycle: ViewModifier {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let active = phase == .active && store.syncFolder != nil
        content.task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                if store.syncStatus != .syncing { await store.syncNow() }
                let interval: Duration = store.syncStatus == .waitingForDrive ? .seconds(5) : .seconds(30)
                try? await Task.sleep(for: interval)
            }
        }
    }
}

private struct LocalEdit: ViewModifier {
    @EnvironmentObject private var store: ChatStore

    func body(content: Content) -> some View {
        content.onAppear { store.beginLocalEdit() }.onDisappear { store.endLocalEdit() }
    }
}

extension View {
    func deferSyncWhileEditing() -> some View { modifier(LocalEdit()) }
    func syncWhenActive() -> some View { modifier(SyncLifecycle()) }
}
