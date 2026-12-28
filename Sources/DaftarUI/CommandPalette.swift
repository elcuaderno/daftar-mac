import AppKit
import DaftarCore
import SwiftUI

/// One command of the palette (⇧⌘P, or `>` in Quick Open), which
/// `LauncherView` lists: a row of the command table, or a command made
/// from the vault (Switch to Vault: Work).
struct PaletteCommand: Identifiable {
    /// The table's id; a made command's is `<pattern>:<what>` (`vault:/path`).
    var id: String
    var title: String
    var group: String
    var symbol: String
    /// The colour of the command's kind. The panel's rows are quiet and draw
    /// every icon in one colour; a list that groups commands by colour reads this.
    var color: Color
    var shortcut = ""
    /// Words the palette matches too: `pull` finds Sync Now.
    var aliases: [String] = []
    /// A toggle's state, which the row says as "On" or "Off"; nil for any other command.
    var on: Bool?
    var run: () -> Void
}

/// What a palette command acts on: the window, the vault and the scenes.
@MainActor
struct PaletteContext {
    var model: WindowModel
    var store: VaultStore
    var openWindow: OpenWindowAction
    var openSettings: OpenSettingsAction

    /// The note on screen, not a page.
    var note: String? { model.showsPage ? nil : model.path }
    /// The note on screen is text, and the vault can be written.
    var writesText: Bool { model.showsText && !store.readOnly }
}

/// A command the palette can run now: what it does, and a toggle's state.
struct PaletteAction {
    var on: Bool?
    var run: @MainActor () -> Void

    init(on: Bool? = nil, _ run: @escaping @MainActor () -> Void) {
        self.on = on
        self.run = run
    }
}

/// Every command the palette offers for the window: each row of the command
/// table the Mac has, with its title, key and aliases from the table, then
/// the commands made from the vault.
@MainActor
enum PaletteCommands {
    typealias Handler = @MainActor (PaletteContext) -> PaletteAction?

    /// The colour of a group's rows.
    static func color(_ group: String) -> Color {
        switch group {
        case "Go": Palette.accent
        case "File": Palette.green
        case "Note": Palette.yellow
        case "Edit": Palette.aqua
        case "Format": Palette.pink
        case "Structure": Palette.blue
        case "View": Palette.purple
        default: Palette.muted
        }
    }

    static func all(model: WindowModel, store: VaultStore, openWindow: OpenWindowAction, openSettings: OpenSettingsAction) -> [PaletteCommand] {
        let context = PaletteContext(model: model, store: store, openWindow: openWindow, openSettings: openSettings)
        var out: [PaletteCommand] = []
        for command in CommandTable.shipped.commands where command.isWired(.mac) {
            guard let handler = handlers[command.id], let action = handler(context) else { continue }
            if model.showsImage, textOnly.contains(command.id) { continue }
            let title = command.id == "go.periodic-note" ? command.title(for: store.periodic.period) : command.title(on: .mac)
            out.append(PaletteCommand(
                id: command.id, title: title, group: command.group, symbol: CommandSymbols.of(command.id), color: color(command.group),
                shortcut: command.key, aliases: command.aliases, on: action.on, run: action.run))
        }
        return out + vaults(store: store) + areas(model: model, store: store)
    }

    /// The commands that read, edit, speak or print a note's text: not for a picture.
    static let textOnly: Set<String> = [
        "edit.translate", "edit.read-aloud", "note.export-pdf", "edit.assistant", "note.history", "note.edit", "edit.find", "note.extract",
        "edit.copy-block-link", "structure.sort-tasks", "structure.rename-heading", "structure.section-up", "structure.section-down",
        "edit.select-next", "edit.select-all-occurrences",
    ]

    /// [action] when [condition] holds, else nil: the command is not offered here.
    private static func when(_ condition: Bool, on: Bool? = nil, _ action: @escaping @MainActor () -> Void) -> PaletteAction? {
        condition ? PaletteAction(on: on, action) : nil
    }

