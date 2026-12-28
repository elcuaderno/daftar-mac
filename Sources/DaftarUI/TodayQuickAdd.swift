import DaftarCore
import SwiftUI

/// Quick add, above Today's tasks: a line typed and Return makes a task for
/// today (`TaskLists.quickTask`, the line New Task writes, scheduled today)
/// at the end of today's section of the scratchpad, as Add to Daftar
/// Scratchpad files a line. Shift+Return opens New Task's form with the
/// text instead, to file it elsewhere or give it more. N on the page puts
/// the keys here; Escape gives them back.
struct TodayQuickAdd: View {
    var model: WindowModel
    @Environment(VaultStore.self) private var store
    @ViewState private var text = ""
    /// Where the last line went: the scratchpad's path, with Open beside it.
    @ViewState private var added: String?
    @ViewState private var adding = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3).foregroundStyle(store.readOnly ? Palette.muted : Palette.accent)
                    .accessibilityHidden(true)
                TextField("New task for today", text: $text)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($focused)
                    .disabled(store.readOnly || adding)
                    .onSubmit(submit)
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        openForm()
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        text = ""
                        focused = false
                        model.todayKeysBack += 1
                        return .handled
                    }
                    .accessibilityLabel("New task for today")
                    .accessibilityHint("Return adds it to the scratchpad for today; Shift Return opens the New Task form")
                if !text.isEmpty {
                    Text("⏎ add  ·  ⇧⏎ more").font(.caption).faint()
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.quaternary.opacity(focused ? 0.6 : 0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.accent.opacity(focused ? 0.5 : 0)))
            .help(store.readOnly ? VaultStore.readOnlyNotice : "A task for today, in the scratchpad (N)")
            if let added {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").foregroundStyle(Palette.green).accessibilityHidden(true)
                    Text("Added to \(Vault.title(of: added)), under today.")
                    Button("Open") { model.open(added, store: store) }
                        .buttonStyle(.link)
                        .accessibilityLabel("Open \(Vault.title(of: added))")
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.leading, 14)
            }
        }
        .onChange(of: model.todayAdd) {
            guard !store.readOnly else { return store.notice = VaultStore.readOnlyNotice }
            focused = true
        }
        // A key typed here reaches the page's handler first (`TodayView`), which must let it be typed.
        .onChange(of: focused, initial: true) { model.typing(focused, in: "quick add") }
        .onDisappear { model.typing(false, in: "quick add") }
    }

    private func submit() {
        guard let fields = TaskLists.quickTask(text, today: .today()), let line = TaskLine.written(fields) else { return }
        adding = true
        Task {
            defer { adding = false }
            if let path = await Self.add(line, store: store) {
                text = ""
                added = path
            }
            // The field keeps the keys for the next line.
            focused = true
        }
    }

    /// Writes [line] to today's section of the scratchpad; its path, or nil
    /// with the reason in the notice (a read-only vault writes nothing).
    static func add(_ line: String, store: VaultStore) async -> String? {
        guard !store.readOnly else {
            store.notice = VaultStore.readOnlyNotice
            return nil
        }
        do {
            return try await store.addToScratchpad(line, asTask: true)
        } catch {
            store.notice = (error as? LocalizedError)?.errorDescription ?? "The task could not be added: \(error.localizedDescription)"
            return nil
        }
    }

    private func openForm() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        focused = false
        model.newTask(store: store, text: typed)
    }
}
