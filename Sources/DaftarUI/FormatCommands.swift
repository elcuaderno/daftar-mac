import AppKit
import DaftarCore
import SwiftUI

/// One command of the Format menu: what it is called, its picture, its
/// shortcut and what it does in the editor. The menu, the palette, the
/// format bar's tooltips and the list of shortcuts are all written from
/// `FormatCommand.all`, so a key is named in one place.
struct FormatCommand: Identifiable {
    var id: String
    var title: String
    var symbol: String
    /// The shortcut as a menu shows it.
    var keys: String
    /// The part of the menu it is in; a divider stands between two parts.
    var part: Int
    var run: @MainActor (NoteTextView) -> Void

    var combo: KeyCombo? { KeyCombo.parse(keys) }
    /// What a button of this command says under the pointer, and to VoiceOver.
    var help: String { "\(title.replacingOccurrences(of: "…", with: "")) (\(keys))" }

    static let all: [FormatCommand] =
        [
            FormatCommand(id: "bold", title: "Bold", symbol: "bold", keys: "⌘B", part: 0) { $0.wrap("**") },
            FormatCommand(id: "italic", title: "Italic", symbol: "italic", keys: "⌘I", part: 0) { $0.wrap("*") },
            FormatCommand(id: "highlight", title: "Highlight", symbol: "highlighter", keys: "⇧⌘H", part: 0) { $0.wrap("==") },
            FormatCommand(id: "strikethrough", title: "Strikethrough", symbol: "strikethrough", keys: "⇧⌘X", part: 0) { $0.wrap("~~") },
            FormatCommand(id: "code", title: "Inline Code", symbol: "chevron.left.forwardslash.chevron.right", keys: "⇧⌘C", part: 0) { $0.wrap("`") },
            FormatCommand(id: "link", title: "Link to Note…", symbol: "link", keys: "⌘K", part: 0) { $0.insertLink() },
        ]
        + (1...6).map { level in
            FormatCommand(id: "heading-\(level)", title: "Heading \(level)", symbol: "\(level).square", keys: "⌥⌘\(level)", part: 1) { $0.setHeading(level: level) }
        }
        + [
            FormatCommand(id: "body", title: "Body", symbol: "text.alignleft", keys: "⌥⌘0", part: 1) { $0.setHeading(level: 0) },
            FormatCommand(id: "toggle-task", title: "Toggle Task", symbol: "checkmark.square", keys: "⌘↩", part: 2) { $0.toggleTask() },
            FormatCommand(id: "line-up", title: "Move Line Up", symbol: "arrow.up", keys: "⌥↑", part: 2) { $0.moveLines(up: true) },
            FormatCommand(id: "line-down", title: "Move Line Down", symbol: "arrow.down", keys: "⌥↓", part: 2) { $0.moveLines(up: false) },
            FormatCommand(id: "duplicate-line", title: "Duplicate Line", symbol: "plus.square.on.square", keys: "⌥⇧↓", part: 2) { $0.duplicateLines(up: false) },
            FormatCommand(id: "delete-line", title: "Delete Line", symbol: "delete.left", keys: "⇧⌘K", part: 2) { $0.deleteLines() },
        ]

    static func named(_ id: String) -> FormatCommand? { all.first { $0.id == id } }

    /// The command in the editor that has the keys, if one has them.
    @MainActor static func send(_ id: String) {
        NSApp.sendAction(#selector(NoteTextView.runFormat(_:)), to: nil, from: id as NSString)
    }
}

extension KeyCombo {
    /// The shortcut for a SwiftUI menu item; nil for a key SwiftUI has no name for.
    var shortcut: KeyboardShortcut? {
        var held: EventModifiers = []
        if modifiers.contains(.control) { held.insert(.control) }
        if modifiers.contains(.option) { held.insert(.option) }
        if modifiers.contains(.shift) { held.insert(.shift) }
        if modifiers.contains(.command) { held.insert(.command) }
        let named: [String: KeyEquivalent] = ["↩": .return, "↑": .upArrow, "↓": .downArrow, "←": .leftArrow, "→": .rightArrow, "⇥": .tab, "Tab": .tab, "Space": .space, "⎋": .escape, "⌫": .delete]
        if let key = named[key] { return KeyboardShortcut(key, modifiers: held) }
        guard key.count == 1, let character = key.lowercased().first else { return nil }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: held)
    }

    /// Whether a key event is this shortcut. [latin] is the key on the Latin
    /// layout, as `chordCharacters` gives it: ⌘B is ⌘B with the Persian layout on.
    func matches(keyCode: UInt16, latin: String, flags: NSEvent.ModifierFlags) -> Bool {
        var held: Modifiers = []
        if flags.contains(.control) { held.insert(.control) }
        if flags.contains(.option) { held.insert(.option) }
        if flags.contains(.shift) { held.insert(.shift) }
        if flags.contains(.command) { held.insert(.command) }
        guard held == modifiers else { return false }
        switch key {
        case "↩": return keyCode == 36
        case "↑": return keyCode == 126
        case "↓": return keyCode == 125
        case "←": return keyCode == 123
        case "→": return keyCode == 124
        default: return latin.uppercased() == key
        }
    }
}

