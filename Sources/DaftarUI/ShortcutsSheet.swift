import AppKit
import DaftarCore
import SwiftUI

/// One line of the list of shortcuts: a command of the table with a key.
struct ShortcutRow: Identifiable, Equatable {
    var id: String
    var title: String
    var group: String
    var symbol: String
    /// The shortcuts as a menu shows them, the first one first (Open Quickly is ⌘P and ⌘O).
    var keys: [String]

    /// The keys of each shortcut to draw one by one.
    var caps: [[String]] { keys.map { KeyCombo.parse($0)?.caps ?? [$0] } }
}

/// Help › Show Keyboard Shortcuts: the command table's rows that have a key
/// on the Mac and are not for later, in the order of its groups and then
/// the table's, with the Mac's titles. The same wherever ⌘/ is pressed.
enum ShortcutList {
    static func rows(_ table: CommandTable = .shipped) -> [ShortcutRow] {
        table.sheet(.mac).flatMap { group in
            group.commands.map { command in
                ShortcutRow(id: command.id, title: command.title(on: .mac), group: group.group, symbol: CommandSymbols.of(command.id), keys: command.keys(.mac))
            }
        }
    }

    /// The rows that match [query] by name, group or keys, in their groups.
    static func sections(_ rows: [ShortcutRow], query: String = "") -> [(group: String, rows: [ShortcutRow])] {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        let kept = wanted.isEmpty ? rows : rows.filter { row in
            row.title.lowercased().contains(wanted) || row.group.lowercased().contains(wanted) || row.keys.contains { $0.lowercased().contains(wanted) }
        }
        var groups: [String] = []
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
                                ForEach(Array(row.caps.enumerated()), id: \.offset) { index, caps in
                                    if index > 0 { Text("or").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 2) }
                                    ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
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
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.title), \(row.keys.joined(separator: " or "))")
                    }
                }
            }
        }
    }
}

/// ⌘/: the list, with a field that narrows it.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let rows = ShortcutList.rows()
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
