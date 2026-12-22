import DaftarCore
import SwiftUI

/// The question asked once for a vault whose clone could run a program
/// (`GitTrust`): what its git config and hooks name, and whether git may
/// run in it. The notes are open behind it either way.
struct GitTrustSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(
                symbol: "lock.shield", colors: [Palette.accent, Palette.pink], title: "Use Git in \(store.name)?",
                subtitle: "This folder's own git settings can run programs on this Mac. Use Git only when you know them: a sync, a pull and even the status would run them.",
                subtitleLines: 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(store.gitWaits) { item in
                        Text(item.text).font(.callout.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 220)
            .insetPanel()
            Text("Without Git the notes can be read and written, but nothing is synced and no note has a history. Settings, under This Vault, asks again.")
                .font(.callout).subdued()
            HStack {
                Spacer()
                Button("Open Without Git") { answer(false) }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Button("Use Git") { answer(true) }.buttonStyle(.glassProminent).tint(Palette.accent)
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    private func answer(_ yes: Bool) {
        dismiss()
        Task { await store.answerGit(yes) }
    }
}