extension NoteTextView {
    /// Whether a Format command acts here: the plain editor, since Neovim
    /// owns its own text and has its own keys for all of this.
    var takesFormat: Bool { !vimActive && isEditable }

    /// A Format menu item or a palette command, named by [sender] (the
    /// command's id): what its key does, as one step to undo.
    @objc func runFormat(_ sender: Any?) {
        guard let id = sender as? String, let command = FormatCommand.named(id), takesFormat else { return }
        command.run(self)
    }
}

/// The Format menu: every formatting key of the editor, where a Mac app
/// shows them. It is the visible record of the keys, and the mouse's way to
/// them: the keys themselves are the editor's own (`performKeyEquivalent`,
/// `keyDown`), and `FormatKeys` keeps the menu from ever taking one.
struct FormatCommands: Commands {
    var window: WindowModel?
    var store: VaultStore

    var body: some Commands {
        // The plain editor of a note: Neovim mode has its own keys.
        let off = window?.editing != true || window?.showsPage == true || store.settings.vimMode || store.readOnly
        CommandMenu("Format") {
            ForEach(0..<3, id: \.self) { part in
                if part > 0 { Divider() }
                ForEach(FormatCommand.all.filter { $0.part == part }) { command in
                    Button { FormatCommand.send(command.id) } label: { Label(command.title, systemImage: command.symbol) }
                        .keyboardShortcut(command.combo?.shortcut)
                        .disabled(off)
                }
            }
        }
    }
}

/// Help › Keyboard Shortcuts (⌘/), and the project's page.
struct HelpCommands: Commands {
    var window: WindowModel?

    static let page = URL(string: "https://github.com/parham-alvani/notes-mac#readme")!

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button { window?.shortcuts = true } label: { Label("Keyboard Shortcuts", systemImage: "keyboard") }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(window == nil)
            Button { NSWorkspace.shared.open(Self.page) } label: { Label("Daftar on GitHub", systemImage: "book") }
        }
    }
}

/// The Format menu's shortcuts are shown, never taken. A menu item with a
/// key takes that key from every view that reads it in `keyDown`, and a
/// dimmed item takes it too and does nothing: ⌘B and ⌘K would never reach
/// Neovim, ⌘↩ would not add a task in quick capture, ⌥↑ would not move the
/// caret in a field. So a key of the Format menu goes to the window in
/// front as it did before there was a menu: to its views as a key
/// equivalent (the plain editor takes it there), and when none takes it,
/// as a key. The main menu is never asked.
@MainActor
enum FormatKeys {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Local monitors run on the main thread, with the event loop.
            nonisolated(unsafe) let event = event
            return MainActor.assumeIsolated { route(event) } ? nil : event
        }
    }

    /// The key on the Latin layout, as `NoteTextView.chordCharacters` reads it.
    static func latin(_ event: NSEvent) -> String {
        let raw = event.charactersIgnoringModifiers ?? ""
        guard raw.unicodeScalars.first.map({ !$0.isASCII }) == true, !VimKeys.isSpecial(raw) else { return raw }
        return VimKeys.chord(raw, latin: NeovimSession.latinCharacter(keycode: event.keyCode, shift: event.modifierFlags.contains(.shift)))
    }

    /// Whether [event] is a key of the Format menu.
    static func isFormatKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.isEmpty, flags != .shift else { return false }
        let latin = latin(event)
        return FormatCommand.all.contains { $0.combo?.matches(keyCode: event.keyCode, latin: latin, flags: flags) == true }
    }

    /// Gives a Format key to its window, past the menu; true when it was given.
    static func route(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, isFormatKey(event), let window = event.window ?? NSApp.keyWindow else { return false }
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
        return true
    }
}

// MARK: What the menus and the palette both do

extension WindowModel {
    /// Go › Random Note: any note the lists show.
    func openRandomNote(store: VaultStore) {
        let notes = store.index.notes.keys.filter { !store.excluded.contains($0) }
        if let path = notes.randomElement() { open(path, store: store) }
    }

    /// File › Copy Link: the note's wikilink, on the pasteboard.
    func copyLink() {
        guard !showsPage, let note = path else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("[[\(Vault.title(of: note))]]", forType: .string)
    }

    /// File › Show in Finder.
    func showInFinder(store: VaultStore) {
        if !showsPage, let note = path, let url = store.url(of: note) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    /// View › Focus Other Pane, in a split.
    func focusOtherPane() {
        if !showsPage, let other = other(than: focused) { focus(other) }
    }
}