    /// What each command of the table does, by its id. Every id the Mac has
    /// is here (`CommandTableAppTests.theAppWiresEveryCommandItHas`); a
    /// handler gives nil where the command does not act now.
    static let handlers: [String: Handler] = {
        var map: [String: Handler] = [
            // Go
            "go.back": { c in when(c.model.canGoBack) { c.model.goBack() } },
            "go.forward": { c in when(c.model.canGoForward) { c.model.goForward() } },
            "go.inbox": { c in when(c.store.root != nil) { c.model.open(.inbox, store: c.store) } },
            "go.today": { c in PaletteAction { c.model.open(.today, store: c.store) } },
            "go.upcoming": { c in PaletteAction { c.model.open(.upcoming, store: c.store) } },
            "go.tasks": { c in PaletteAction { c.model.open(.tasks, store: c.store) } },
            "go.job-search": { c in PaletteAction { c.model.open(.jobSearch, store: c.store) } },
            "go.review": { c in when(c.store.root != nil) { c.model.open(.review, store: c.store) } },
            "go.ready": { c in PaletteAction { c.model.open(.ready, store: c.store) } },
            "go.waiting": { c in PaletteAction { c.model.open(.waiting, store: c.store) } },
            "go.board": { c in PaletteAction { c.model.open(.board, store: c.store) } },
            "go.epics": { c in PaletteAction { c.model.open(.epics, store: c.store) } },
            "go.weekly-review": { c in when(c.store.root != nil) { c.model.openWeeklyReview(store: c.store) } },
            "go.review-cards": { c in PaletteAction { c.model.open(.reviewCards, store: c.store) } },
            "go.trackers": { c in when(c.store.root != nil) { c.model.open(.trackers, store: c.store) } },
            "go.dates-ahead": { c in when(c.store.root != nil) { c.model.open(.datesAhead, store: c.store) } },
            "go.shopping-list": { c in when(c.store.settings.shoppingNote != nil) { c.model.open(.shopping, store: c.store) } },
            "go.focus": { c in when(!c.store.areas.isEmpty) { c.model.tabs?.focusMenuRequests += 1 } },
            "go.clear-focus": { c in when(c.model.focus != nil) { c.model.setFocus(nil, store: c.store) } },
            "go.updates": { c in when(c.store.root != nil) { c.model.open(.updates, store: c.store) } },
            "go.home": { c in PaletteAction { c.model.goHome() } },
            "go.periodic-note": { c in when(c.model.canOpenPeriodicNote(store: c.store)) { c.model.openPeriodicNote(store: c.store) } },
            "go.previous-period": { c in
                c.model.periodicNeighbour(-1, store: c.store).map { path in PaletteAction { c.model.open(path, store: c.store) } }
            },
            "go.next-period": { c in
                c.model.periodicNeighbour(1, store: c.store).map { path in PaletteAction { c.model.open(path, store: c.store) } }
            },
            "go.random-note": { c in when(c.store.root != nil) { c.model.openRandomNote(store: c.store) } },
            "go.quick-open": { c in PaletteAction { c.model.openSwitcher() } },
            "go.command-palette": { c in PaletteAction { c.model.palette = true } },
            // The reader's `f` and `F`, which nothing else names.
            "go.link-hints": { c in when(c.model.showsText && !c.model.editing) { c.model.linkHints(newTab: false) } },
            "go.link-hints-tab": { c in when(c.model.showsText && !c.model.editing) { c.model.linkHints(newTab: true) } },
            // File
            "file.new-note": { c in when(!c.store.readOnly) { c.model.fileAction = .newNote(folder: c.model.currentFolder) } },
            "file.new-task": { c in when(!c.store.readOnly && c.store.root != nil) { c.model.newTask(store: c.store) } },
            "file.plan-day": { c in when(!c.store.readOnly && c.store.root != nil) { c.model.planDay = true } },
            "file.review-late": { c in when(!c.store.readOnly && c.store.root != nil) { c.model.reviewLate(store: c.store) } },
            "file.new-folder": { c in when(!c.store.readOnly) { c.model.fileAction = .newFolder(parent: c.model.currentFolder) } },
            "file.capture": { c in when(!c.store.readOnly) { QuickCaptureController.shared.show() } },
            "file.open-scratchpad": { c in when(c.store.root != nil) { c.model.openScratchpad(store: c.store) } },
            "file.new-tab": { c in
                when(c.store.root != nil) { c.model.openTab(c.store.settings.newTab == .note ? c.note : nil, store: c.store) }
            },
            "file.reopen-tab": { c in when(c.model.tabs?.canReopen == true) { c.model.tabs?.reopenClosed(store: c.store) } },
            "file.close-tab": { c in PaletteAction { c.model.closeTab() } },
            "file.new-window": { c in PaletteAction { c.openWindow(id: "main") } },
            "file.open-vault": { c in PaletteAction { chooseVault(c.store) } },
            "file.forget-vault": { c in when(c.store.listedVaults.contains { !$0.inUse }) { askToForgetOne(store: c.store) } },
            // A read-only vault's sync is a pull: it shows Pull Now and no Sync Now.
            "file.sync": { c in when(c.store.isRepository && !c.store.readOnly) { Task { await c.store.sync() } } },
            "file.pull": { c in when(c.store.isRepository) { Task { await c.store.pull() } } },
            "file.conflicts": { c in when(c.store.rebasing) { c.model.conflicts = true } },
            // Note
            "note.edit": { c in when(c.model.showsText && !c.store.readOnly, on: c.model.editing) { c.model.editing.toggle() } },
            "note.bookmark": { c in
                c.note.flatMap { note in when(!c.store.readOnly, on: c.store.bookmarks.contains(note)) { c.store.toggleBookmark(note) } }
            },
            "note.rename": { c in c.note.flatMap { note in when(!c.store.readOnly) { c.model.fileAction = .rename(note) } } },
            "note.move": { c in c.note.flatMap { note in when(!c.store.readOnly) { c.model.fileAction = .move(note) } } },
            "note.extract": { c in
                when(c.writesText) {
                    if !c.model.editing { c.model.editing = true }
                    DispatchQueue.main.async { NSApp.sendAction(#selector(NoteTextView.extractSelection(_:)), to: nil, from: nil) }
                }
            },
            "note.set-icon": { c in c.note.flatMap { note in when(!c.store.readOnly) { c.model.iconTarget = IconTarget(path: note, folder: false) } } },
            "note.trash": { c in c.note.flatMap { note in when(!c.store.readOnly) { c.model.trash(note, store: c.store) } } },
            "note.history": { c in when(c.model.showsText && c.store.isRepository) { c.model.history = true } },
            "note.graph": { c in when(c.store.root != nil) { c.model.graph = true } },
            "note.copy-link": { c in when(c.note != nil) { c.model.copyLink() } },
            "note.copy-path": { c in when(c.note != nil) { c.model.copyPath() } },
            "note.reveal": { c in when(c.note != nil) { c.model.showInFinder(store: c.store) } },
            "note.open-obsidian": { c in c.note.map { note in PaletteAction { openInObsidian(note, store: c.store) } } },
            "note.export-pdf": { c in when(c.model.showsText) { c.model.exportPDF(store: c.store) } },
            "note.mark-verified": { c in
                c.note.flatMap { note in when(c.store.index.concept(of: note) != nil && !c.store.readOnly) { Task { await c.store.markVerified(note) } } }
            },
            // Edit
            "edit.copy-block-link": { c in when(c.model.showsText) { c.model.copyBlockLink(store: c.store) } },
            "edit.find": { c in when(c.model.showsText || c.model.showsBoard) { c.model.find(.showFindInterface) } },
            "edit.find-next": { c in when(c.model.showsText) { c.model.find(.nextMatch) } },
            "edit.find-previous": { c in when(c.model.showsText) { c.model.find(.previousMatch) } },
            "edit.search-vault": { c in when(c.store.root != nil) { c.model.searchRequests += 1 } },
            "edit.replace-vault": { c in when(c.store.root != nil && !c.store.readOnly) { c.model.vaultReplace = ReplaceTarget(folder: "") } },
            "edit.rename-tag": { c in
                c.model.tagToRename(store: c.store).flatMap { tag in when(!c.store.readOnly) { c.model.tagRename = TagTarget(tag: tag) } }
            },
            "edit.select-next": { c in
                when(c.writesText) { inEditor(c.model) { NSApp.sendAction(#selector(NoteTextView.selectNextOccurrence(_:)), to: nil, from: nil) } }
            },
            "edit.select-all-occurrences": { c in
                when(c.writesText) { inEditor(c.model) { NSApp.sendAction(#selector(NoteTextView.selectAllOccurrences(_:)), to: nil, from: nil) } }
            },
            "edit.format-note": { c in when(c.model.canFormat && !c.store.readOnly) { c.model.formatNote(store: c.store) } },
            "edit.fix-vault": { c in when(c.store.root != nil && !c.store.readOnly) { c.store.checks.fixAll() } },
            "edit.translate": { c in when(c.model.showsText) { c.model.translate(store: c.store) } },
            "edit.read-aloud": { c in
                when(c.model.showsText || ReadAloud.shared.isSpeaking, on: ReadAloud.shared.isSpeaking) { c.model.readAloud() }
            },
            "edit.assistant": { c in when(c.model.showsText) { c.model.assistant = true } },
            // Structure
            "structure.rename-heading": { c in when(c.writesText) { c.model.renameHeading(store: c.store) } },
            "structure.section-up": { c in when(c.writesText) { c.model.moveSection(up: true, store: c.store) } },
            "structure.section-down": { c in when(c.writesText) { c.model.moveSection(up: false, store: c.store) } },
            "structure.sort-headings": { c in when(c.writesText) { c.model.sortHeadings(store: c.store) } },
            "structure.sort-tasks": { c in when(c.writesText) { c.model.sortTasks(store: c.store) } },
            // View
            "view.inspector": { c in when(!c.model.showsPage, on: c.model.inspector) { c.model.inspector.toggle() } },
            "view.terminal": { c in PaletteAction(on: c.model.terminal) { c.model.terminal.toggle() } },
            "view.problems": { c in when(c.store.root != nil, on: c.model.problems) { c.model.toggleProblems(store: c.store) } },
            "view.split": { c in when(!c.model.showsPage, on: c.model.isSplit) { c.model.toggleSplit() } },
            "view.other-pane": { c in when(!c.model.showsPage && c.model.isSplit) { c.model.focusOtherPane() } },
            "view.hidden-files": { c in PaletteAction(on: c.store.settings.showHidden) { c.store.settings.showHidden.toggle() } },
            "view.typewriter": { c in PaletteAction(on: c.store.settings.typewriter) { c.store.settings.typewriter.toggle() } },
            "view.focus-mode": { c in PaletteAction(on: c.store.settings.focusMode) { c.store.settings.focusMode.toggle() } },
            "view.spelling": { c in PaletteAction(on: c.store.settings.spellCheck) { c.store.settings.spellCheck.toggle() } },
            "view.zoom-in": { c in PaletteAction { c.model.zoom("in", store: c.store) } },
            "view.zoom-out": { c in PaletteAction { c.model.zoom("out", store: c.store) } },
            "view.actual-size": { c in PaletteAction { c.model.zoom("actual", store: c.store) } },
            "view.zoom-fit": { c in when(c.model.showsImage) { c.model.zoomImage("fit") } },
            // Window
            "window.next-tab": { c in when((c.model.tabs?.tabs.count ?? 1) > 1) { c.model.tabs?.step(1) } },
            "window.previous-tab": { c in when((c.model.tabs?.tabs.count ?? 1) > 1) { c.model.tabs?.step(-1) } },
            "window.close-other-tabs": { c in when((c.model.tabs?.tabs.count ?? 1) > 1) { c.model.tabs?.closeOthers(than: c.model) } },
            "window.move-tab": { c in
                when((c.model.tabs?.tabs.count ?? 1) > 1) { c.model.tabs?.moveToNewWindow(c.model) { c.openWindow(id: "main") } }
            },
            "window.merge": { c in when(WindowTabs.all.count > 1) { c.model.tabs?.mergeAll() } },
            // Help and the app
            "help.shortcuts": { c in PaletteAction { c.model.shortcuts = true } },
            "help.github": { _ in PaletteAction { NSWorkspace.shared.open(HelpCommands.page) } },
            "app.settings": { c in PaletteAction { c.openSettings() } },
        ]
        // The Format menu's commands, while the plain editor of a note is open: Neovim has its own keys.
        for command in FormatCommand.all {
            map["format." + command.id] = { c in
                when(c.model.editing && c.model.showsText && !c.store.settings.vimMode && !c.store.readOnly) {
                    inEditor(c.model) { FormatCommand.send(command.id) }
                }
            }
        }
        return map
    }()

    /// [action] once the editor is open and has the focus.
    static func inEditor(_ model: WindowModel, _ action: @escaping @MainActor () -> Void) {
        if !model.editing { model.editing = true }
        DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
    }

    /// The commands that match [query] by title, then alias, then words,
    /// best first; with no query, the ones used last, then the rest in their
    /// groups. A [recent] id from before the table is read as its new id.
    static func filter(_ commands: [PaletteCommand], _ query: String, recent: [String]) -> [(command: PaletteCommand, positions: [Int])] {
        let recent = recent.compactMap { CommandTable.shipped.recentID($0) }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            let used = recent.compactMap { id in commands.first { $0.id == id } }
            let rest = commands.filter { !recent.contains($0.id) }
            return (used + rest).map { ($0, []) }
        }
        return commands.enumerated().compactMap { offset, command -> (PaletteCommand, Fuzzy.Match, Int)? in
            CommandTable.match(trimmed, title: command.title, aliases: command.aliases).map { (command, $0, offset) }
        }
        .sorted { a, b in
            let boost = { (id: String) in recent.contains(id) ? 3 : 0 }
            let x = a.1.score + boost(a.0.id), y = b.1.score + boost(b.0.id)
            return x != y ? x > y : a.2 < b.2
        }
        .map { ($0.0, $0.1.positions) }
    }
}

extension WindowModel {
    /// Close Tab (⌘W): the tab in front, or the window with one tab.
    func closeTab() {
        if let tabs, tabs.tabs.count > 1 { tabs.close(self) } else { NSApp.keyWindow?.performClose(nil) }
    }

    /// Copy Note Path: the note's path in the vault, on the pasteboard.
    func copyPath() {
        guard !showsPage, let note = path else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(note, forType: .string)
    }

    /// The tag Rename Tag… renames: the one the sidebar's search shows
    /// (`#tag`), else the open note's first.
    func tagToRename(store: VaultStore) -> String? {
        let query = self.query.trimmingCharacters(in: .whitespaces)
        if query.hasPrefix("#"), query.count > 1 {
            let tag = String(query.dropFirst())
            if store.index.tags[tag] != nil { return tag }
        }
        guard !showsPage, let note = path else { return nil }
        return store.index.notes[note]?.parsed.tags.first
    }

    /// Zoom In, Zoom Out and Zoom to Actual Size ("in", "out", "actual"):
    /// the picture on screen, else the text, under the same title.
    func zoom(_ command: String, store: VaultStore) {
        if showsImage { return zoomImage(command) }
        switch command {
        case "in": store.settings.textSize = min(store.settings.textSize + 1, 28)
        case "out": store.settings.textSize = max(store.settings.textSize - 1, 10)
        default: store.settings.textSize = AppSettings.defaultTextSize
        }
    }

    /// Open Today's Note acts: always in a vault that can be written; in a
    /// read-only one only when the note is there, since it cannot be made.
    func canOpenPeriodicNote(store: VaultStore, today: Day = .today()) -> Bool {
        guard store.root != nil else { return false }
        return !store.readOnly || store.index.files.contains(store.periodic.path(for: today))
    }
}

/// File › Forget Vault…: which vault to take out of the list, then the
/// question `askToForget` asks.
@MainActor
func askToForgetOne(store: VaultStore) {
    let vaults = store.listedVaults.filter { !$0.inUse }
    guard !vaults.isEmpty else { return }
    let alert = NSAlert()
    alert.messageText = "Forget a Vault"
    alert.informativeText = "The vault is taken out of Daftar's list. Its folder and notes are not touched."
    let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
    menu.addItems(withTitles: vaults.map(\.name))
    alert.accessoryView = menu
    alert.addButton(withTitle: "Forget…")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn, menu.indexOfSelectedItem >= 0 else { return }
    askToForget(vaults[menu.indexOfSelectedItem], store: store)
}
