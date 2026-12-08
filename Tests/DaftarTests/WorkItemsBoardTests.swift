import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The board's part of work items (`docs/specs/work-items.md` in
/// daftar-linux, 4.3): a card moved to Waiting asks who first, by a drop,
/// a menu or the keys, as one moved to Cancelled asks why.
@MainActor
@Suite struct WorkItemsBoardTests {
    let statuses = TaskStatuses(settings: ConfigFile(text: """
        [tasks.statuses.waiting]
        symbol = "w"
        name = "Waiting"
        next = "x"
        type = "ON_HOLD"
        """))!

    func task(_ raw: String) -> VaultTask {
        VaultTask(path: "Tasks/Work.md", task: NoteParser.parse(raw + "\n").tasks[0])
    }

    @Test func aMoveToWaitingOrCancelledAsksFirst() {
        let open = task("- [ ] Release")
        #expect(BoardMoves.asks(open, .waiting("w"), statuses: statuses))
        #expect(BoardMoves.asks(open, .status("-"), statuses: statuses))
        #expect(!BoardMoves.asks(open, .status("/"), statuses: statuses))
        #expect(!BoardMoves.asks(open, .due("2026-12-02"), statuses: statuses))
        // A cancelled task moved to Cancelled again keeps its reason and is not asked.
        #expect(!BoardMoves.asks(task("- [-] Release [reason:: later] ❌ 2026-11-30"), .status("-"), statuses: statuses))
    }

