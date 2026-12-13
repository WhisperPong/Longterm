import SwiftUI

struct NoteEditor: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if let position = store.plan.route?.position {
                    Text(position).font(.headline).lineSpacing(5)
                }
                TextEditor(text: $text)
                    .focused($focused).lineSpacing(5).frame(minHeight: 100)
                Text(localized("保存的笔记只留在本机。带入对话后，仍需你点发送。"))
                    .foregroundStyle(.secondary).font(.footnote)
                Button {
                    store.draft = text
                    dismiss()
                } label: {
                    Text(localized("带入对话"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass).controlSize(.large)
                .disabled(text.isBlank || !store.draft.isBlank)
            }
            .padding(22)
            .navigationTitle(localized("记一笔"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("取消"), systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("保存到本机")) {
                        if store.update({ $0.note(text) }) { dismiss() }
                    }.disabled(text.isBlank)
                }
            }
            .onAppear { focused = true }
            .interactiveDismissDisabled(!text.isEmpty)
        }
        #if os(macOS)
            .frame(width: 460, height: 350)
        #endif
    }
}

struct LocalNote: View {
    let entry: ChatEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(entry.position ?? localized("本机笔记"), systemImage: "note.text")
                .font(.caption).foregroundStyle(.secondary)
            Text(entry.text).lineSpacing(5).textSelection(.enabled)
        }
        .padding(.leading, 15)
        .overlay(alignment: .leading) { Capsule().fill(Color.accentColor.opacity(0.45)).frame(width: 3) }
    }
}
