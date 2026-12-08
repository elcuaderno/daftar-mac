import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// Wave 2 of the redesign in the app (`docs/specs/redesign.md` in
/// daftar-linux): the focus kept per window, the places narrowed by it, the
/// sidebar's Areas rows, the Inbox page and the short Today. The spec's
/// tests 8, 11 (the app's part), 14 (the app's part), 18 (the app's part)
/// and 56, on a made-up vault in a temporary folder.
@MainActor
@Suite(.serialized) struct RedesignWaveTwoAppTests {
    let root: URL
    let store: VaultStore

    /// The areas of the vault in section 2.4.
    static let vaultAreas = """
        [areas.hatchup]
        name = "HatchUp"
        tasks = ["Tasks/HatchUp.md"]
        folders = ["Companies/Hatchup"]
        order = 1

        [areas.avee]
        name = "Avee Health"
        tasks = ["Tasks/Avee Health.md"]
        folders = ["Companies/Avee Health"]
        order = 2

        [areas.baly]
        name = "Baly"
        tasks = ["Tasks/Baly.md"]
        folders = ["Companies/Baly"]
        order = 3

        [areas.rahacloud]
        name = "RahaCloud"
        tasks = ["Tasks/RahaCloud.md"]
        folders = ["Companies/Raha Cloud"]
        order = 4

        [areas.bitbarg]
        name = "Bitbarg"
        tasks = ["Tasks/Bitbarg.md"]
        folders = ["Companies/Bitbarg"]
        order = 5

        [areas.snapp]
        name = "Snapp"
        tasks = ["Tasks/Snapp!.md"]
        folders = ["Companies/Snapp"]
        order = 6

        [areas.jobs]
        name = "Job search"
        tasks = ["Tasks/Interviews.md"]
        jobs = true
        icon = "briefcase"
        color = "green"
        order = 7

        [areas.personal]
        name = "Personal"
        tasks = ["Tasks/Personal.md", "Tasks/Loans.md", "Tasks/Shopping.md"]
        icon = "house"
        color = "pink"
        order = 8

        """

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-wave2-\(UUID().uuidString)").standardizedFileURL
        let files = [
            "Tasks/HatchUp.md": "- [ ] h 📅 2020-01-01\n", "Tasks/Personal.md": "- [ ] p 📅 2020-01-01\n", "Tasks/Teaching.md": "- [ ] t\n",
            "Scratchpad.md": "## 2026-11-30\n\n- Call the bank\n    - about the card\n- Book the dentist\n\nA loose paragraph.\n\n## 2026-12-01\n",
            ".daftar.toml": Self.vaultAreas,
        ]
        for (path, text) in files {
            let file = root.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        store.settings.follow(vault: Self.vaultAreas, root: root)
    }

    @Test func theAreasAreReadFromTheVault() {
        #expect(store.areas.ids == ["hatchup", "avee", "baly", "rahacloud", "bitbarg", "snapp", "jobs", "personal"])
    }

