import AppKit
import DaftarCore
import SwiftUI

/// One command of the palette (⇧⌘P, or `>` in Quick Open), which
/// `LauncherView` lists.
struct PaletteCommand: Identifiable {
    var id: String
    var title: String
    var group: String
    var symbol: String
    /// The colour of the command's kind. The panel's rows are quiet and draw
    /// every icon in one colour; a list that groups commands by colour reads this.
    var color: Color
    var shortcut = ""
    var run: () -> Void
}

/// Every command the palette offers for the window, the menus' commands
/// and a few that have no menu item.
@MainActor
enum PaletteCommands {
    static func all(model: WindowModel, store: VaultStore, openWindow: OpenWindowAction, openSettings: OpenSettingsAction) -> [PaletteCommand] {
        let note = model.showsPage ? nil : model.path
        var out: [PaletteCommand] = [
            PaletteCommand(id: "open", title: "Quick Open", group: "Go", symbol: "magnifyingglass", color: Palette.accent, shortcut: "⌘P") {
                model.openSwitcher()
            },
            PaletteCommand(id: "home", title: "Home", group: "Go", symbol: "house.fill", color: Palette.accent, shortcut: "⇧⌘D") {
                model.goHome()
            },
            PaletteCommand(id: "today", title: "Today", group: "Go", symbol: "sun.max.fill", color: Palette.yellow, shortcut: "⌘1") {
                model.showsToday = true
            },
            PaletteCommand(id: "board", title: "Board", group: "Go", symbol: "rectangle.split.3x1.fill", color: Palette.purple, shortcut: "⌘2") {
                model.showsBoard = true
            },
            PaletteCommand(id: "periodic", title: store.periodic.period.current, group: "Go", symbol: "calendar", color: Palette.aqua, shortcut: "⌘3") {
                model.openPeriodicNote(store: store)
            },
            PaletteCommand(id: "weekly-review", title: "Weekly Review", group: "Go", symbol: "calendar.badge.checkmark", color: Palette.aqua, shortcut: "⌘4") {
                model.openWeeklyReview(store: store)
            },
            PaletteCommand(id: "drill", title: "Review Cards", group: "Go", symbol: "rectangle.on.rectangle.angled", color: Palette.green, shortcut: "⇧⌘R") {
                model.showsDrill = true
            },
            PaletteCommand(id: "jobs", title: "Job Search", group: "Go", symbol: "briefcase.fill", color: Palette.green, shortcut: "⇧⌘J") {
                model.showsJobs = true
            },
            PaletteCommand(id: "ready", title: "Ready", group: "Go", symbol: "play.circle.fill", color: Palette.green, shortcut: "⌘5") {
                model.showsReady = true
            },
            PaletteCommand(id: "waiting", title: "Waiting", group: "Go", symbol: "person.crop.circle.badge.clock", color: Palette.yellow, shortcut: "⌘6") {
                model.showsWaiting = true
            },
            PaletteCommand(id: "epics", title: "Epics", group: "Go", symbol: "flag.2.crossed.fill", color: Palette.purple, shortcut: "⇧⌘E") {
                model.showsEpics = true
            },
            PaletteCommand(id: "random", title: "Open Random Note", group: "Go", symbol: "dice.fill", color: Palette.purple) {
                model.openRandomNote(store: store)
            },
            PaletteCommand(id: "new-note", title: "New Note", group: "File", symbol: "square.and.pencil", color: Palette.accent, shortcut: "⌘N") {
                model.fileAction = .newNote(folder: model.currentFolder)
            },
            PaletteCommand(id: "capture", title: "Quick Capture", group: "File", symbol: "tray.and.arrow.down.fill", color: Palette.green, shortcut: QuickCaptureController.shared.shortcut) {
                QuickCaptureController.shared.show()
            },
            PaletteCommand(id: "new-task", title: "New Task", group: "File", symbol: "checklist", color: Palette.green, shortcut: "⌥⌘T") {
                model.newTask(store: store)
            },
            PaletteCommand(id: "scratchpad", title: "Scratchpad", group: "File", symbol: "note.text", color: Palette.accent, shortcut: "⌥⌘S") {
                model.openScratchpad(store: store)
            },
            PaletteCommand(id: "new-folder", title: "New Folder", group: "File", symbol: "folder.badge.plus", color: Palette.yellow, shortcut: "⇧⌘N") {
                model.fileAction = .newFolder(parent: model.currentFolder)
            },
            PaletteCommand(id: "window", title: "New Window", group: "File", symbol: "macwindow.badge.plus", color: Palette.blue, shortcut: "⌥⌘N") {
                openWindow(id: "main")
            },
            PaletteCommand(id: "inspector", title: model.inspector ? "Hide Inspector" : "Show Inspector", group: "View", symbol: "sidebar.right", color: Palette.aqua, shortcut: "⌥⌘I") {
                model.inspector.toggle()
            },
            PaletteCommand(id: "terminal", title: model.terminal ? "Hide Terminal" : "Show Terminal", group: "View", symbol: "apple.terminal", color: Palette.green, shortcut: "⌃`") {
                model.terminal.toggle()
            },
            PaletteCommand(id: "hidden", title: store.settings.showHidden ? "Hide Hidden Files" : "Show Hidden Files", group: "View", symbol: "eye", color: Palette.aqua, shortcut: "⇧⌘.") {
                store.settings.showHidden.toggle()
            },
            PaletteCommand(id: "bigger", title: "Bigger Text", group: "View", symbol: "textformat.size.larger", color: Palette.pink, shortcut: "⌘+") {
                store.settings.textSize = min(store.settings.textSize + 1, 28)
            },
            PaletteCommand(id: "smaller", title: "Smaller Text", group: "View", symbol: "textformat.size.smaller", color: Palette.pink, shortcut: "⌘−") {
                store.settings.textSize = max(store.settings.textSize - 1, 10)
            },
            PaletteCommand(id: "vault-search", title: "Search in Vault", group: "Edit", symbol: "magnifyingglass", color: Palette.accent, shortcut: "⇧⌘F") {
                model.searchRequests += 1
            },
            PaletteCommand(id: "vault-replace", title: "Replace in Vault", group: "Edit", symbol: "text.magnifyingglass", color: Palette.accent, shortcut: "⌥⌘F") {
                model.vaultReplace = ReplaceTarget(folder: "")
            },
            PaletteCommand(id: "vault-graph", title: "Show the Graph", group: "View", symbol: "point.3.connected.trianglepath.dotted", color: Palette.purple, shortcut: "⌥⌘G") {
                model.graph = true
            },
            PaletteCommand(id: "icon", title: "Set Icon for This Note", group: "Note", symbol: "face.smiling", color: Palette.yellow) {
                if let note { model.iconTarget = IconTarget(path: note, folder: false) }
            },
            PaletteCommand(id: "translate", title: "Translate the Selection or the Note", group: "Note", symbol: "translate", color: Palette.blue, shortcut: "⌃⌘T") {
                model.translate(store: store)
            },
            PaletteCommand(id: "read-aloud", title: ReadAloud.shared.isSpeaking ? "Stop Reading Aloud" : "Read the Note Aloud", group: "Note", symbol: "speaker.wave.2.fill", color: Palette.green, shortcut: "⌥⌘R") {
                model.readAloud()
            },
            PaletteCommand(id: "pdf", title: "Export as PDF", group: "Note", symbol: "doc.richtext.fill", color: Palette.red, shortcut: "⌥⇧⌘E") {
                model.exportPDF(store: store)
            },
            PaletteCommand(id: "assistant", title: "Summarize or Ask with Apple Intelligence", group: "Note", symbol: "apple.intelligence", color: Palette.purple, shortcut: "⌥⌘A") {
                model.assistant = true
            },
            PaletteCommand(id: "settings", title: "Settings", group: "App", symbol: "gearshape.fill", color: Palette.muted, shortcut: "⌘,") {
                openSettings()
            },
        ]
        if store.isRepository, store.readOnly {
            // A read-only vault's sync is a pull.
            out.append(PaletteCommand(id: "sync", title: "Pull", group: "Git", symbol: "arrow.down.circle.fill", color: Palette.blue, shortcut: "⇧⌘S") {
                Task { await store.sync() }
            })
        } else if store.isRepository {
            out += [
                PaletteCommand(id: "sync", title: "Sync Now", group: "Git", symbol: "arrow.triangle.2.circlepath", color: Palette.green, shortcut: "⇧⌘S") {
                    Task { await store.sync() }
                },
                PaletteCommand(id: "pull", title: "Pull", group: "Git", symbol: "arrow.down.circle.fill", color: Palette.blue) {
                    Task { await store.pull() }
                },
            ]
        }
        if store.rebasing {
            out.append(PaletteCommand(id: "conflicts", title: "Resolve Sync Conflicts", group: "Git", symbol: "exclamationmark.triangle.fill", color: Palette.accent) {
                model.conflicts = true
            })
        }
        if store.isRepository, note != nil {
            out.append(PaletteCommand(id: "history", title: "Show the Note's History", group: "Git", symbol: "clock.arrow.circlepath", color: Palette.aqua, shortcut: "⌥⌘Y") {
                model.history = true
            })
        }
        if !model.showsPage {
            out.append(PaletteCommand(id: "split", title: model.isSplit ? "Close Split" : "Split Right", group: "View", symbol: "rectangle.split.2x1", color: Palette.aqua, shortcut: "⌘\\") {
                model.toggleSplit()
            })
        }
        if !model.showsPage, model.other(than: model.focused) != nil {
            out.append(PaletteCommand(id: "other-pane", title: "Focus Other Pane", group: "View", symbol: "arrow.left.arrow.right", color: Palette.aqua) {
                model.focusOtherPane()
            })
        }
        if model.canGoBack {
            out.append(PaletteCommand(id: "back", title: "Go Back", group: "Go", symbol: "chevron.left", color: Palette.muted, shortcut: "⌘[") { model.goBack() })
        }
        if model.canGoForward {
            out.append(PaletteCommand(id: "forward", title: "Go Forward", group: "Go", symbol: "chevron.right", color: Palette.muted, shortcut: "⌘]") { model.goForward() })
        }
        if let tabs = model.tabs, tabs.tabs.count > 1 {
            out.append(PaletteCommand(id: "close-other-tabs", title: "Close Other Tabs", group: "Window", symbol: "xmark.square", color: Palette.muted) {
                tabs.closeOthers(than: model)
            })
        }
        if let tabs = model.tabs, tabs.canReopen {
            out.append(PaletteCommand(id: "reopen-tab", title: "Reopen Closed Tab", group: "File", symbol: "arrow.uturn.backward.square", color: Palette.muted, shortcut: "⇧⌘T") {
                tabs.reopenClosed(store: store)
            })
        }
        // The reader's `f` and `F`, which nothing else names.
        if note != nil, !model.editing, model.showsText {
            out += [
                PaletteCommand(id: "link-hints", title: "Link Hints", group: "Go", symbol: "character.textbox", color: Palette.accent) {
                    model.linkHints(newTab: false)
                },
                PaletteCommand(id: "link-hints-tab", title: "Link Hints for a New Tab", group: "Go", symbol: "plus.rectangle.on.rectangle", color: Palette.accent) {
                    model.linkHints(newTab: true)
                },
            ]
        }
        if let note {
            let bookmarked = store.bookmarks.contains(note)
            out += [
                PaletteCommand(id: "edit", title: model.editing ? "Read the Note" : "Edit the Note", group: "Note", symbol: model.editing ? "book" : "square.and.pencil", color: Palette.accent, shortcut: "⌘E") {
                    model.editing.toggle()
                },
                PaletteCommand(id: "find", title: "Find in Note", group: "Note", symbol: "text.magnifyingglass", color: Palette.accent, shortcut: "⌘F") {
                    model.find(.showFindInterface)
                },
                PaletteCommand(id: "bookmark", title: bookmarked ? "Remove Bookmark" : "Bookmark the Note", group: "Note", symbol: bookmarked ? "star.slash" : "star.fill", color: Palette.yellow, shortcut: "⌘D") {
                    store.toggleBookmark(note)
                },
                PaletteCommand(id: "graph", title: "Show the Note's Graph", group: "Note", symbol: "point.3.connected.trianglepath.dotted", color: Palette.purple, shortcut: "⌥⌘G") {
                    model.graph = true
                },
                PaletteCommand(id: "extract", title: "Extract Selection to New Note", group: "Note", symbol: "rectangle.portrait.and.arrow.right", color: Palette.pink, shortcut: "⌥⌘X") {
                    if !model.editing { model.editing = true }
                    DispatchQueue.main.async { NSApp.sendAction(#selector(NoteTextView.extractSelection(_:)), to: nil, from: nil) }
                },
                PaletteCommand(id: "copy-block-link", title: "Copy Block Link", group: "Note", symbol: "link", color: Palette.aqua, shortcut: "⌥⌘B") {
                    model.copyBlockLink(store: store)
                },
                PaletteCommand(id: "sort-tasks", title: "Sort Tasks (Done First)", group: "Note", symbol: "arrow.up.arrow.down", color: Palette.green) {
                    model.sortTasks(store: store)
                },
                PaletteCommand(id: "rename-heading", title: "Rename Heading", group: "Note", symbol: "number.square", color: Palette.accent) {
                    model.renameHeading(store: store)
                },
                PaletteCommand(id: "section-up", title: "Move Section Up", group: "Note", symbol: "arrow.up.to.line", color: Palette.aqua, shortcut: "⌥⌘↑") {
                    model.moveSection(up: true, store: store)
                },
                PaletteCommand(id: "section-down", title: "Move Section Down", group: "Note", symbol: "arrow.down.to.line", color: Palette.aqua, shortcut: "⌥⌘↓") {
                    model.moveSection(up: false, store: store)
                },
                PaletteCommand(id: "sort-headings", title: "Sort Headings Under This", group: "Note", symbol: "textformat.abc", color: Palette.aqua) {
                    model.sortHeadings(store: store)
                },
                PaletteCommand(id: "rename", title: "Rename", group: "Note", symbol: "character.cursor.ibeam", color: Palette.blue, shortcut: "⌘R") {
                    model.fileAction = .rename(note)
                },
                PaletteCommand(id: "move", title: "Move to…", group: "Note", symbol: "folder.badge.gearshape", color: Palette.purple, shortcut: "⌥⌘M") {
                    model.fileAction = .move(note)
                },
                PaletteCommand(id: "trash", title: "Move to Trash", group: "Note", symbol: "trash.fill", color: Palette.red) {
                    model.fileAction = .delete(note)
                },
                PaletteCommand(id: "copy-link", title: "Copy Link", group: "Note", symbol: "link", color: Palette.aqua) {
                    model.copyLink()
                },
                PaletteCommand(id: "finder", title: "Show in Finder", group: "Note", symbol: "folder.fill", color: Palette.blue) {
                    model.showInFinder(store: store)
                },
                PaletteCommand(id: "obsidian", title: "Open in Obsidian", group: "Note", symbol: "arrow.up.forward.app.fill", color: Palette.purple) {
                    openInObsidian(note, store: store)
                },
                PaletteCommand(id: "note-tab", title: "Open in New Tab", group: "Note", symbol: "plus.rectangle.on.rectangle", color: Palette.blue, shortcut: "⌘T") {
                    model.openTab(note, store: store)
                },
            ]
        }
        out += editor(model: model, store: store)
        out += problems(model: model, store: store)
        out += vaults(store: store)
        out += concept(model: model, store: store)
        if model.showsImage {
            out = out.filter { !Self.textOnly.contains($0.id) } + image(model: model, store: store)
        }
        return out
    }

    /// The commands that read, edit, speak or print a note's text: not for a picture.
    static let textOnly: Set<String> = [
        "translate", "read-aloud", "pdf", "assistant", "history", "edit", "find", "extract", "copy-block-link",
        "sort-tasks", "rename-heading", "section-up", "section-down", "next-occurrence", "all-occurrences",
    ]

    /// A picture file's zoom, and its own app.
    static func image(model: WindowModel, store: VaultStore) -> [PaletteCommand] {
        [
            PaletteCommand(id: "image-in", title: "Zoom In on the Picture", group: "Picture", symbol: "plus.magnifyingglass", color: Palette.accent, shortcut: "⌘+") {
                model.zoomImage("in")
            },
            PaletteCommand(id: "image-out", title: "Zoom Out of the Picture", group: "Picture", symbol: "minus.magnifyingglass", color: Palette.accent, shortcut: "⌘−") {
                model.zoomImage("out")
            },
            PaletteCommand(id: "image-fit", title: "Fit the Picture in the Window", group: "Picture", symbol: "arrow.up.left.and.arrow.down.right", color: Palette.aqua, shortcut: "⌘9") {
                model.zoomImage("fit")
            },
            PaletteCommand(id: "image-actual", title: "Show the Picture at Actual Size", group: "Picture", symbol: "1.magnifyingglass", color: Palette.aqua, shortcut: "⌘0") {
                model.zoomImage("actual")
            },
            PaletteCommand(id: "image-external", title: "Open the Picture in the Default App", group: "Picture", symbol: "arrow.up.forward.app.fill", color: Palette.blue) {
                if let path = model.path, let url = store.url(of: path) { NSWorkspace.shared.open(url) }
            },
        ]
    }

    /// The commands that match [query], best first; with no query, the
    /// ones used last, then the rest in their groups.
    static func filter(_ commands: [PaletteCommand], _ query: String, recent: [String]) -> [(command: PaletteCommand, positions: [Int])] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            let used = recent.compactMap { id in commands.first { $0.id == id } }
            let rest = commands.filter { !recent.contains($0.id) }
            return (used + rest).map { ($0, []) }
        }
        return commands.compactMap { command -> (PaletteCommand, Fuzzy.Match)? in
            Fuzzy.match(trimmed, in: command.title).map { (command, $0) }
        }
        .sorted { a, b in
            let boost = { (id: String) in recent.contains(id) ? 3 : 0 }
            return a.1.score + boost(a.0.id) > b.1.score + boost(b.0.id)
        }
        .map { ($0.0, $0.1.positions) }
    }
}
