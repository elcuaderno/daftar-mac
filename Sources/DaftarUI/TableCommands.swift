import AppKit
import DaftarCore
import SwiftUI

extension CommandTable {
    /// The table this build carries: `Resources/commands.json`, the copy of
    /// daftar-linux's `docs/specs/commands.json` that `just commands` takes.
    /// The menus, the palette, the list of shortcuts and the tooltips read it.
    static let shipped: CommandTable = {
        let name = "Daftar_DaftarUI.bundle"
        let bundles = [
            Bundle.main.resourceURL?.appending(path: name),
            Bundle.main.executableURL?.deletingLastPathComponent().appending(path: name),
            Bundle(for: VaultStore.self).bundleURL.deletingLastPathComponent().appending(path: name),
        ]
        for case let bundle? in bundles {
            for folder in [bundle, bundle.appending(path: "Contents/Resources")] {
                if let data = try? Data(contentsOf: folder.appending(path: "Resources/commands.json")), let table = try? CommandTable.parse(data) {
                    return table
                }
            }
        }
        preconditionFailure("Resources/commands.json is not in the app's bundle")
    }()

    /// The row of [id]; a row the table lacks is a bug of the build, which the tests catch.
    static func mac(_ id: String) -> Command {
        guard let command = shipped.command(id) else { preconditionFailure("\(id) is not in the command table") }
        return command
    }
}

/// The SF Symbol of each command the Mac has, for its menu item, its
/// palette row and its line in the list of shortcuts.
enum CommandSymbols {
    static let byID: [String: String] = [
        "go.back": "chevron.left", "go.forward": "chevron.right", "go.inbox": "tray", "go.today": "checkmark.circle",
        "go.upcoming": "calendar", "go.tasks": "checkmark.seal", "go.job-search": "briefcase", "go.review": "rectangle.on.rectangle.angled",
        "go.ready": "checkmark.seal", "go.waiting": "person.crop.circle.badge.clock", "go.board": "checklist", "go.epics": "flag.2.crossed",
        "go.weekly-review": "calendar.badge.checkmark", "go.review-cards": "rectangle.on.rectangle.angled", "go.focus": "scope",
        "go.trackers": Page.trackers.symbol, "go.dates-ahead": Page.datesAhead.symbol, "go.shopping-list": Page.shopping.symbol,
        "file.review-late": Page.lateReview.symbol,
        "go.clear-focus": "xmark.circle", "go.updates": "sparkles", "go.home": "house", "go.periodic-note": "calendar.day.timeline.left",
        "go.previous-period": "arrow.left", "go.next-period": "arrow.right", "go.random-note": "dice", "go.quick-open": "magnifyingglass",
        "go.command-palette": "command", "go.link-hints": "character.textbox", "go.link-hints-tab": "plus.rectangle.on.rectangle",
        "file.new-note": "square.and.pencil", "file.new-task": "checklist", "file.plan-day": "calendar.day.timeline.left", "file.new-folder": "folder.badge.plus",
        "file.capture": "tray.and.arrow.down", "file.open-scratchpad": "note.text", "file.new-tab": "plus.rectangle.on.rectangle",
        "file.reopen-tab": "arrow.uturn.backward.square", "file.close-tab": "xmark", "file.new-window": "macwindow.badge.plus",
        "file.open-vault": "folder", "file.forget-vault": "minus.circle", "file.sync": "arrow.triangle.2.circlepath",
        "file.pull": "arrow.down.circle", "file.conflicts": "exclamationmark.triangle", "note.edit": "square.and.pencil",
        "note.bookmark": "star", "note.rename": "character.cursor.ibeam", "note.move": "folder.badge.gearshape",
        "note.extract": "rectangle.portrait.and.arrow.right", "note.set-icon": "face.smiling", "note.trash": "trash",
        "note.history": "clock.arrow.circlepath", "note.graph": "point.3.connected.trianglepath.dotted", "note.copy-link": "link",
        "note.copy-path": "doc.on.doc", "note.reveal": "folder", "note.open-obsidian": "arrow.up.forward.app",
        "note.export-pdf": "doc.richtext", "note.mark-verified": "checkmark.seal", "edit.copy-block-link": "link",
        "edit.find": "doc.text.magnifyingglass", "edit.find-next": "chevron.down", "edit.find-previous": "chevron.up",
        "edit.search-vault": "magnifyingglass", "edit.replace-vault": "text.magnifyingglass", "edit.rename-tag": "number",
        "edit.select-next": "plus.rectangle.on.rectangle", "edit.select-all-occurrences": "square.stack.3d.up",
        "edit.paste-plain": "doc.on.clipboard", "edit.format-note": "wand.and.stars", "edit.fix-vault": "wand.and.stars",
        "edit.translate": "translate", "edit.read-aloud": "speaker.wave.2", "edit.assistant": "apple.intelligence",
        "structure.rename-heading": "number.square", "structure.section-up": "arrow.up.to.line", "structure.section-down": "arrow.down.to.line",
        "structure.sort-headings": "textformat.abc", "structure.sort-tasks": "arrow.up.arrow.down", "view.sidebar": "sidebar.left",
        "view.inspector": "sidebar.right", "view.terminal": "apple.terminal", "view.problems": "exclamationmark.triangle",
        "view.split": "rectangle.split.2x1", "view.other-pane": "arrow.left.arrow.right", "view.hidden-files": "eye",
        "view.typewriter": "character.cursor.ibeam", "view.focus-mode": "text.aligncenter", "view.spelling": "textformat.abc.dottedunderline",
        "view.zoom-in": "plus.magnifyingglass", "view.zoom-out": "minus.magnifyingglass", "view.actual-size": "1.magnifyingglass",
        "view.zoom-fit": "arrow.up.left.and.arrow.down.right", "window.next-tab": "arrow.right.square", "window.previous-tab": "arrow.left.square",
        "window.close-other-tabs": "xmark.square", "window.move-tab": "macwindow.badge.plus", "window.merge": "rectangle.stack",
        "help.shortcuts": "keyboard", "help.github": "book", "app.settings": "gearshape", "app.about": "info.circle", "app.quit": "power",
    ]

