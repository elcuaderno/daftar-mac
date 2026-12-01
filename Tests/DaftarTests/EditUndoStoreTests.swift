import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// Where `EditUndoStoreTests.picture` writes the notices, when asked:
/// `DAFTAR_NOTICE_PICTURE=/tmp/notice swift test --filter EditUndoStoreTests/picture`
/// writes `/tmp/notice.png`, each kind's symbol, words and button with no
/// window on screen. The glass under them is the window server's and is
/// not in such a picture.
private let noticePicture = ProcessInfo.processInfo.environment["DAFTAR_NOTICE_PICTURE"]

/// An edit made outside an editor is taken back through the store, as an
/// edit of its own: on a made-up vault in a temporary folder.
@MainActor
@Suite(.serialized) struct EditUndoStoreTests {
    let root: URL
    let store: VaultStore
    static let plan = "# Plan\n\n## Trip\n- [ ] Book the train 📅 2026-10-30\n- [ ] Water the plants 🔁 every week 📅 2026-10-30\n- [x] Pack ✅ 2026-10-20\n- [ ] Call Sara\n\nThe end.\n"

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-undo-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: root.appending(path: "Notes"), withIntermediateDirectories: true)
        try Self.plan.write(to: root.appending(path: "Notes/Plan.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    var text: String { (try? String(contentsOf: root.appending(path: "Notes/Plan.md"), encoding: .utf8)) ?? "" }

    func write(_ text: String) throws { try text.write(to: root.appending(path: "Notes/Plan.md"), atomically: true, encoding: .utf8) }

    func task(_ words: String) throws -> VaultTask {
        try #require(store.index.tasks.first { $0.task.text == words })
    }

    @Test func aTickIsTakenBackToTheSameBytes() throws {
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        #expect(text.contains("- [x] Book the train 📅 2026-10-30 ✅"))
        #expect(store.notice == "Completed: Book the train")
        #expect(store.noticeKind == .success && store.noticeOffer == .undo)
        #expect(store.undoable.map(\.action) == ["Complete Task"])
        #expect(store.undoLastEdit())
        #expect(text == Self.plan)
        #expect(store.undoable.isEmpty)
        #expect(store.notice == "Undid Complete Task" && store.noticeKind == .info && store.noticeOffer == nil)
        // Nothing more to take back, and nothing is written.
        #expect(!store.undoLastEdit())
        #expect(text == Self.plan)
    }

    @Test func aRepeatingTasksTwoLinesAreOneAgain() throws {
        store.toggleTask(path: "Notes/Plan.md", line: 4, status: " ")
        #expect(text.components(separatedBy: "\n").count == Self.plan.components(separatedBy: "\n").count + 1)
        #expect(store.notice == "Completed: Water the plants")
        #expect(store.undoLastEdit())
        #expect(text == Self.plan)
    }

    @Test func aNoteChangedSinceIsLeftAsItIs() throws {
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        // The phone, a pull or another app wrote the line since.
        let since = text.replacingOccurrences(of: "Book the train", with: "Book the night train")
        try write(since)
        #expect(!store.undoLastEdit())
        #expect(text == since)
        #expect(store.notice == "Plan changed since; nothing was undone.")
        #expect(store.noticeKind == .failure && store.noticeOffer == nil)
        #expect(store.undoable.isEmpty)
    }

    @Test func aChangeElsewhereInTheNoteIsKept() throws {
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        try write(text.replacingOccurrences(of: "The end.", with: "Written since."))
        #expect(store.undoLastEdit())
        #expect(text == Self.plan.replacingOccurrences(of: "The end.", with: "Written since."))
    }

    @Test func eachEditOutsideAnEditorIsTakenBack() throws {
        // A board drop on Done.
        #expect(store.moveTask(try task("Call Sara"), to: .status("x")))
        #expect(store.notice == "Completed: Call Sara")
        #expect(store.undoLastEdit() && text == Self.plan)
        // Postpone.
        #expect(store.moveTask(try task("Book the train"), to: .postpone(.week)))
        #expect(store.notice?.hasPrefix("Postponed to ") == true && store.undoable.last?.action == "Postpone Task")
        #expect(text != Self.plan && store.undoLastEdit() && text == Self.plan)
        // A status menu, with a reason.
        #expect(store.setTaskStatus(try task("Call Sara"), to: "-", reason: "She called"))
        #expect(text.contains("[reason:: She called]") && store.notice == "Cancelled: Call Sara")
        #expect(store.undoLastEdit() && text == Self.plan)
        // A done task opened again.
        #expect(store.setTaskStatus(try task("Pack"), to: " "))
        #expect(store.notice == "Reopened: Pack")
        #expect(store.undoLastEdit() && text == Self.plan)
        // The task form.
        let before = try #require(TaskLine.fields("- [ ] Call Sara"))
        var after = before
        after.priority = "⏫"
        after.text = "Call Sara today"
        #expect(store.editTask(path: "Notes/Plan.md", line: 6, before: before, fields: after))
        #expect(store.notice == "Changed: Call Sara today" && store.noticeOffer == .undo)
        #expect(store.undoLastEdit() && text == Self.plan)
        // A new task.
        var new = TaskFields()
        new.text = "Buy a map"
        #expect(store.addTask(new, to: "Notes/Plan.md", headingLine: 2))
        #expect(text.contains("- [ ] Buy a map") && store.notice == "Added the task to Plan.")
        // The form says the same words after the store: the offer stays.
        store.notice = "Added the task to Plan."
        #expect(store.noticeOffer == .undo && store.noticeKind == .success)
        #expect(store.undoLastEdit() && text == Self.plan)
        // Sort Tasks.
        #expect(store.sortTasks("Notes/Plan.md"))
        #expect(text != Self.plan && store.notice == "Sorted the tasks of Plan.")
        #expect(store.undoLastEdit() && text == Self.plan)
        #expect(store.notice == "Undid Sort Tasks")
        #expect(store.undoable.isEmpty)
        // An epic moved on the Epics board.
        let epic = "---\ntype: epic\nstatus: active\n---\n# Pathinnova\n"
        try epic.write(to: root.appending(path: "Notes/Pathinnova.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let card = try #require(store.work.epics["Notes/Pathinnova.md"])
        #expect(store.setEpicStatus(card, to: "done"))
        #expect(store.notice == "Moved Pathinnova to Done." && store.undoable.last?.action == "Move Epic")
        #expect(store.undoLastEdit())
        #expect((try? String(contentsOf: root.appending(path: "Notes/Pathinnova.md"), encoding: .utf8)) == epic)
    }

    /// The spec's test 53: a move is taken back with the links that followed it, and refused when anything changed since.
    @Test func aMoveIsTakenBackWithItsLinks() async throws {
        let a = root.appending(path: "A.md"), b = root.appending(path: "B.md")
        try "# A\n".write(to: a, atomically: true, encoding: .utf8)
        try "See [[Notes/Plan]] and [[A]].\n".write(to: b, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appending(path: "Folder"), withIntermediateDirectories: true)
        try "# Other\n".write(to: root.appending(path: "Folder/Other.md"), atomically: true, encoding: .utf8)
        try "# A too\n".write(to: root.appending(path: "Notes/A.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let before = try String(contentsOf: b, encoding: .utf8)
        _ = try await store.move("A.md", to: "Folder/A.md")
        #expect(store.notice?.hasPrefix("Moved A to Folder.") == true && store.undoable.last?.action == "Move Note")
        #expect(try String(contentsOf: b, encoding: .utf8) != before)
        #expect(store.undoLastEdit())
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: a.path) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(FileManager.default.fileExists(atPath: a.path) && !FileManager.default.fileExists(atPath: root.appending(path: "Folder/A.md").path))
        #expect(try String(contentsOf: b, encoding: .utf8) == before)
        #expect(store.notice == "Undid Move Note")
        // B edited in between: refused, nothing moved.
        _ = try await store.move("A.md", to: "Folder/A.md")
        try (try String(contentsOf: b, encoding: .utf8) + "More.\n").write(to: b, atomically: true, encoding: .utf8)
        #expect(store.undoLastEdit())
        for _ in 0..<100 where store.notice?.hasSuffix("nothing was undone.") != true { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.notice == "B changed since; nothing was undone." && store.noticeKind == .failure)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "Folder/A.md").path) && !FileManager.default.fileExists(atPath: a.path))
        // A new A.md made in between: refused.
        _ = try await store.move("Folder/A.md", to: "A.md")
        _ = try await store.move("A.md", to: "Folder/A.md")
        try "# New A\n".write(to: a, atomically: true, encoding: .utf8)
        #expect(store.undoLastEdit())
        for _ in 0..<100 where store.notice?.hasSuffix("nothing was undone.") != true { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.notice == "A could not go back: A.md is taken; nothing was undone.")
        #expect(try String(contentsOf: a, encoding: .utf8) == "# New A\n")
    }

    /// A folder goes back whole, with its empty folders and its renamed
    /// folder note; a change of case only goes back too.
    @Test func aFolderAndACaseChangeAreTakenBack() async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: root.appending(path: "Trip/Empty"), withIntermediateDirectories: true)
        try "# Trip\n".write(to: root.appending(path: "Trip/Trip.md"), atomically: true, encoding: .utf8)
        try "# Day\n".write(to: root.appending(path: "Trip/Day.md"), atomically: true, encoding: .utf8)
        try manager.createDirectory(at: root.appending(path: "Alone"), withIntermediateDirectories: true)
        store.openSynchronously(root)
        func undone(_ path: String) async throws {
            #expect(store.undoLastEdit())
            for _ in 0..<100 where !manager.fileExists(atPath: root.appending(path: path).path) { try await Task.sleep(for: .milliseconds(20)) }
            for _ in 0..<100 where store.notice?.hasPrefix("Undid") != true { try await Task.sleep(for: .milliseconds(20)) }
        }
        _ = try await store.move("Trip", to: "Notes/Journey")
        #expect(manager.fileExists(atPath: root.appending(path: "Notes/Journey/Journey.md").path))
        try await undone("Trip/Trip.md")
        #expect(store.notice == "Undid Rename Folder" || store.notice == "Undid Move Folder")
        for path in ["Trip/Trip.md", "Trip/Day.md", "Trip/Empty"] { #expect(manager.fileExists(atPath: root.appending(path: path).path), "\(path)") }
        #expect(!manager.fileExists(atPath: root.appending(path: "Notes/Journey").path))
        // An empty folder moved and taken back is still a folder.
        _ = try await store.move("Alone", to: "Notes/Alone")
        try await undone("Alone")
        #expect(!manager.fileExists(atPath: root.appending(path: "Notes/Alone").path))
        // A change of case only.
        _ = try await store.move("Trip/Day.md", to: "Trip/day.md")
        #expect(try manager.contentsOfDirectory(atPath: root.appending(path: "Trip").path).contains("day.md"))
        #expect(store.undoLastEdit())
        for _ in 0..<100 where store.notice?.hasPrefix("Undid") != true && store.notice?.hasSuffix("nothing was undone.") != true {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.notice == "Undid Rename Note")
        #expect(try manager.contentsOfDirectory(atPath: root.appending(path: "Trip").path).contains("Day.md"))
    }

    /// The spec's tests 53 and 56: a single note goes to the Trash with no
    /// question, and its Undo brings it back with its bookmark and its icon.
    @Test func aTrashIsTakenBack() async throws {
        let path = "Notes/Plan.md"
        store.toggleBookmark(path)
        store.setIcon(path, icon: "lucide-book", color: "orange")
        #expect(store.iconic.own(path)?.name == "lucide-book")
        let model = WindowModel()
        model.trash(path, store: store)
        #expect(model.fileAction == nil)
        for _ in 0..<100 where store.undoable.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: path).path))
        #expect(store.notice == "Moved Plan to the Trash." && store.noticeOffer == .undo && store.undoable.last?.action == "Move to Trash")
        #expect(!store.bookmarks.contains(path))
        #expect(store.undoLastEdit())
        for _ in 0..<100 where store.notice != "Undid Move to Trash" { try await Task.sleep(for: .milliseconds(20)) }
        #expect(text == Self.plan && store.bookmarks.contains(path) && store.iconic.own(path)?.name == "lucide-book")
        // With a new note at its path, the Undo is refused.
        for _ in 0..<100 where !store.index.files.contains(path) { try await Task.sleep(for: .milliseconds(20)) }
        model.trash(path, store: store)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: root.appending(path: path).path) { try await Task.sleep(for: .milliseconds(20)) }
        try "# New\n".write(to: root.appending(path: path), atomically: true, encoding: .utf8)
        #expect(store.undoLastEdit())
        for _ in 0..<100 where store.notice?.hasSuffix("nothing was undone.") != true { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.notice == "Notes/Plan.md is there again; nothing was undone." && text == "# New\n")
        // A folder keeps the question.
        model.trash("Notes", store: store)
        #expect(model.fileAction == .delete("Notes"))
    }

    @Test func severalEditsAreTakenBackLastFirst() throws {
        store.toggleTask(path: "Notes/Plan.md", line: 4, status: " ")
        // The repeating task left a line more: the next task is a line lower.
        store.toggleTask(path: "Notes/Plan.md", line: 7, status: " ")
        #expect(store.moveTask(try task("Book the train"), to: .status("/")))
        #expect(store.undoable.map(\.action) == ["Complete Task", "Complete Task", "Change Status"])
        #expect(store.undoableSince != nil)
        #expect(store.undoLastEdit())
        // The menu bar's line went with the edit it named: the older edits are not offered there as just made.
        #expect(store.undoable.count == 2 && store.undoableSince == nil)
        #expect(store.undoLastEdit() && store.undoLastEdit())
        #expect(text == Self.plan)
        #expect(!store.undoLastEdit())
    }

    @Test func noMoreEditsAreKeptThanTheDepth() throws {
        for _ in 0...VaultStore.undoDepth {
            let status = text.contains("- [ ] Call Sara") ? Character(" ") : "x"
            store.toggleTask(path: "Notes/Plan.md", line: 6, status: status)
        }
        #expect(store.undoable.count == VaultStore.undoDepth)
    }

    @Test func anEditThatFailedLeavesNothingToTakeBack() throws {
        // The view showed a done task; the line is open.
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: "x")
        #expect(store.undoable.isEmpty && text == Self.plan)
        #expect(store.noticeKind == .failure && store.noticeOffer == nil)
    }

    @Test func theEditorsSaveBeforeAnUndo() async throws {
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        let ticked = text
        // An editor holds the note with typing that is not on disk yet, on another line.
        let typed = ticked.replacingOccurrences(of: "The end.", with: "Typed.")
        let file = root.appending(path: "Notes/Plan.md")
        final class Typing {}
        let typing = Typing()
        store.flushers[ObjectIdentifier(typing)] = { try? typed.write(to: file, atomically: true, encoding: .utf8) }
        #expect(store.undoLastEdit())
        for _ in 0..<100 where store.undoable.count == 1 { try await Task.sleep(for: .milliseconds(20)) }
        // The typing is on disk and the tick is taken back under it.
        #expect(text == Self.plan.replacingOccurrences(of: "The end.", with: "Typed."))
        #expect(store.undoable.isEmpty)
    }

    @Test func aReadOnlyVaultIsNotWritten() async throws {
        let git = Git(root: root)
        try await git.run(["init", "-q", "-b", "main"])
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        let ticked = text
        try await git.setReadOnly(true)
        store.refreshReadOnly()
        #expect(!store.undoLastEdit())
        #expect(text == ticked)
        #expect(store.notice == VaultStore.readOnlyNotice && store.noticeKind == .failure)
    }

    @Test func aNoteThatWentIsNotMadeAgain() throws {
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        try FileManager.default.removeItem(at: root.appending(path: "Notes/Plan.md"))
        #expect(!store.undoLastEdit())
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Notes/Plan.md").path))
        #expect(store.noticeKind == .failure && store.undoable.isEmpty)
    }

    @Test func aVaultLeftLeavesNothingToTakeBack() async throws {
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        let ticked = text
        let other = FileManager.default.temporaryDirectory.appending(path: "daftar-undo-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: other.appending(path: "Notes"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        // The same note, with the same lines, in the other vault.
        try ticked.write(to: other.appending(path: "Notes/Plan.md"), atomically: true, encoding: .utf8)
        #expect(await store.change(to: other))
        #expect(store.undoable.isEmpty && store.noticeOffer == nil)
        #expect(!store.undoLastEdit())
        #expect((try? String(contentsOf: other.appending(path: "Notes/Plan.md"), encoding: .utf8)) == ticked)
        #expect(text == ticked)
    }

    // MARK: Notices

    @Test func aNoticeHasAKindAndAPlainOneOffersNothing() {
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        #expect(store.noticeOffer == .undo)
        // Any other notice after it does not carry its Undo.
        store.notice = "Up to date"
        #expect(store.noticeKind == .info && store.noticeOffer == nil)
        store.notice = "Plan could not be saved: the disk is full"
        #expect(store.noticeKind == .failure && store.noticeOffer == nil)
        store.report("Pulled", .success)
        #expect(store.noticeKind == .success && store.noticeOffer == nil)
        let count = store.noticeCount
        store.report("Pulled", .success)
        #expect(store.noticeCount == count + 1 && store.noticeKind == .success)
        store.notice = nil
        #expect(store.noticeKind == .info && store.noticeOffer == nil && store.noticeCount == count + 1)
        #expect(VaultStore.NoticeOffer.undo.weight == .undo && VaultStore.NoticeOffer.makeReadOnly.weight == .choice)
    }

    // MARK: Edit › Undo

    /// An undo manager as a test has it: no run loop, so a group for each step.
    func manager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    @Test func theEditMenuNamesTheLastEditAndTakesItBack() throws {
        let manager = manager()
        UndoMenu.follow(manager, store: store, editing: false)
        #expect(!manager.canUndo)
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        // A task with no date has nothing to postpone: nothing is written and nothing is kept.
        #expect(store.moveTask(try task("Call Sara"), to: .postpone(.day)) && store.undoable.count == 1)
        #expect(store.moveTask(try task("Call Sara"), to: .due("2026-11-02")))
        UndoMenu.follow(manager, store: store, editing: false)
        #expect(manager.canUndo && manager.undoActionName == "Move Task")
        #expect(manager.undoMenuItemTitle == "Undo Move Task")
        manager.undo()
        #expect(!text.contains("2026-11-02") && store.undoable.count == 1)
        // The edit before it takes its place, and there is nothing to redo.
        UndoMenu.follow(manager, store: store, editing: false)
        #expect(manager.canUndo && manager.undoActionName == "Complete Task" && !manager.canRedo)
        manager.undo()
        #expect(text == Self.plan)
        UndoMenu.follow(manager, store: store, editing: false)
        #expect(!manager.canUndo && !manager.canRedo)
    }

    @Test func theEditorsUndoIsItsOwn() throws {
        // What the editor put on the window's undo manager: a step of typing.
        final class Typed { var undone = 0 }
        let typed = Typed()
        let manager = manager()
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: typed) { $0.undone += 1 }
        manager.setActionName("Typing")
        manager.endUndoGrouping()
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        let ticked = text
        // While a pane edits, the tick is not on the manager: ⌘Z is the typing's.
        UndoMenu.follow(manager, store: store, editing: true)
        #expect(manager.undoActionName == "Typing")
        manager.undo()
        #expect(typed.undone == 1 && text == ticked && store.undoable.count == 1)
        #expect(!manager.canUndo)
        // The tick put on it while reading goes from it when the pane edits.
        UndoMenu.follow(manager, store: store, editing: false)
        #expect(manager.undoActionName == "Complete Task")
        UndoMenu.follow(manager, store: store, editing: true)
        #expect(!manager.canUndo)
        // The notice's button is the way then.
        #expect(store.undoLastEdit() && text == Self.plan)
    }

    /// The banner in a window off screen, with the window's own undo manager.
    func window(_ tabs: WindowTabs) -> NSWindow {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(x: -5000, y: -5000, width: 700, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NoticeBanner(tabs: tabs).environment(store).frame(width: 700, height: 300))
        window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    func settled(_ condition: () -> Bool) async throws {
        for _ in 0..<150 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func theWindowsUndoTakesBackATick() async throws {
        let window = window(WindowTabs())
        defer { window.orderOut(nil) }
        let manager = try #require(window.undoManager)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!manager.canUndo)
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        try await settled { manager.canUndo }
        #expect(manager.canUndo && manager.undoMenuItemTitle == "Undo Complete Task")
        // Edit › Undo, as the menu and ⌘Z send it.
        manager.undo()
        #expect(text == Self.plan)
        try await settled { !manager.canUndo }
        #expect(!manager.canUndo && store.undoable.isEmpty)
    }

    @Test func theWindowsUndoIsLeftToAPaneThatEdits() async throws {
        let tabs = WindowTabs()
        tabs.current.open("Notes/Plan.md", store: store)
        let window = window(tabs)
        defer { window.orderOut(nil) }
        let manager = try #require(window.undoManager)
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        try await settled { manager.canUndo }
        #expect(manager.canUndo)
        tabs.current.editing = true
        try await settled { !manager.canUndo }
        #expect(!manager.canUndo && store.undoable.count == 1)
        tabs.current.editing = false
        try await settled { manager.canUndo }
        #expect(manager.undoMenuItemTitle == "Undo Complete Task")
    }

    @Test func theMenuBarOffersUndoForAWhile() async throws {
        #expect(store.undoableSince == nil)
        let before = Date()
        store.toggleTask(path: "Notes/Plan.md", line: 3, status: " ")
        let since = try #require(store.undoableSince)
        #expect(since >= before && since <= Date())
        #expect(MenuBarUndo.shows(since: since, now: since.addingTimeInterval(19)))
        #expect(!MenuBarUndo.shows(since: since, now: since.addingTimeInterval(MenuBarUndo.life)))
        // The line is the edit's words and a button.
        let elements = try await AccessibilityTests().elements(MenuBarUndo().environment(store).frame(width: 360), size: CGSize(width: 360, height: 80))
        #expect(elements.contains { $0.role == NSAccessibility.Role.staticText.rawValue && $0.value == "Completed: Book the train" })
        #expect(elements.contains { $0.role == NSAccessibility.Role.button.rawValue && $0.name == "Undo" })
        #expect(store.undoLastEdit() && text == Self.plan)
        let none = try await AccessibilityTests().elements(MenuBarUndo().environment(store).frame(width: 360), size: CGSize(width: 360, height: 80))
        #expect(!none.contains { $0.name == "Undo" })
    }

    // MARK: The banner

    @Test func theNoticeSaysItsKindAndOffersUndoToVoiceOver() async throws {
        var undone = 0
        let label = VStack {
            NoticeLabel(text: "Completed: Book the train", kind: .success, offer: .undo, undo: { undone += 1 }, makeReadOnly: {})
            NoticeLabel(text: "Plan changed since; nothing was undone.", kind: .failure, offer: nil, undo: {}, makeReadOnly: {})
            NoticeLabel(text: "Nothing was pushed.", kind: .failure, offer: .makeReadOnly, undo: {}, makeReadOnly: {})
        }
        let elements = try await AccessibilityTests().elements(label, size: CGSize(width: 700, height: 300))
        // A static text says its words as its value.
        let names = elements.filter { $0.role == NSAccessibility.Role.staticText.rawValue }.map(\.value)
        #expect(names.contains("Completed: Book the train"))
        #expect(names.contains("Problem: Plan changed since; nothing was undone."))
        #expect(elements.contains { $0.role == NSAccessibility.Role.button.rawValue && $0.name == "Undo" })
        #expect(elements.contains { $0.role == NSAccessibility.Role.button.rawValue && $0.name == "Make This Vault Read-only" })
        // The symbols say nothing by themselves.
        #expect(!elements.contains { $0.role == NSAccessibility.Role.image.rawValue })
    }

    @Test func picture() async throws {
        guard let noticePicture else { return }
        let long = "The note changed before the click. Nothing was written; the note is shown again, and this sentence goes on to see how a long notice wraps in its capsule."
        let rows: [(String, NoticeKind, VaultStore.NoticeOffer?)] = [
            ("Up to date", .info, nil), ("Completed: Book the train", .success, .undo), ("Plan changed since; nothing was undone.", .failure, nil),
            ("This computer's key cannot write to the vault, so nothing was pushed. Your commits are kept.", .failure, .makeReadOnly), (long, .failure, nil),
        ]
        let view = VStack(spacing: 14) {
            ForEach(rows, id: \.0) { row in
                NoticeLabel(text: row.0, kind: row.1, offer: row.2, undo: {}, makeReadOnly: {})
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.gray.opacity(0.25), in: .capsule)
            }
        }
        for dark in [true, false] {
            _ = NSApplication.shared
            let size = CGSize(width: 900, height: 420)
            let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Palette.background))
            window.contentView = hosting
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(700))
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(noticePicture)-\(dark ? "dark" : "light").png"))
        }
    }
}