    @Test func theFocusIsKeptPerWindow() async throws {
        let tabs = WindowTabs()
        tabs.follow(store.areas, kept: store.focusBook.kept)
        #expect(tabs.focus == nil)
        let vault = try String(contentsOf: root.appending(path: ".daftar.toml"), encoding: .utf8)
        tabs.setFocus(.area("hatchup"), store: store)
        let file = FocusBook.file(root: root, directory: store.settings.stateDirectory)
        // Not at once: a second after the change, and never into the vault.
        #expect(!FileManager.default.fileExists(atPath: file.path))
        for _ in 0..<100 where (try? String(contentsOf: file, encoding: .utf8))?.contains("hatchup") != true {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect((try? String(contentsOf: file, encoding: .utf8))?.contains("hatchup") == true)
        #expect(try String(contentsOf: root.appending(path: ".daftar.toml"), encoding: .utf8) == vault)
        // A second window opened from it starts with it; each then has its own.
        let second = WindowTabs()
        second.takeFocus(from: tabs)
        #expect(second.focus == .area("hatchup"))
        second.setFocus(AreaScope.none, store: store)
        #expect(tabs.focus == .area("hatchup"))
        // The next launch's first window takes the focus kept for the vault.
        store.focusBook.write()
        let book = FocusBook()
        book.load(root: root, directory: store.settings.stateDirectory)
        let restored = WindowTabs()
        restored.follow(store.areas, kept: book.kept)
        #expect(restored.focus == AreaScope.none)
        // An area the vault no longer has clears the focus.
        tabs.follow(Areas(vault: "[areas.personal]\ntasks = [\"Tasks/Personal.md\"]\n"), kept: nil)
        #expect(tabs.focus == nil)
    }

    @Test func theFocusNarrowsTheWorkCounts() async throws {
        let model = WindowModel()
        let tabs = WindowTabs()
        model.tabs = tabs
        #expect(store.taskGroups(today: .today()).overdue.count == 2)
        tabs.setFocus(.area("hatchup"), store: store)
        #expect(store.taskGroups(today: .today(), focus: model.focus).overdue.map(\.task.text) == ["h"])
        #expect(store.taskGroups(today: .today(), focus: AreaScope.none).overdue.isEmpty)
        // The sidebar's rows: each area counts its own, whatever the focus.
        store.sidebar.recount(store, day: .today(), updated: 0)
        for _ in 0..<200 where store.sidebar.counts.places.areas.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.sidebar.counts.places.areas["hatchup"] == 1 && store.sidebar.counts.places.noArea == 1)
        _ = store.sidebar.places(for: model.focus, store: store)
        for _ in 0..<200 where store.sidebar.counts.narrowed[.area("hatchup")] == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.sidebar.places(for: model.focus, store: store).today == 1)
        #expect(store.sidebar.places(for: nil, store: store).today == 2)
    }

    @Test func theInboxListsItsItemsAndOpensTheNote() throws {
        let model = WindowModel()
        model.open(.inbox, store: store)
        #expect(model.page == .inbox)
        let groups = Inbox.grouped(try #require(store.text(of: "Scratchpad.md")))
        #expect(groups.first?.items.map(\.shown) == ["Call the bank about the card", "Book the dentist", "A loose paragraph."])
        let before = try String(contentsOf: root.appending(path: "Scratchpad.md"), encoding: .utf8)
        model.open("Scratchpad.md", line: groups[0].items[1].line, store: store)
        #expect(model.path == "Scratchpad.md" && model.request?.line == 4)
        #expect(try String(contentsOf: root.appending(path: "Scratchpad.md"), encoding: .utf8) == before)
    }

    /// The short Today's keys go through Do today, then Slipped and waiting (section 7.2).
    @Test func theKeysGoThroughDoTodayThenSlippedAndWaiting() throws {
        try "- [ ] t\n- [ ] s ⏳ 2020-01-01\n- [ ] w [waiting:: Arian]\n".write(
            to: root.appending(path: "Tasks/Teaching.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let model = WindowModel()
        let places = TodayKeys(model: model, store: store).cursor.places
        #expect(places.map(\.card) == ["doToday", "doToday", "slippedWaiting", "slippedWaiting"])
        #expect(places.compactMap { $0.task?.task.text } == ["h", "p", "s", "w"])
        // A group folded by its head leaves its rows out.
        store.todayFolds.flip(TodayFolds.id(card: TodayCards.slippedWaiting, section: TaskLists.Section(path: "slipped", project: "", rows: []).id))
        #expect(TodayKeys(model: model, store: store).cursor.places.compactMap { $0.task?.task.text } == ["h", "p", "w"])
    }

    /// Do today shows its first 50 rows and `Show all N`, as Linux does: the keys go
    /// through the rows shown, and a step past the last goes on to Slipped and waiting.
    @Test func doTodayShowsItsFirstRowsUntilShowAll() throws {
        try (0..<60).map { "- [ ] m\($0) 📅 2020-01-02\n" }.joined().write(to: root.appending(path: "Tasks/Many.md"), atomically: true, encoding: .utf8)
        try "- [ ] s ⏳ 2020-01-01\n".write(to: root.appending(path: "Tasks/Teaching.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let model = WindowModel()
        // h and p are a day later than the sixty, so the cut keeps them and m0 to m47.
        let cut = TodayCards.doTodayRows(store.taskGroups(today: .today()).doTodayTasks(today: .today()), model: model)
        #expect(cut.shown.count == TodayLayout.doTodayShown && cut.hidden == 12)
        #expect(cut.shown.map(\.task.text).suffix(2) == ["m46", "m47"])
        // Over 20 rows, the projects start folded: open them, and the rows shown are the places.
        let keys = TodayKeys(model: model, store: store)
        for heading in keys.cursor.places where heading.task == nil && heading.card == TodayCards.doToday.title {
            store.todayFolds.flip(heading.section)
        }
        func rows() -> [String] { keys.cursor.places.filter { $0.card == TodayCards.doToday.title }.compactMap { $0.task?.task.text } }
        #expect(rows().count == 50 && rows().contains("m47") && !rows().contains("m48"))
        // A step down from the last row shown goes on to Slipped and waiting, not to a row kept back.
        model.todaySelected = try #require(keys.cursor.places.last { $0.card == TodayCards.doToday.title }).id
        #expect(keys.perform(.move(1)))
        #expect(keys.cursor.place(model.todaySelected)?.task?.task.text == "s")
        // Show all: every row is a place, the folds kept.
        model.todayWhole.insert(TodayCards.doToday.title)
        #expect(rows().count == 62 && rows().contains("m59"))
    }

    @Test func aTickShowsAnUndoToast() throws {
        store.toggleTask(path: "Tasks/HatchUp.md", line: 0, status: " ")
        #expect(store.notice == "Completed: h" && store.noticeOffer == .undo)
        #expect(store.undoLastEdit())
        #expect(try String(contentsOf: root.appending(path: "Tasks/HatchUp.md"), encoding: .utf8) == "- [ ] h 📅 2020-01-01\n")
    }

    @Test func theFocusClearsFromItsChipAndItsRow() {
        let model = WindowModel()
        let tabs = WindowTabs()
        model.tabs = tabs
        SidebarPlaces.open(.area("hatchup"), model: model, store: store)
        #expect(model.focus == .area("hatchup") && model.page?.taskView != nil)
        // A second click on the focused area's row clears the focus.
        SidebarPlaces.open(.area("hatchup"), model: model, store: store)
        #expect(model.focus == nil)
        SidebarPlaces.open(.area(nil), model: model, store: store)
        #expect(model.focus == AreaScope.none)
        model.run(.clearFocus, store: store)
        #expect(model.focus == nil)
    }
}
