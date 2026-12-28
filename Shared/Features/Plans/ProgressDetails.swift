import SwiftUI

struct ProgressSymbol: View {
    let state: ProgressState

    var body: some View {
        Image(systemName: state.symbol)
            .font(Typography.caption)
            .foregroundStyle(state == .notStarted ? Color.secondary.opacity(0.55) : Color.accentColor)
            .accessibilityLabel(state.title)
    }
}

struct ProgressDetails: View {
    let id: UUID
    let title: String
    var chapter = false
    @EnvironmentObject private var store: ChatStore
    @ViewState private var editing = false

    private var record: ProgressRecord { store.workspace.progressRecord(for: id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if chapter && record.learned.isBlank {
                    Button(localized("添加本章小结"), systemImage: "plus") { editing = true }
                        .buttonStyle(.plain)
                } else {
                    if chapter {
                        Text(localized("本章小结"))
                    } else {
                        ProgressSymbol(state: record.state)
                        Text(record.state.title)
                    }
                    Spacer()
                    Button(localized("编辑进度"), systemImage: "pencil") { editing = true }
                        .buttonStyle(.plain).foregroundStyle(.tint)
                }
            }
            .font(Typography.caption).foregroundStyle(.secondary)
            .disabled(store.busy)
            #if os(iOS)
                .frame(minHeight: 44)
            #endif
            if chapter {
                if !record.learned.isBlank { Text(record.learned).textSelection(.enabled) }
            } else {
                field(store.plan.route?.isCourse == true ? localized("已学内容") : localized("做了什么"), record.learned)
                field(store.plan.route?.isCourse == true ? localized("已掌握") : localized("有效的做法"), record.mastered)
                field(localized("仍需解决"), record.remaining)
                field(localized("下一步"), record.next)
                field(localized("判断依据"), record.evidence)
            }
            if let source = record.source,
                let entry = store.workspace.journal.entries.first(where: { $0.id == source })
            {
                DisclosureGroup(localized("查看原回答")) {
                    Text(entry.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }.font(Typography.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $editing) {
            ProgressEditor(id: id, title: title, chapter: chapter, record: record).deferSyncWhileEditing()
        }
    }

    @ViewBuilder private func field(_ label: String, _ text: String) -> some View {
        if !text.isBlank {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(Typography.caption).foregroundStyle(.secondary)
                Text(text).textSelection(.enabled)
            }
        }
    }
}

struct ProgressEditor: View {
    let id: UUID
    let title: String
    let chapter: Bool
    @ViewState var record: ProgressRecord
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(title) {
                    if chapter {
                        TextField(localized("本章小结"), text: $record.learned, axis: .vertical)
                    } else {
                        Picker(localized("状态"), selection: $record.state) {
                            ForEach(ProgressState.allCases, id: \.self) { state in
                                Label(state.title, systemImage: state.symbol).tag(state)
                            }
                        }
                        let course = store.plan.route?.isCourse == true
                        TextField(
                            course ? localized("已学内容") : localized("做了什么"), text: $record.learned, axis: .vertical
                        )
                        .onChange(of: record.learned) { before, after in
                            if before.isBlank && !after.isBlank && record.state == .notStarted {
                                record.state = .inProgress
                            }
                        }
                        TextField(
                            course ? localized("已掌握") : localized("有效的做法"), text: $record.mastered, axis: .vertical
                        )
                        TextField(localized("仍需解决"), text: $record.remaining, axis: .vertical)
                        TextField(localized("下一步"), text: $record.next, axis: .vertical)
                        TextField(localized("判断依据"), text: $record.evidence, axis: .vertical)
                    }
                }
                Section {
                    Text(localized("进度会随对话发送给本计划的模型。私人内容请写在笔记里。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(localized("编辑进度"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("保存")) {
                        record.source = nil
                        if store.update({ $0.saveProgress(record, for: id) }) { dismiss() }
                    }.disabled(store.busy)
                }
            }
        }
        #if os(macOS)
            .frame(width: 450, height: chapter ? 260 : 460)
        #endif
    }
}
