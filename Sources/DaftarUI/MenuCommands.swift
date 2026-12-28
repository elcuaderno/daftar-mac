import AppKit
import DaftarCore
import SwiftUI

/// The menu bar (`docs/specs/redesign.md` in daftar-linux, section 9.1): File,
/// Edit, Format, View, Note, Go, Window and Help, every item a row of the
/// command table (`TableCommand`), with the table's title and key. Format
/// stands in Apple's place as the `.textFormatting` group; Note and Go are
/// `CommandMenu`s, which SwiftUI always puts after View, in the order
/// they are declared, and has no placement for. Moving Note before View
/// with AppKit does not hold: SwiftUI puts the menus back in its order
/// at its next update of the menu bar. The
/// items AppKit owns (About, Settings…, Quit, Close, Enter Full Screen, Show
/// Sidebar, Paste and Match Style) keep AppKit's titles and keys; About opens
/// the app's own window (`AboutCommands`).
///
/// The menus read the focused window and the vault here, not in the app's
/// `body`: read there, every note opened, every Read or Edit and every file
/// that changed made SwiftUI work out the app's scenes again and give each
/// open window its root view again -- about 65 ms for each tab at each new
/// tab, and the same at each of those changes.
struct AppCommands: Commands {
    var store: VaultStore
    @FocusedValue(\.window) private var focusedWindow
    /// The window the menu commands act on: the focused one, or else the one
    /// last in front. SwiftUI's focused value is empty while no Daftar window
    /// holds the focus -- after a sheet closes, or with a panel in front --
    /// and every command, ⌘P among them, would turn grey with nothing to do.
    private var window: WindowModel? { focusedWindow ?? ActiveWindow.shared.model }

    var body: some Commands {
        // One group: a builder on the runner's Swift takes ten items at most.
        Group {
            FileCommands(window: window, store: store)
            EditCommands(window: window, store: store)
            ViewCommands(window: window, store: store)
            FormatCommands(window: window, store: store)
            NoteCommands(window: window, store: store)
            GoCommands(window: window, store: store)
            WindowCommands(window: window)
            HelpCommands(window: window)
            AboutCommands()
        }
        // ⌘P is Open Quickly, as in Obsidian; nothing here prints.
        CommandGroup(replacing: .printItem) {}
    }
}

/// What a creation command's tooltip says in a read-only vault (10.1).
let readOnlyHelp = "This vault is read-only (daftar.readonly)."

/// File: creation, tabs and windows, the vaults and the sync. The note's own
/// commands are the Note menu's; Close is AppKit's, which closes the tab in front (`TabClose`).
struct FileCommands: Commands {
    var window: WindowModel?
    var store: VaultStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            let readOnly = store.readOnly
            Group {
                TableCommand(id: "file.new-note") { window?.fileAction = .newNote(folder: window?.currentFolder ?? "") }
                    .disabled(window == nil || readOnly)
                TableCommand(id: "file.new-task") { window?.newTask(store: store) }
                    .disabled(window == nil || store.root == nil || readOnly)
                TableCommand(id: "file.plan-day") { window?.planDay = true }
                    .disabled(window == nil || store.root == nil || readOnly)
                TableCommand(id: "file.review-late") { window?.reviewLate(store: store) }
                    .disabled(window == nil || store.root == nil || readOnly)
                TableCommand(id: "file.new-folder") { window?.fileAction = .newFolder(parent: window?.currentFolder ?? "") }
                    .disabled(window == nil || readOnly)
                TableCommand(id: "file.capture") { QuickCaptureController.shared.show() }
                    .disabled(readOnly)
            }
            .help(readOnly ? readOnlyHelp : "")
            Divider()
            TableCommand(id: "file.new-tab") {
                let note = store.settings.newTab == .note && window?.showsPage != true ? window?.path : nil
                window?.openTab(note, store: store)
            }
            .disabled(window == nil || store.root == nil)
            TableCommand(id: "file.new-window") { openWindow(id: "main") }
            TableCommand(id: "file.reopen-tab") { window?.tabs?.reopenClosed(store: store) }
                .disabled(window?.tabs?.canReopen != true)
            Divider()
            TableCommand(id: "file.open-scratchpad") { window?.openScratchpad(store: store) }
                .disabled(window == nil || store.root == nil)
            TableCommand(id: "file.open-vault") { chooseVault(store) }
            // The vaults this Mac knows, the one in use marked, a missing one off, then Forget Vault….
            Menu("Switch Vault") {
                ForEach(store.listedVaults) { vault in
                    Toggle(vault.missing ? "\(vault.name) (missing)" : vault.name, isOn: Binding { vault.inUse } set: { _ in
                        store.open(URL(filePath: vault.path))
                    })
                    .disabled(vault.missing || vault.inUse)
                }
                Divider()
                TableCommand(id: "file.forget-vault") { askToForgetOne(store: store) }
                    .disabled(!store.listedVaults.contains { !$0.inUse })
            }
            Divider()
            // A read-only vault's sync is a pull.
            if store.readOnly {
                TableCommand(id: "file.pull") { Task { await store.pull() } }
                    .disabled(!store.isRepository)
            } else {
                TableCommand(id: "file.sync") { Task { await store.sync() } }
                    .disabled(!store.isRepository)
            }
            TableCommand(id: "file.conflicts") { window?.conflicts = true }
                .disabled(!store.rebasing || window == nil)
        }
    }
}