    /// The symbol of [id]: its own, a Format command's, else a plain one.
    static func of(_ id: String) -> String {
        if let symbol = byID[id] { return symbol }
        if id.hasPrefix("format."), let command = FormatCommand.named(String(id.dropFirst("format.".count))) { return command.symbol }
        return "circle"
    }
}

/// A menu item of the command table: its title, its symbol and its key are
/// the table's, so a menu says what the palette and the list of shortcuts
/// say. [title] is for a menu that names the command its own way (the Go
/// menu drops "Go to ", a vault's period names its note); [key] picks a key
/// after the first one. With [on] it is a toggle, checked while on.
struct TableCommand: View {
    var id: String
    var title: String?
    var key = 0
    var on: Bool?
    var action: () -> Void

    init(id: String, title: String? = nil, key: Int = 0, on: Bool? = nil, action: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.key = key
        self.on = on
        self.action = action
    }

    var body: some View {
        let command = CommandTable.mac(id)
        let keys = command.keys(.mac)
        let shortcut = key < keys.count ? KeyCombo.parse(keys[key])?.shortcut : nil
        let label = Label(title ?? command.title(on: .mac), systemImage: CommandSymbols.of(id))
        if let on {
            Toggle(isOn: Binding { on } set: { _ in action() }) { label }
                .keyboardShortcut(shortcut)
        } else {
            Button(action: action) { label }
                .keyboardShortcut(shortcut)
        }
    }
}

extension KeyCombo {
    /// The shortcut as VoiceOver says it: `Option Command S`.
    var spoken: String {
        let names: [(Modifiers, String)] = [(.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command")]
        let keys: [String: String] = ["↩": "Return", "⇥": "Tab", "↑": "Up Arrow", "↓": "Down Arrow", "←": "Left Arrow", "→": "Right Arrow", "⎋": "Escape"]
        return (names.filter { modifiers.contains($0.0) }.map(\.1) + [keys[key] ?? key]).joined(separator: " ")
    }
}
