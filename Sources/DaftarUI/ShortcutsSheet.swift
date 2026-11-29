import AppKit
import DaftarCore
import SwiftUI

/// One line of the list of shortcuts.
struct ShortcutRow: Identifiable, Equatable {
    var id: String
    var title: String
    var group: String
    var symbol: String
    /// The shortcut as a menu shows it.
    var keys: String

    /// The keys to draw one by one; the text whole when it is no `KeyCombo`.
    var caps: [String] { KeyCombo.parse(keys)?.caps ?? [keys] }
}

/// Help › Keyboard Shortcuts: every command that has a key, from the same
/// lists the palette and the Format menu are made of, so a key that moves
/// moves here too.
@MainActor
enum ShortcutList {
    /// Palette commands that are another entry's command under a second name:
    /// the picture's zoom is the View menu's Bigger Text, Smaller Text and
    /// Actual Size while a picture is shown, and Open in New Tab is New Tab.
    static let aliases: Set<String> = ["graph", "image-in", "image-out", "image-actual", "note-tab"]

    /// The keys of commands the palette lists only in some places (with a
    /// note open, in the editor, on a picture), as the menu bar names them:
    /// the list has them wherever ⌘/ is pressed, the palette's own row first.
    static let contextual: [ShortcutRow] = [
        ShortcutRow(id: "note-tab-menu", title: "New Tab", group: "File", symbol: "plus.rectangle.on.rectangle", keys: "⌘T"),
        ShortcutRow(id: "edit", title: "Edit the Note", group: "Note", symbol: "square.and.pencil", keys: "⌘E"),
        ShortcutRow(id: "find", title: "Find in Note", group: "Note", symbol: "text.magnifyingglass", keys: "⌘F"),
        ShortcutRow(id: "bookmark", title: "Bookmark the Note", group: "Note", symbol: "star.fill", keys: "⌘D"),
        ShortcutRow(id: "rename", title: "Rename", group: "Note", symbol: "character.cursor.ibeam", keys: "⌘R"),
        ShortcutRow(id: "move", title: "Move to…", group: "Note", symbol: "folder.badge.gearshape", keys: "⌥⌘M"),
        ShortcutRow(id: "extract", title: "Extract Selection to New Note", group: "Note", symbol: "rectangle.portrait.and.arrow.right", keys: "⌥⌘X"),
        ShortcutRow(id: "copy-block-link", title: "Copy Block Link", group: "Note", symbol: "link", keys: "⌥⌘B"),
        ShortcutRow(id: "section-up", title: "Move Section Up", group: "Note", symbol: "arrow.up.to.line", keys: "⌥⌘↑"),
        ShortcutRow(id: "section-down", title: "Move Section Down", group: "Note", symbol: "arrow.down.to.line", keys: "⌥⌘↓"),
        ShortcutRow(id: "history", title: "Show the Note's History", group: "Git", symbol: "clock.arrow.circlepath", keys: "⌥⌘Y"),
        ShortcutRow(id: "next-occurrence", title: "Select Next Occurrence", group: "Edit", symbol: "plus.rectangle.on.rectangle", keys: "⌥⌘E"),
        ShortcutRow(id: "all-occurrences", title: "Select All Occurrences", group: "Edit", symbol: "square.stack.3d.up.fill", keys: "⌃⌘G"),
        ShortcutRow(id: "format-note", title: "Format Note", group: "Edit", symbol: "text.alignleft", keys: "⌥⇧⌘F"),
        ShortcutRow(id: "split", title: "Split Right", group: "View", symbol: "rectangle.split.2x1", keys: "⌘\\"),
        ShortcutRow(id: "image-fit", title: "Zoom to Fit", group: "View", symbol: "arrow.up.left.and.arrow.down.right", keys: "⌘9"),
    ]