/// Edit: after AppKit's Undo to Select All and Paste and Match Style, the
/// block link, Find, the many cursors, Format Note and the language commands.
struct EditCommands: Commands {
    var window: WindowModel?
    var store: VaultStore

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            TableCommand(id: "edit.copy-block-link") { window?.copyBlockLink(store: store) }
                .disabled(window?.showsText != true)
            Divider()
            Menu("Find") {
                TableCommand(id: "edit.find") { window?.find(.showFindInterface) }
                    .disabled(window?.showsText != true && window?.showsBoard != true)
                TableCommand(id: "edit.find-next") { window?.find(.nextMatch) }
                    .disabled(window?.showsText != true)
                TableCommand(id: "edit.find-previous") { window?.find(.previousMatch) }
                    .disabled(window?.showsText != true)
                Divider()
                TableCommand(id: "edit.search-vault") { window?.searchRequests += 1 }
                    .disabled(window == nil || store.root == nil)
                TableCommand(id: "edit.replace-vault") { window?.vaultReplace = ReplaceTarget(folder: "") }
                    .disabled(window == nil || store.root == nil || store.readOnly)
                TableCommand(id: "edit.rename-tag") {
                    if let window, let tag = window.tagToRename(store: store) { window.tagRename = TagTarget(tag: tag) }
                }
                .disabled(window?.tagToRename(store: store) == nil || store.readOnly)
            }
            TableCommand(id: "edit.select-next") { NSApp.sendAction(#selector(NoteTextView.selectNextOccurrence(_:)), to: nil, from: nil) }
                .disabled(window?.editing != true || window?.showsPage == true)
            TableCommand(id: "edit.select-all-occurrences") { NSApp.sendAction(#selector(NoteTextView.selectAllOccurrences(_:)), to: nil, from: nil) }
                .disabled(window?.editing != true || window?.showsPage == true)
            Divider()
            TableCommand(id: "edit.format-note") { window?.formatNote(store: store) }
                .disabled(window?.canFormat != true || store.readOnly)
            TableCommand(id: "edit.fix-vault") { store.checks.fixAll() }
                .disabled(store.root == nil || store.readOnly)
            Divider()
            TableCommand(id: "edit.translate") { window?.translate(store: store) }
                .disabled(window?.showsText != true)
            TableCommand(id: "edit.read-aloud", on: ReadAloud.shared.isSpeaking) { window?.readAloud() }
                .disabled(!ReadAloud.shared.isSpeaking && window?.showsText != true)
            TableCommand(id: "edit.assistant") { window?.assistant = true }
                .disabled(window?.showsText != true)
        }
    }
}

/// The Note menu: the commands on the note on screen, each off when no note is.
struct NoteCommands: Commands {
    var window: WindowModel?
    var store: VaultStore

    var body: some Commands {
        let path = window?.showsPage == true ? nil : window?.path
        let none = path == nil
        let readOnly = store.readOnly
        CommandMenu("Note") {
            TableCommand(id: "note.edit", on: window?.editing == true) { window?.editing.toggle() }
                .disabled(window?.showsText != true || readOnly)
            TableCommand(id: "note.bookmark", on: path.map { store.bookmarks.contains($0) } == true) {
                if let path { store.toggleBookmark(path) }
            }
            .disabled(none || readOnly)
            Divider()
            Group {
                TableCommand(id: "note.rename") { if let path { window?.fileAction = .rename(path) } }
                    .disabled(none || readOnly)
                TableCommand(id: "note.move") { if let path { window?.fileAction = .move(path) } }
                    .disabled(none || readOnly)
                TableCommand(id: "note.extract") { NSApp.sendAction(#selector(NoteTextView.extractSelection(_:)), to: nil, from: nil) }
                    .disabled(window?.editing != true || none)
                TableCommand(id: "note.set-icon") { if let path { window?.iconTarget = IconTarget(path: path, folder: false) } }
                    .disabled(none || readOnly)
                TableCommand(id: "note.trash") { if let path { window?.trash(path, store: store) } }
                    .disabled(none || readOnly)
            }
            Divider()
            TableCommand(id: "note.history") { window?.history = true }
                .disabled(window?.showsText != true || !store.isRepository)
            TableCommand(id: "note.graph") { window?.graph = true }
                .disabled(none)
            Divider()
            Group {
                TableCommand(id: "note.copy-link") { window?.copyLink() }
                    .disabled(none)
                TableCommand(id: "note.copy-path") { window?.copyPath() }
                    .disabled(none)
                TableCommand(id: "note.reveal") { window?.showInFinder(store: store) }
                    .disabled(none)
                TableCommand(id: "note.open-obsidian") { if let path { openInObsidian(path, store: store) } }
                    .disabled(none)
                TableCommand(id: "note.export-pdf") { window?.exportPDF(store: store) }
                    .disabled(window?.showsText != true)
            }
            if let path, store.index.concept(of: path) != nil {
                Divider()
                TableCommand(id: "note.mark-verified") { Task { await store.markVerified(path) } }
                    .disabled(readOnly)
            }
        }
    }
}

/// View: after AppKit's Show Sidebar, the window's panels, the split, how
/// the editor shows the note, and the zoom of the text or the picture.
struct ViewCommands: Commands {
    var window: WindowModel?
    var store: VaultStore

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            TableCommand(id: "view.inspector", on: window?.inspector == true) { window?.inspector.toggle() }
                .disabled(window == nil || window?.showsPage == true)
            TableCommand(id: "view.terminal", on: window?.terminal == true) { window?.terminal.toggle() }
                .disabled(window == nil)
            TableCommand(id: "view.problems", on: window?.problems == true) { window?.toggleProblems(store: store) }
                .disabled(window == nil || store.root == nil)
            Divider()
            TableCommand(id: "view.split", on: window?.isSplit == true) { window?.toggleSplit() }
                .disabled(window == nil || window?.showsPage == true)
            TableCommand(id: "view.other-pane") { window?.focusOtherPane() }
                .disabled(window?.isSplit != true || window?.showsPage == true)
            Divider()
            let settings = store.settings
            TableCommand(id: "view.hidden-files", on: settings.showHidden) { settings.showHidden.toggle() }
            TableCommand(id: "view.typewriter", on: settings.typewriter) { settings.typewriter.toggle() }
            TableCommand(id: "view.focus-mode", on: settings.focusMode) { settings.focusMode.toggle() }
            TableCommand(id: "view.spelling", on: settings.spellCheck) { settings.spellCheck.toggle() }
            Divider()
            // On a picture the same keys zoom the picture, as in Preview.
            TableCommand(id: "view.zoom-in") { zoom("in") }
            TableCommand(id: "view.zoom-out") { zoom("out") }
            TableCommand(id: "view.actual-size") { zoom("actual") }
            TableCommand(id: "view.zoom-fit") { window?.zoomImage("fit") }
                .disabled(window?.showsImage != true)
        }
    }

    private func zoom(_ command: String) {
        if let window { window.zoom(command, store: store) } else if command != "actual" {
            store.settings.textSize = command == "in" ? min(store.settings.textSize + 1, 28) : max(store.settings.textSize - 1, 10)
        }
    }
}

/// Go: back and forward, the places in the sidebar's order with their
/// numbers, the Tasks views, the periodic notes and the panels that find.
/// A title drops its leading "Go to ", since the menu's name says it.
struct GoCommands: Commands {
    var window: WindowModel?
    var store: VaultStore

    private func go(_ id: String, to place: Destination) -> some View {
        TableCommand(id: id, title: CommandTable.mac(id).goMenuTitle) { window?.open(place, store: store) }
            .disabled(window == nil || store.root == nil)
    }

    var body: some Commands {
        CommandMenu("Go") {
            TableCommand(id: "go.back") { window?.goBack() }
                .disabled(!(window?.canGoBack ?? false))
            TableCommand(id: "go.forward") { window?.goForward() }
                .disabled(!(window?.canGoForward ?? false))
            Divider()
            Group {
                go("go.inbox", to: .inbox)
                go("go.today", to: .today)
                go("go.upcoming", to: .upcoming)
                go("go.tasks", to: .tasks)
                go("go.job-search", to: .jobSearch)
                go("go.review", to: .review)
            }
            Divider()
            Group {
                go("go.ready", to: .ready)
                go("go.waiting", to: .waiting)
                go("go.board", to: .board)
                go("go.epics", to: .epics)
                go("go.weekly-review", to: .weeklyReview)
                go("go.review-cards", to: .reviewCards)
            }
            Divider()
            Group {
                go("go.trackers", to: .trackers)
                go("go.dates-ahead", to: .datesAhead)
                if store.settings.shoppingNote != nil { go("go.shopping-list", to: .shopping) }
            }
            // The focus, in a vault with areas (`docs/specs/redesign.md`, 6.1).
            if !store.areas.isEmpty {
                Divider()
                TableCommand(id: "go.focus") { window?.tabs?.focusMenuRequests += 1 }
                    .disabled(window == nil)
                TableCommand(id: "go.clear-focus") { if let window { window.setFocus(nil, store: store) } }
                    .disabled(window?.focus == nil)
                if let tabs = window?.tabs {
                    Menu("Focus") {
                        ForEach(store.areas.list) { area in
                            Button("Focus on \(area.name)") { tabs.setFocus(.area(area.id), store: store) }
                        }
                        Button("Focus on No Area") { tabs.setFocus(AreaScope.none, store: store) }
                    }
                }
            }
            Divider()
            Group {
                TableCommand(id: "go.home") { window?.goHome() }
                    .disabled(window == nil || window?.showsHome == true)
                TableCommand(id: "go.periodic-note", title: CommandTable.mac("go.periodic-note").title(for: store.periodic.period)) {
                    window?.openPeriodicNote(store: store)
                }
                .disabled(window?.canOpenPeriodicNote(store: store) != true)
                TableCommand(id: "go.previous-period") {
                    if let window, let path = window.periodicNeighbour(-1, store: store) { window.open(path, store: store) }
                }
                .disabled(window?.periodicNeighbour(-1, store: store) == nil)
                TableCommand(id: "go.next-period") {
                    if let window, let path = window.periodicNeighbour(1, store: store) { window.open(path, store: store) }
                }
                .disabled(window?.periodicNeighbour(1, store: store) == nil)
                TableCommand(id: "go.random-note") { window?.openRandomNote(store: store) }
                    .disabled(window == nil || store.root == nil)
            }
            Divider()
            TableCommand(id: "go.quick-open") { window?.openSwitcher() }
                .disabled(window == nil)
            TableCommand(id: "go.command-palette") { window?.palette = true }
                .disabled(window == nil)
            // The reader's `f` and `F`: no key here, or the letters could not be typed.
            TableCommand(id: "go.link-hints") { window?.linkHints(newTab: false) }
                .disabled(window?.showsText != true || window?.editing == true)
            TableCommand(id: "go.link-hints-tab") { window?.linkHints(newTab: true) }
                .disabled(window?.showsText != true || window?.editing == true)
            Divider()
            go("go.updates", to: .updates)
        }
    }
}

/// The window's own tabs (`WindowTabs`), where AppKit had its window tabs' commands.
struct WindowCommands: Commands {
    var window: WindowModel?
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            let single = (window?.tabs?.tabs.count ?? 1) < 2
            TableCommand(id: "window.previous-tab") { window?.tabs?.step(-1) }
                .disabled(single)
            TableCommand(id: "window.next-tab") { window?.tabs?.step(1) }
                .disabled(single)
            // The tab bar's context menu has it too; here a keyboard and VoiceOver reach it.
            TableCommand(id: "window.close-other-tabs") { if let window { window.tabs?.closeOthers(than: window) } }
                .disabled(single)
            TableCommand(id: "window.move-tab") {
                if let window { window.tabs?.moveToNewWindow(window) { openWindow(id: "main") } }
            }
            .disabled(single)
            TableCommand(id: "window.merge") { window?.tabs?.mergeAll() }
                .disabled(window == nil || WindowTabs.all.count < 2)
        }
    }
}

/// Help: the list of shortcuts (⌘/) and the project's page.
struct HelpCommands: Commands {
    var window: WindowModel?

    static let page = URL(string: "\(About.repository.absoluteString)#readme")!

    var body: some Commands {
        CommandGroup(replacing: .help) {
            TableCommand(id: "help.shortcuts") { window?.shortcuts = true }
                .disabled(window == nil)
            TableCommand(id: "help.github") { NSWorkspace.shared.open(Self.page) }
        }
    }
}
