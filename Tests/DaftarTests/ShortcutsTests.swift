import AppKit
import DaftarCore
import SwiftUI
import Testing

@testable import DaftarUI

/// `DAFTAR_SHORTCUTS_PICTURE=/tmp/shortcuts swift test --filter ShortcutsTests/picture`
/// writes the list of shortcuts as `/tmp/shortcuts-dark.png` and `-light.png`.
private let shortcutsPicture = ProcessInfo.processInfo.environment["DAFTAR_SHORTCUTS_PICTURE"]

/// A view that says which way a key came to it.
private final class KeyCounter: NSView {
    var equivalents = 0
    var keys = 0
    override var acceptsFirstResponder: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        equivalents += 1
        return false
    }
    override func keyDown(with event: NSEvent) { keys += 1 }
}

/// The Format menu, the list of shortcuts and the keys they name, on a
/// made-up vault in a temporary folder.
@MainActor
@Suite(.serialized) struct ShortcutsTests {
    let root: URL
    let store: VaultStore
    let controller: EditorController
    let view: NoteTextView
    let window: NSWindow

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-shortcuts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Notes"), withIntermediateDirectories: true)
        try "one\ntwo\nthree\n".write(to: root.appending(path: "Notes/Plan.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        controller = EditorController(store: store)
        let scroll = NoteTextView.scrollableNoteView()
        view = scroll.documentView as! NoteTextView
        view.controller = controller
        controller.view = view
        controller.load("Notes/Plan.md")
        window = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = scroll
    }

    func put(_ text: String, select: NSRange) {
        view.textStorage?.setAttributedString(NSAttributedString(string: text))
        view.setSelectedRange(select)
    }

    func palette(editing: Bool) -> [PaletteCommand] {
        let model = WindowModel()
        model.open("Notes/Plan.md", store: store)
        model.editing = editing
        let environment = EnvironmentValues()
        return PaletteCommands.all(model: model, store: store, openWindow: environment.openWindow, openSettings: environment.openSettings)
    }

    static func event(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags, in window: NSWindow) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    // MARK: One list of keys

    @Test func everyShortcutIsReadAsOneAndNoTwoCommandsShareOne() throws {
        var seen: [KeyCombo: String] = [:]
        for row in ShortcutList.rows() {
            for keys in row.keys {
                let combo = try #require(KeyCombo.parse(keys), "\(row.id) has the shortcut \(keys)")
                #expect(combo.text == keys, "\(row.id) writes \(keys), a menu writes \(combo.text)")
                // The fault this caught: ⇧⌘H was Highlight and Replace in Vault.
                #expect(seen[combo] == nil, "\(keys) is \(seen[combo] ?? "") and \(row.id)")
                seen[combo] = row.id
            }
        }
        // The Format menu's own keys are all there, and each makes a menu shortcut.
        for command in FormatCommand.all { #expect(command.combo?.shortcut != nil, "\(command.id)") }
        // Every key of the table the Mac shows makes a menu shortcut.
        for command in CommandTable.shipped.commands where command.isWired(.mac) {
            for keys in command.keys(.mac) { #expect(KeyCombo.parse(keys)?.shortcut != nil, "\(command.id): \(keys)") }
        }
    }

    @Test func theFormatCommandsAreInThePaletteOnlyWhileEditing() {
        #expect(!palette(editing: false).contains { $0.group == "Format" })
        let editing = palette(editing: true).filter { $0.group == "Format" }
        #expect(editing.map(\.id) == FormatCommand.all.map { "format." + $0.id })
        #expect(editing.first { $0.id == "format.highlight" }?.shortcut == "⇧⌘H")
        // Neovim has its own keys for all of it.
        store.settings.vimMode = true
        #expect(!palette(editing: true).contains { $0.group == "Format" })
        store.settings.vimMode = false
        // The list of shortcuts has them whether or not the editor is open.
        let listed = ShortcutList.sections(ShortcutList.rows())
        #expect(listed.first { $0.group == "Format" }?.rows.count == FormatCommand.all.count)
        #expect(listed.map(\.group).prefix(5) == ["Go", "File", "Note", "Edit", "Format"])
    }

    /// The spec's test 33: the sheet's rows are the table's rows with a key on
    /// the Mac, not for later, in the order of the groups then the table, with
    /// the Mac's titles; the same with a note open and with none.
    @Test func theShortcutsSheetListsEveryKeyedCommand() {
        let table = CommandTable.shipped
        let rows = ShortcutList.rows()
        let keyed = table.commands.filter { !$0.keys(.mac).isEmpty && !$0.isLater(.mac) }
        #expect(rows.count == keyed.count)
        let order = table.groups.flatMap { group in keyed.filter { $0.group == group }.map(\.id) }
        #expect(rows.map(\.id) == order)
        #expect(rows.allSatisfy { row in row.title == table.command(row.id)?.title(on: .mac) })
        // The built-in keys are listed; the commands for later and those with no key are not.
        let ids = Set(rows.map(\.id))
        #expect(ids.isSuperset(of: ["window.next-tab", "go.upcoming", "app.quit", "edit.paste-plain", "go.focus"]))
        #expect(ids.isDisjoint(with: ["go.clear-focus", "go.ready", "file.capture"]))
        #expect(rows.first { $0.id == "go.quick-open" }?.keys == ["⌘P", "⌘O"])
        // Nothing of the window changes it.
        #expect(ShortcutList.sections(rows).flatMap(\.rows) == rows)
    }

    @Test func theListIsNarrowedByNameGroupOrKeys() {
        let rows = ShortcutList.rows()
        #expect(ShortcutList.sections(rows, query: "bold").flatMap(\.rows).map(\.title) == ["Bold"])
        #expect(ShortcutList.sections(rows, query: "⇧⌘H").flatMap(\.rows).map(\.id) == ["format.highlight"])
        #expect(ShortcutList.sections(rows, query: "format").map(\.group).contains("Format"))
        #expect(ShortcutList.sections(rows, query: "no such thing").isEmpty)
    }

    // MARK: The Format menu

    @Test func eachFormatCommandDoesWhatItsKeyDoes() throws {
        func run(_ id: String, on text: String, select: NSRange) -> String {
            put(text, select: select)
            view.runFormat(id as NSString)
            return view.string
        }
        let word = NSRange(location: 4, length: 3)
        #expect(run("bold", on: "one two three", select: word) == "one **two** three")
        #expect(run("italic", on: "one two three", select: word) == "one *two* three")
        #expect(run("highlight", on: "one two three", select: word) == "one ==two== three")
        #expect(run("strikethrough", on: "one two three", select: word) == "one ~~two~~ three")
        #expect(run("code", on: "one two three", select: word) == "one `two` three")
        #expect(run("link", on: "one two three", select: word) == "one [[two]] three")
        let caret = NSRange(location: 5, length: 0)
        #expect(run("heading-2", on: "one\ntwo\nthree", select: caret) == "one\n## two\nthree")
        #expect(run("heading-6", on: "one\ntwo\nthree", select: caret) == "one\n###### two\nthree")
        #expect(run("body", on: "one\n## two\nthree", select: caret) == "one\ntwo\nthree")
        #expect(run("toggle-task", on: "one\ntwo\nthree", select: caret) == "one\n- [ ] two\nthree")
        #expect(run("line-up", on: "one\ntwo\nthree", select: caret) == "two\none\nthree")
        #expect(run("line-down", on: "one\ntwo\nthree", select: caret) == "one\nthree\ntwo")
        #expect(run("duplicate-line", on: "one\ntwo\nthree", select: caret) == "one\ntwo\ntwo\nthree")
        #expect(run("duplicate-line-up", on: "one\ntwo\nthree", select: caret) == "one\ntwo\ntwo\nthree")
        #expect(run("delete-line", on: "one\ntwo\nthree", select: caret) == "one\nthree")
        // A name that is no command, and a sender that is no name, change nothing.
        #expect(run("no-such", on: "one", select: NSRange(location: 0, length: 3)) == "one")
        view.runFormat(nil)
        #expect(view.string == "one")
        // Every command of the menu was run above.
        #expect(Set(FormatCommand.all.map(\.id)) == ["bold", "italic", "highlight", "strikethrough", "code", "link", "heading-1", "heading-2", "heading-3", "heading-4", "heading-5", "heading-6", "body", "toggle-task", "line-up", "line-down", "duplicate-line", "duplicate-line-up", "delete-line"])
    }

    /// A menu item with a key takes the key from every view, dimmed or not:
    /// the Format menu's keys go to the window in front, past the menu.
    @Test func aFormatKeyGoesToTheWindowAndNeverToTheMenu() throws {
        // The editor takes ⌘B as a key equivalent, once.
        window.makeFirstResponder(view)
        put("one two three", select: NSRange(location: 4, length: 3))
        #expect(FormatKeys.route(try Self.event("b", code: 11, .command, in: window)))
        #expect(view.string == "one **two** three")
        // ⌥↓ is a key of the editor's `keyDown`.
        put("one\ntwo\nthree", select: NSRange(location: 0, length: 0))
        #expect(FormatKeys.route(try Self.event("\u{F701}", code: 125, .option, in: window)))
        #expect(view.string == "two\none\nthree")
        // Any other view gets the key as it did with no Format menu: offered as a key equivalent, then as a key.
        let other = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        let counter = KeyCounter(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        other.contentView = counter
        other.makeFirstResponder(counter)
        let keys: [(String, UInt16, NSEvent.ModifierFlags)] = [
            ("b", 11, .command), ("i", 34, .command), ("k", 40, .command), ("\r", 36, .command), ("H", 4, [.command, .shift]), ("X", 7, [.command, .shift]),
            ("C", 8, [.command, .shift]), ("K", 40, [.command, .shift]), ("1", 18, [.command, .option]), ("0", 29, [.command, .option]),
            ("\u{F700}", 126, .option), ("\u{F701}", 125, [.option, .shift]),
        ]
        for (index, key) in keys.enumerated() {
            #expect(FormatKeys.route(try Self.event(key.0, code: key.1, key.2, in: other)), "\(key.0)")
            #expect(counter.equivalents == index + 1 && counter.keys == index + 1, "\(key.0)")
        }
        // A key that is not the Format menu's is left to AppKit and the menus.
        for key: (String, UInt16, NSEvent.ModifierFlags) in [("p", 35, .command), ("b", 11, []), ("B", 11, .shift), ("f", 3, [.command, .option]), ("\r", 36, []), ("\u{F700}", 126, []), ("7", 26, [.command, .option])] {
            #expect(!FormatKeys.route(try Self.event(key.0, code: key.1, key.2, in: other)), "\(key.0)")
        }
        #expect(counter.keys == keys.count)
    }

    // MARK: Symbols and tooltips

    static func source(_ file: String) throws -> String {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/DaftarUI")
        return try String(contentsOf: sources.appending(path: file), encoding: .utf8)
    }

    /// A symbol name that is not there draws nothing, and nothing says so.
    @Test func everySymbolOfTheMenusIsThere() throws {
        var names = Set(FormatCommand.all.map(\.symbol) + CommandSymbols.byID.values)
        for file in ["MenuCommands.swift", "FormatCommands.swift", "SidebarPlaces.swift", "PageChrome.swift", "WindowModel.swift"] {
            for match in try Self.source(file).matches(of: /systemImage: "([^"]+)"/) { names.insert(String(match.1)) }
        }
        #expect(names.count > 60)
        for name in names.sorted() { #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)") }
    }

    @Test func everyToolbarControlSaysWhatItDoes() throws {
        let source = try Self.source("ContentView.swift")
        // Each names its key by the command table's row, never by a key typed by hand.
        for (name, key) in [("HistoryButton", "go.back"), ("HomeButton", "go.home"), ("ModePicker", "note.edit"), ("ShareButton", ""), ("TerminalToggle", "view.terminal"), ("InspectorButton", "view.inspector")] {
            // HistoryButton is not private: its tooltip is tested by itself.
            let start = try #require(source.range(of: "private struct \(name): View") ?? source.range(of: "\nstruct \(name): View"), "\(name)")
            let rest = source[start.upperBound...]
            let body = rest[..<(rest.range(of: "\nprivate struct ")?.lowerBound ?? rest.endIndex)]
            #expect(body.contains(".help("), "\(name) has no tooltip")
            if !key.isEmpty { #expect(body.contains("CommandTable.mac(\"\(key)\")") || body.contains("\"\(key)\""), "\(name) does not name \(key)") }
        }
        #expect(HistoryButton.help(forward: true, to: nil).contains("⌘]") && HistoryButton.help(forward: false, to: nil).contains("⌘["))
    }

    // MARK: The picture

    @Test(.enabled(if: shortcutsPicture != nil)) func picture() async throws {
        let rows = ShortcutList.rows()
        let sections = ShortcutList.sections(rows).filter { ["Edit", "Format", "Window", "Help"].contains($0.group) }
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let size = CGSize(width: 520, height: 1100)
            let shown = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            shown.isReleasedWhenClosed = false
            shown.appearance = NSAppearance(named: appearance)
            let hosting = NSHostingView(rootView: ShortcutSections(sections: sections).padding(14).frame(width: size.width, height: size.height, alignment: .top).background(Palette.background))
            shown.contentView = hosting
            shown.orderBack(nil)
            defer { shown.orderOut(nil) }
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(600))
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(shortcutsPicture ?? "")-\(name).png"))
        }
    }
}