    /// The Status menu names the on-hold status: Set writes that one. A
    /// move to the Waiting column keeps a task's own on-hold status.
    @Test func anOnHoldStatusChosenByNameIsTheOneWritten() throws {
        let two = try #require(TaskStatuses(settings: ConfigFile(text: """
            [tasks.statuses.waiting]
            symbol = "w"
            name = "Waiting"
            type = "ON_HOLD"
            [tasks.statuses.external]
            symbol = "b"
            name = "Blocked externally"
            type = "ON_HOLD"
            """)))
        let held = task("- [w] T")
        #expect(TaskWaiting(task: held, status: "b", chosen: true).written(two) == "b")
        #expect(TaskWaiting(task: held, status: "b").written(two) == "w")
        #expect(TaskWaiting(task: task("- [ ] T"), status: "b").written(two) == "b")
    }

    /// An epic's card takes the logo of its folder or the nearest one
    /// above, asking each folder once, from the store's kept answers.
    @Test func anEpicsLogoIsItsNearestFolders() throws {
        let logos = ["Companies/Acme": "Companies/Acme/Logo.SVG"]
        var asked: [String] = []
        let found = EpicsBoardView.logo(of: "Companies/Acme/Epics/Ship.md") { folder in
            asked.append(folder)
            return logos[folder]
        }
        #expect(found == "Companies/Acme/Logo.SVG")
        #expect(asked == ["Companies/Acme/Epics", "Companies/Acme"])
        #expect(EpicsBoardView.logo(of: "Ship.md") { _ in Issue.record("a note at the root has no folder"); return nil } == nil)
    }

    @Test func theStoresFolderLogoIsTheOneTheBoardShows() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-epic-logo-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: root.appending(path: "Companies/Acme/Epics"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "<svg xmlns=\"http://www.w3.org/2000/svg\"/>".write(to: root.appending(path: "Companies/Acme/Logo.SVG"), atomically: true, encoding: .utf8)
        try "---\ntype: epic\n---\n".write(to: root.appending(path: "Companies/Acme/Epics/Ship.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        #expect(EpicsBoardView.logo(of: "Companies/Acme/Epics/Ship.md", folder: store.logo(of:)) == "Companies/Acme/Logo.SVG")
    }

    /// A move is said only once it is written: an editor that saves a
    /// changed status first makes the move refused, and nothing is said.
    @Test func anEpicsMoveIsSaidOnlyWhenWritten() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-epic-move-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: root.appending(path: "Epics"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Epics/Bayat.md")
        try "---\ntype: epic\nstatus: active\n---\n".write(to: file, atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        let epic = try #require(store.work.epics["Epics/Bayat.md"])
        // No editor: written at once, and said.
        var said = 0
        #expect(store.setEpicStatus(epic, to: "done") { said += 1 })
        #expect(said == 1)
        // An editor holds the note with its status changed: the move is refused after it saves.
        try "---\ntype: epic\nstatus: active\n---\n".write(to: file, atomically: true, encoding: .utf8)
        final class Editor {}
        let editor = Editor()
        store.flushers[ObjectIdentifier(editor)] = { try? "---\ntype: epic\nstatus: planned\n---\n".write(to: file, atomically: true, encoding: .utf8) }
        defer { store.flushers[ObjectIdentifier(editor)] = nil }
        #expect(store.setEpicStatus(epic, to: "done") { said += 1 })
        for _ in 0..<100 where store.notice?.contains("Nothing was written") != true { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.notice?.contains("Nothing was written") == true)
        #expect(said == 1)
        #expect(EpicsBoardView.moved(epic, to: "done") == "Bayat moved to Done")
    }

    @Test func theWaitingColumnHasItsOwnColour() {
        let columns = TaskBoard.columns([task("- [w] Release")], by: .status, today: Day(year: 2026, month: 12, day: 1), statuses: statuses)
        let waiting = columns.first { $0.id == "waiting" }
        #expect(waiting?.color == Palette.yellow)
    }
}

/// The task form's Epic completion (`docs/specs/work-items.md` in
/// daftar-linux, 4.2): the link it writes finds the epic picked, even when
/// another note has its name.
@MainActor
@Suite struct EpicCompletionTests {
    @Test func aPickedEpicIsWrittenAsALinkThatFindsIt() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-epic-link-\(UUID().uuidString)").standardizedFileURL
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["Tasks", "Epics/Clients", "Companies", "Plans"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        let files = [
            "Epics/Clients/Pathinnova.md": "---\ntype: epic\n---\n",
            "Companies/Pathinnova.md": "# Pathinnova\n",
            "Plans/Bayat.md": "---\ntype: epic\n---\n",
            "Tasks/Work.md": "- [ ] T\n",
        ]
        for (path, text) in files { try text.write(to: root.appending(path: path), atomically: true, encoding: .utf8) }
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        // A name only the epic has stays bare.
        #expect(store.epicLink(to: "Plans/Bayat.md", from: "Tasks/Work.md") == "[[Bayat]]")
        // The bare name finds the company's note from here, so `[[Pathinnova]]` puts the task in no epic:
        // the path is written, the name shown.
        #expect(store.index.resolve("Pathinnova", from: "Tasks/Work.md") == "Companies/Pathinnova.md")
        let link = store.epicLink(to: "Epics/Clients/Pathinnova.md", from: "Tasks/Work.md")
        #expect(link == "[[Epics/Clients/Pathinnova|Pathinnova]]")
        try "- [ ] T [epic:: \(link)]\n".write(to: root.appending(path: "Tasks/Work.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let work = store.work
        let task = try #require(work.tasks.firstIndex { $0.path == "Tasks/Work.md" })
        #expect(work.epic(task)?.path == "Epics/Clients/Pathinnova.md")
    }
}

/// An epic's panel over the reader (`docs/specs/work-items.md` in
/// daftar-linux, 5.5): its open tasks scroll past a height, so the note
/// keeps room under it.
@MainActor
@Suite struct EpicPanelTests {
    func height(tasks count: Int) throws -> CGFloat {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-epic-panel-\(UUID().uuidString)").standardizedFileURL
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "Epics"), withIntermediateDirectories: true)
        let lines = (0..<count).map { "- [ ] Task \($0)" }.joined(separator: "\n")
        try "---\ntype: epic\n---\n\(lines)\n".write(to: root.appending(path: "Epics/Bayat.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        let view = NSHostingView(rootView: EpicPanel(path: "Epics/Bayat.md", model: WindowModel()).environment(store).frame(width: 600))
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        view.layoutSubtreeIfNeeded()
        return view.fittingSize.height
    }

    @Test func manyTasksScrollAndLeaveTheNoteRoom() throws {
        let few = try height(tasks: 2), many = try height(tasks: 40)
        #expect(few > 40 && few < EpicPanel.listHeight)
        #expect(many <= EpicPanel.listHeight + 80)
    }
}
