import SwiftUI

struct PlanEditor: View {
    @ObservedObject var store: ChatStore
    @ViewState var proposal: Proposal
    @Binding var page: Page
    @ViewState private var notes = ""
    @ViewState private var error: String?

    var body: some View {
        SettingsPage(
            title: localized("计划详情"),
            subtitle: localized("计划和记忆会随消息发送给所选服务商，仅在此计划中使用。")
        ) {
            VStack(alignment: .leading, spacing: 9) {
                Text(localized("计划名称")).font(Typography.section)
                TextField(localized("为计划起个名字"), text: $proposal.name)
                    .textFieldStyle(.plain).padding(13).settingsGroup()
            }
            VStack(alignment: .leading, spacing: 9) {
                Text(localized("目标")).font(Typography.section)
                TextField(localized("你希望做到什么？"), text: $proposal.route.goal, axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.plain).padding(13).settingsGroup()
            }
            VStack(alignment: .leading, spacing: 9) {
                Text(proposal.route.heading).font(Typography.section)
                RoutePositionPickers(route: $proposal.route)
                RouteStages(route: $proposal.route, editing: true)
            }
            VStack(alignment: .leading, spacing: 9) {
                Text(localized("下一步")).font(Typography.section)
                TextField(localized("接下来想从哪里开始？"), text: $proposal.route.next, axis: .vertical)
                    .lineLimit(1...4).textFieldStyle(.plain).padding(13).settingsGroup()
            }
            DisclosureGroup(localized("计划记忆")) {
                TextEditor(text: $notes).font(Typography.interface).scrollContentBackground(.hidden)
                    .padding(9).frame(height: 120).settingsGroup().padding(.top, 8)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(localized("取消")) { page = .plan }.keyboardShortcut(.cancelAction)
                Button(localized("保存修改"), action: save)
                    .buttonStyle(.glassProminent).keyboardShortcut("s")
                    .disabled(store.busy || !proposal.editablePlanValid)
            }.buttonStyle(.glass).controlSize(.large)
        }
        .onAppear {
            let url = store.runtime.memory(for: store.plan.id)
            if FileManager.default.fileExists(atPath: url.path) {
                do { notes = try String(contentsOf: url, encoding: .utf8) } catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    private func save() {
        do {
            try store.confirm(proposal.trimmed(), memory: notes, acceptingSuggestion: false)
            page = .plan
        } catch { self.error = error.localizedDescription }
    }
}