    /// The keys of menu items that the palette does not list.
    static let extra: [ShortcutRow] = [
        ShortcutRow(id: "back", title: "Go Back", group: "Go", symbol: "chevron.left", keys: "⌘["),
        ShortcutRow(id: "forward", title: "Go Forward", group: "Go", symbol: "chevron.right", keys: "⌘]"),
        ShortcutRow(id: "palette", title: "Command Palette", group: "Go", symbol: "command", keys: "⇧⌘P"),
        ShortcutRow(id: "previous-period", title: "Previous Day, Week or Month", group: "Go", symbol: "chevron.left", keys: "⌥⌘←"),
        ShortcutRow(id: "next-period", title: "Next Day, Week or Month", group: "Go", symbol: "chevron.right", keys: "⌥⌘→"),
        ShortcutRow(id: "open-vault", title: "Open Vault", group: "File", symbol: "folder", keys: "⇧⌘O"),
        ShortcutRow(id: "close-tab", title: "Close Tab", group: "File", symbol: "xmark", keys: "⌘W"),
        ShortcutRow(id: "reopen-tab", title: "Reopen Closed Tab", group: "File", symbol: "arrow.uturn.backward.square", keys: "⇧⌘T"),
        ShortcutRow(id: "find-next", title: "Find Next", group: "Edit", symbol: "chevron.down", keys: "⌘G"),
        ShortcutRow(id: "find-previous", title: "Find Previous", group: "Edit", symbol: "chevron.up", keys: "⇧⌘G"),
        ShortcutRow(id: "duplicate-line-up", title: "Duplicate Line Above", group: "Format", symbol: "plus.square.on.square", keys: "⌥⇧↑"),
        ShortcutRow(id: "actual-size", title: "Actual Size", group: "View", symbol: "textformat.size", keys: "⌘0"),
        ShortcutRow(id: "next-tab", title: "Show Next Tab", group: "Window", symbol: "arrow.right.square", keys: "⌃⇥"),
        ShortcutRow(id: "previous-tab", title: "Show Previous Tab", group: "Window", symbol: "arrow.left.square", keys: "⌃⇧⇥"),
        ShortcutRow(id: "shortcuts", title: "Keyboard Shortcuts", group: "Help", symbol: "keyboard", keys: "⌘/"),
    ]

    /// The groups in the order the menu bar has them; any other comes after, as first met.
    static let order = ["Go", "File", "Edit", "Format", "Note", "View", "Window", "Git"]

    /// Every row: the palette's commands that have a key, the Format menu
    /// (whether or not the editor is open now), the commands the palette has
    /// only in some places, and the menu-only keys. The same wherever it is read.
    static func rows(palette: [PaletteCommand]) -> [ShortcutRow] {
        let format = FormatCommand.all.map {
            ShortcutRow(id: "format-" + $0.id, title: $0.title.replacingOccurrences(of: "…", with: ""), group: "Format", symbol: $0.symbol, keys: $0.keys)
        }
        // The Format menu's copies in the palette come from `format`; any other `format-` command (Format Note) is its own.
        let listed = palette.filter { command in !command.shortcut.isEmpty && !aliases.contains(command.id) && !format.contains { $0.id == command.id } }
            .map { ShortcutRow(id: $0.id, title: $0.title, group: $0.group, symbol: $0.symbol, keys: $0.shortcut) }
        return listed + format + (contextual + extra).filter { row in !listed.contains { $0.id == row.id } }
    }

    /// The rows that match [query] by name, group or keys, in their groups.
    static func sections(_ rows: [ShortcutRow], query: String = "") -> [(group: String, rows: [ShortcutRow])] {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        let kept = wanted.isEmpty ? rows : rows.filter { $0.title.lowercased().contains(wanted) || $0.group.lowercased().contains(wanted) || $0.keys.lowercased().contains(wanted) }
        var groups: [String] = order.filter { group in kept.contains { $0.group == group } }
        for row in kept where !groups.contains(row.group) { groups.append(row.group) }
        return groups.map { group in (group, kept.filter { $0.group == group }) }
    }
}

/// The groups and their rows, drawn: a name on the left, its keys as caps on the right.
struct ShortcutSections: View {
    var sections: [(group: String, rows: [ShortcutRow])]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(sections, id: \.group) { section in
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.group.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(section.rows) { row in
                        HStack(spacing: 10) {
                            Image(systemName: row.symbol)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Palette.accent)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            Text(row.title).lineLimit(1)
                            Spacer(minLength: 12)
                            HStack(spacing: 3) {
                                ForEach(Array(row.caps.enumerated()), id: \.offset) { _, cap in
                                    Text(cap)
                                        .font(.system(size: 12, weight: .medium, design: .rounded))
                                        .frame(minWidth: 14)
                                        .padding(.horizontal, 4)
                                        .frame(height: 22)
                                        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous).strokeBorder(.secondary.opacity(0.3)))
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.title), \(row.keys)")
                    }
                }
            }
        }
    }
}

/// ⌘/: the list, with a field that narrows it.
struct ShortcutsSheet: View {
    var model: WindowModel
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @ViewState private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let rows = ShortcutList.rows(palette: PaletteCommands.all(model: model, store: store, openWindow: openWindow, openSettings: openSettings))
        let sections = ShortcutList.sections(rows, query: query)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard").font(.title2.weight(.semibold)).foregroundStyle(Palette.accent).accessibilityHidden(true)
                TextField("Keyboard shortcuts", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .accessibilityLabel("Search the keyboard shortcuts")
                    .onKeyPress(.escape) { dismiss(); return .handled }
                // It only shows: Done, prominent, as every such sheet has (`Chrome.swift`).
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
            }
            .padding(14)
            Divider()
            if sections.isEmpty {
                EmptyHint("No shortcut matches “\(query)”.").padding(20).frame(maxHeight: .infinity)
            } else {
                ScrollView { ShortcutSections(sections: sections).padding(14) }
            }
        }
        .frame(width: 520, height: 560)
        .onAppear { focused = true }
    }
}
