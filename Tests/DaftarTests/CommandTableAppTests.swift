import AppKit
import DaftarCore
import SwiftUI
import Testing

@testable import DaftarUI

/// The command table in the app (`docs/specs/redesign.md` in daftar-linux,
/// sections 8 to 10): what the menus and the palette are made of, the
/// places' links, and creation. The spec's tests 13 (the app's part), 32,
/// 34, 35, 36 and 37, by name, on a made-up vault in a temporary folder.
@MainActor
@Suite(.serialized) struct CommandTableAppTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-commands-\(UUID().uuidString)")
        for folder in ["Tasks", "Companies/Acme", "Templates"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        try "- [ ] Call Sara\n".write(to: root.appending(path: "Tasks/Personal.md"), atomically: true, encoding: .utf8)
        try "# {{title}}\n".write(to: root.appending(path: "Templates/Company.md"), atomically: true, encoding: .utf8)
        try "[folders.\"Companies\"]\ntemplate = \"Templates/Company.md\"\n".write(to: root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    func palette(_ model: WindowModel) -> [PaletteCommand] {
        let environment = EnvironmentValues()
        return PaletteCommands.all(model: model, store: store, openWindow: environment.openWindow, openSettings: environment.openSettings)
    }

    static func source(_ file: String) throws -> String {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/DaftarUI")
        return try String(contentsOf: sources.appending(path: file), encoding: .utf8)
    }

    static var sourceFiles: [String] {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/DaftarUI")
        return ((try? FileManager.default.contentsOfDirectory(atPath: sources.path)) ?? []).filter { $0.hasSuffix(".swift") }.sorted()
    }

    // MARK: 32

    @Test func theAppWiresEveryCommandItHas() throws {
        let wired = Set(CommandTable.shipped.wired(.mac))
        // The palette maps every command the Mac has to an action, and no other.
        #expect(Set(PaletteCommands.handlers.keys) == wired)
        // The menus' items are rows of the table the Mac has.
        var menus: Set<String> = []
        for file in Self.sourceFiles {
            let text = try Self.source(file)
            for match in text.matches(of: /TableCommand\(id: "([a-z]+\.[a-z0-9-]+)"/) { menus.insert(String(match.1)) }
            // No key is typed by hand: a menu item's key is the table's (`TableCommand`), the Format
            // menu's its rows' (`FormatCommand.combo`), and a sheet's own buttons act only while it is up.
            for line in text.split(separator: "\n") where line.contains(".keyboardShortcut(") {
                let allowed = line.contains(".cancelAction") || line.contains(".defaultAction") || line.contains("shortcut)")
                    || (file == "WeeklyReviewPage.swift" && line.contains(".keyboardShortcut(\"s\")"))
                    || (file == "TaskEditSheet.swift" && line.contains(".keyboardShortcut(.return, modifiers: .command)"))
                    || (file == "FormatCommands.swift" && line.contains("command.combo"))
                #expect(allowed, "\(file): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(menus.count > 70)
        #expect(menus.isSubset(of: wired), "\(menus.subtracting(wired))")
        // The Format menu's rows are made from FormatCommand: every format row of the table is one.
        #expect(Set(FormatCommand.all.map { "format." + $0.id }) == Set(wired.filter { $0.hasPrefix("format.") }))
        // Wave 2: the focus and Updates are the Mac's.
        #expect(wired.contains("go.focus") && wired.contains("go.clear-focus") && wired.contains("go.updates") && wired.contains("go.upcoming"))
    }

    // MARK: 34

    @Test func thePaletteFindsByTitleAndAlias() throws {
        let model = WindowModel()
        model.open("Tasks/Personal.md", store: store)
        let commands = palette(model)
        func found(_ query: String) -> [String] { PaletteCommands.filter(commands, query, recent: []).map(\.command.id) }
        // The vault here is no repository: Sync Now and Pull Now are found by their rows, made as a repository's.
        let synced = commands + [
            PaletteCommand(id: "file.sync", title: "Sync Now", group: "File", symbol: "", color: .orange, aliases: CommandTable.mac("file.sync").aliases) {},
            PaletteCommand(id: "file.pull", title: "Pull Now", group: "File", symbol: "", color: .orange, aliases: CommandTable.mac("file.pull").aliases) {},
        ]
        #expect(PaletteCommands.filter(synced, "sync", recent: []).first?.command.id == "file.sync")
        #expect(PaletteCommands.filter(synced, "pull", recent: []).prefix(2).map(\.command.id) == ["file.pull", "file.sync"])
        #expect(found("bigger text").first == "view.zoom-in")
        #expect(found("show the graph").first == "note.graph")
        #expect(Set(commands.map(\.title)).count == commands.count, "two rows have one title")
        // A toggle's title is the same on and off, and the row says which.
        let before = try #require(commands.first { $0.id == "view.inspector" })
        model.inspector.toggle()
        let after = try #require(palette(model).first { $0.id == "view.inspector" })
        #expect(before.title == after.title && before.title == "Show Inspector" && before.on != after.on && before.on != nil)
        // A recent id from before the table is read as its new id.
        #expect(PaletteCommands.filter(commands, "", recent: ["board"]).first?.command.id == "go.board")
        // A read-only vault shows Pull Now and hides Sync Now (each of a repository).
        #expect(!commands.contains { $0.id == "file.sync" })
        // With the vault's areas, a command for each, by its name (wave 2).
        try (RedesignWaveTwoAppTests.vaultAreas).write(to: root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        store.settings.follow(vault: RedesignWaveTwoAppTests.vaultAreas, root: root)
        let areas = palette(model)
        #expect(PaletteCommands.filter(areas, "hatchup", recent: []).first?.command.title == "Focus on HatchUp")
        #expect(areas.contains { $0.title == "Focus on No Area" })
        #expect(Set(areas.map(\.title)).count == areas.count, "two rows have one title")
    }

    // MARK: 13

    @Test func daftarLinksOpenEveryPlace() {
        let model = WindowModel()
        func open(_ id: String) { model.handle(URL(string: "daftar://open?path=\(id)")!, store: store) }
        let pages: [(String, Page)] = [
            ("today", .today), ("upcoming", .upcoming), ("ready", .ready), ("waiting", .waiting), ("board", .board), ("epics", .epics),
            ("job-search", .jobs), ("jobs", .jobs), ("review-cards", .drill), ("drill", .drill),
        ]
        for (id, page) in pages {
            open(id)
            #expect(model.page == page, "\(id)")
        }
        // Tasks opens the view shown last.
        open("waiting")
        model.page = .today
        open("tasks")
        #expect(model.page == .waiting)
        // Wave 2's pages: the Inbox, Review and Updates; a name no app has opens nothing.
        open("updates")
        #expect(model.page == .updates)
        open("inbox")
        #expect(model.page == .inbox)
        open("review")
        #expect(model.page == .review)
        open("nope")
        #expect(model.page == .review && store.notice == "No place is called “nope”.")
    }

    // MARK: Creation, 35 to 37

    @Test func theCurrentFolderIsWhereANewNoteGoes() {
        let model = WindowModel()
        #expect(model.currentFolder == "")
        model.open("Tasks/Personal.md", store: store)
        #expect(model.currentFolder == "Tasks")
        // A folder chosen in the tree wins, until a note is opened.
        SidebarChoice.choose(.file("Companies/Acme"), clicked: true, model: model, store: store)
        #expect(model.currentFolder == "Companies/Acme")
        #expect(store.folderTemplate(in: model.currentFolder) == "Templates/Company.md")
        model.open("Tasks/Personal.md", store: store)
        #expect(model.currentFolder == "Tasks")
    }

    @Test func todaysNoteIsNamedByItsPeriod() throws {
        let row = CommandTable.mac("go.periodic-note")
        #expect(row.title(for: .day) == "Open Today's Note" && Period.day.current == "Today's Note")
        #expect(row.title(for: .week) == "Open This Week's Note" && Period.week.current == "This Week's Note")
        let model = WindowModel()
        #expect(palette(model).first { $0.id == "go.periodic-note" }?.title == row.title(for: store.periodic.period))
    }

    @Test func aReadOnlyVaultCreatesNothing() throws {
        #expect(WindowModel().canOpenPeriodicNote(store: store))
        for arguments in [["init", "-q"], ["config", "--local", "daftar.readonly", "true"]] {
            let git = Process()
            git.executableURL = URL(filePath: "/usr/bin/git")
            git.arguments = arguments
            git.currentDirectoryURL = root
            try git.run()
            git.waitUntilExit()
        }
        let readOnly = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        readOnly.openSynchronously(root)
        #expect(readOnly.readOnly)
        let model = WindowModel()
        let environment = EnvironmentValues()
        let ids = Set(PaletteCommands.all(model: model, store: readOnly, openWindow: environment.openWindow, openSettings: environment.openSettings).map(\.id))
        #expect(ids.isDisjoint(with: ["file.new-note", "file.new-task", "file.new-folder", "file.capture", "file.sync"]), "\(ids)")
        #expect(ids.contains("file.pull"))
        // Today's note opens when it is there, and is off when it would have to be made.
        #expect(!model.canOpenPeriodicNote(store: readOnly) && !ids.contains("go.periodic-note"))
        let today = readOnly.periodic.path(for: .today())
        let parts = today.split(separator: "/").dropLast().joined(separator: "/")
        try FileManager.default.createDirectory(at: root.appending(path: parts), withIntermediateDirectories: true)
        try "# Today\n".write(to: root.appending(path: today), atomically: true, encoding: .utf8)
        let again = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        again.openSynchronously(root)
        #expect(model.canOpenPeriodicNote(store: again))
    }

    // MARK: What the pages read

    /// Upcoming and Today's "Nothing due today" read the open tasks of the
    /// files not hidden, as Today's lists do, and keep them for the index and the day.
    @Test func upcomingAndTodaysNextLeaveTheHiddenFilesOut() throws {
        let today = Day.today()
        let soon = today.adding(days: 2), later = today.adding(days: 3)
        try "- [ ] Hidden plan 📅 \(soon)\n".write(to: root.appending(path: "CLAUDE.md"), atomically: true, encoding: .utf8)
        try "- [ ] Water the plants ⏳ \(later)\n".write(to: root.appending(path: "Tasks/Home.md"), atomically: true, encoding: .utf8)
        let other = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        other.openSynchronously(root)
        let upcoming = other.upcoming(today: today)
        #expect(upcoming.days.map(\.day) == [later] && upcoming.days.first?.tasks.map(\.task.text) == ["Water the plants"])
        #expect(other.nothingDue(today: today).line == "Next: Water the plants \(RelativeDay.label(later, today: today)).")
    }

    /// Zoom to Actual Size (⌘0) brings the text back to the size it has with no setting.
    @Test func zoomToActualSizeIsTheDefaultTextSize() {
        let model = WindowModel()
        model.zoom("in", store: store)
        model.zoom("in", store: store)
        #expect(store.settings.textSize == AppSettings.defaultTextSize + 2)
        model.zoom("actual", store: store)
        #expect(store.settings.textSize == AppSettings.defaultTextSize)
    }
}
