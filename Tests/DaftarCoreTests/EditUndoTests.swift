import Foundation
import Testing

@testable import DaftarCore

/// An edit made outside an editor is taken back only while the lines it
/// wrote are still there: an undo never writes over a later change.
@Suite struct EditUndoTests {
    static let today = Day(year: 2026, month: 10, day: 26)
    static let note = "# Work\n\n- [ ] Book the train 📅 2026-10-26\n- [ ] Water the plants 🔁 every week 📅 2026-10-26\n- [/] Write the report\n\nThe end.\n"

    static func ticked(_ text: String, line: Int, status: Character = " ") throws -> String {
        try VaultEdits.toggleTask(in: text, line: line, status: status, today: today, statuses: .defaults)
    }

    static func receipt(_ old: String, _ new: String, _ what: EditUndo.What = .tick) -> EditUndo? {
        EditUndo.receipt(path: "Work.md", old: old, new: new, what: what, statuses: .defaults, today: today)
    }

    @Test func aTickIsTakenBackToTheSameBytes() throws {
        let new = try Self.ticked(Self.note, line: 2)
        let undo = try #require(Self.receipt(Self.note, new))
        #expect(undo.line == 2)
        #expect(undo.before == ["- [ ] Book the train 📅 2026-10-26"])
        #expect(undo.after == ["- [x] Book the train 📅 2026-10-26 ✅ 2026-10-26"])
        #expect(undo.said == "Completed: Book the train")
        #expect(undo.action == "Complete Task")
        #expect(try EditUndo.reverted(new, undo) == Self.note)
    }

    @Test func aRepeatingTaskThatBecameTwoLinesIsOneAgain() throws {
        let new = try Self.ticked(Self.note, line: 3)
        let undo = try #require(Self.receipt(Self.note, new))
        #expect(undo.before.count == 1)
        #expect(undo.after.count == 2)
        #expect(undo.said == "Completed: Water the plants")
        #expect(try EditUndo.reverted(new, undo) == Self.note)
    }

    @Test func nothingChangedIsNoReceipt() {
        #expect(Self.receipt(Self.note, Self.note) == nil)
    }

    @Test func aNoteWithCarriageReturnsKeepsThem() throws {
        let old = Self.note.replacingOccurrences(of: "\n", with: "\r\n")
        let new = try Self.ticked(old, line: 3)
        let undo = try #require(Self.receipt(old, new))
        #expect(undo.after.allSatisfy { $0.hasSuffix("\r") })
        #expect(undo.said == "Completed: Water the plants")
        #expect(try EditUndo.reverted(new, undo) == old)
    }

    @Test func aLineEditedInBetweenIsRefused() throws {
        let new = try Self.ticked(Self.note, line: 2)
        let undo = try #require(Self.receipt(Self.note, new))
        let later = new.replacingOccurrences(of: "Book the train", with: "Book the night train")
        #expect(throws: VaultEdits.Failure.textMoved) { try EditUndo.reverted(later, undo) }
        // The task opened again by hand, or by the phone: there is nothing to take back.
        #expect(throws: VaultEdits.Failure.textMoved) { try EditUndo.reverted(Self.note, undo) }
        #expect(throws: VaultEdits.Failure.textMoved) { try EditUndo.reverted("", undo) }
    }

    @Test func aLineAddedAboveIsRefused() throws {
        let new = try Self.ticked(Self.note, line: 2)
        let undo = try #require(Self.receipt(Self.note, new))
        #expect(throws: VaultEdits.Failure.textMoved) { try EditUndo.reverted("A new first line\n" + new, undo) }
    }

    @Test func aChangeElsewhereInTheNoteIsKept() throws {
        let new = try Self.ticked(Self.note, line: 2)
        let undo = try #require(Self.receipt(Self.note, new))
        let later = new.replacingOccurrences(of: "The end.", with: "The end, written since.")
        #expect(try EditUndo.reverted(later, undo) == Self.note.replacingOccurrences(of: "The end.", with: "The end, written since."))
    }

    @Test func aNewTaskGoesAgain() throws {
        let new = QuickCapture.append("- [ ] Call the bank ➕ 2026-10-26", to: Self.note, headingLine: 0)
        let undo = try #require(Self.receipt(Self.note, new, .added(note: "Work")))
        #expect(undo.said == "Added the task to Work.")
        #expect(undo.action == "Add Task")
        #expect(try EditUndo.reverted(new, undo) == Self.note)
        // To a note with nothing in it, and to one with no line break at its end.
        for old in ["", "One line"] {
            let new = QuickCapture.append("- [ ] Call the bank", to: old, headingLine: nil)
            let undo = try #require(Self.receipt(old, new, .added(note: "Work")))
            #expect(try EditUndo.reverted(new, undo) == old)
        }
    }

    @Test func sortedTasksGoBackToTheirOrder() throws {
        let old = "## A\n\n- [ ] one\n- [x] two ✅ 2026-10-20\n- [ ] three\n- [-] four\n\ntext\n"
        let new = try #require(TaskSorter.sort(old))
        let undo = try #require(Self.receipt(old, new, .sorted(note: "Work")))
        #expect(undo.said == "Sorted the tasks of Work.")
        #expect(try EditUndo.reverted(new, undo) == old)
    }

    @Test func linesOnlyTakenAwayKeepALineToKnowThePlaceBy() throws {
        for (old, new) in [("a\nb\nc", "a\nc"), ("a\nb", "b"), ("a\nb", "a"), ("a\nb\n", ""), ("a\na\na", "a")] {
            let undo = try #require(Self.receipt(old, new, .form))
            #expect(!undo.after.isEmpty)
            #expect(try EditUndo.reverted(new, undo) == old)
        }
        // A receipt with no line of its own is never written from.
        let bare = EditUndo(path: "x.md", line: 0, before: ["a"], after: [], said: "", action: "")
        #expect(throws: VaultEdits.Failure.textMoved) { try EditUndo.reverted("b", bare) }
    }

    @Test func eachEditSaysWhatItDid() throws {
        let statuses = TaskStatuses(settings: ConfigFile(text: "[tasks.statuses.review]\nsymbol = \"r\"\nname = \"In Review\"\ntype = \"IN_PROGRESS\"\n")) ?? .defaults
        let task = try #require(NoteParser.parse(Self.note).tasks.first)
        func label(_ what: EditUndo.What, _ change: (String) throws -> String, statuses: TaskStatuses = .defaults) throws -> (said: String, action: String) {
            let new = try change(Self.note)
            let undo = try #require(EditUndo.receipt(path: "Work.md", old: Self.note, new: new, what: what, statuses: statuses, today: Self.today))
            #expect(try EditUndo.reverted(new, undo) == Self.note)
            return (undo.said, undo.action)
        }
        let move = { (drop: TaskBoard.Drop) in
            { (text: String) in try VaultEdits.moveTask(in: text, line: 2, task: task, to: drop, today: Self.today, statuses: .defaults) }
        }
        #expect(try label(.drop(.status("x")), move(.status("x"))) == ("Completed: Book the train", "Complete Task"))
        #expect(try label(.drop(.status("-", reason: "No train")), move(.status("-", reason: "No train"))) == ("Cancelled: Book the train", "Cancel Task"))
        #expect(try label(.drop(.status("/")), move(.status("/"))) == ("In Progress: Book the train", "Change Status"))
        #expect(try label(.drop(.postpone(.twoDays)), move(.postpone(.twoDays))) == ("Postponed to Wed: Book the train", "Postpone Task"))
        #expect(try label(.drop(.due("2026-10-27")), move(.due("2026-10-27"))) == ("Moved to tomorrow: Book the train", "Move Task"))
        #expect(try label(.drop(.due(nil)), move(.due(nil))) == ("No date: Book the train", "Move Task"))
        #expect(statuses.status("r").name == "In Review")
        let review = try label(.status, { try VaultEdits.setTaskStatus(in: $0, line: 2, task: task, to: "r", today: Self.today, statuses: statuses) }, statuses: statuses)
        #expect(review == ("In Review: Book the train", "Change Status"))
        // A done task ticked again is open again.
        let done = try Self.ticked(Self.note, line: 2)
        let open = try Self.ticked(done, line: 2, status: "x")
        #expect(Self.receipt(done, open)?.said == "Reopened: Book the train")
        // The form, with no status change.
        let fields = try #require(TaskLine.fields("- [ ] Book the train 📅 2026-10-26"))
        var changed = fields
        changed.priority = "⏫"
        #expect(try label(.form, { try VaultEdits.editTask(in: $0, line: 2, before: fields, fields: changed, today: Self.today, statuses: .defaults) }) == ("Changed: Book the train", "Edit Task"))
    }

    @Test func aLongTaskIsCutInTheNotice() throws {
        let long = "- [ ] " + String(repeating: "word ", count: 30) + "[[Some Note|its label]]"
        let new = try Self.ticked(long, line: 0)
        let said = try #require(Self.receipt(long, new)?.said)
        #expect(said.hasPrefix("Completed: word word"))
        #expect(said.hasSuffix("…"))
        #expect(said.count <= "Completed: ".count + EditUndo.longest)
    }

    // MARK: Notices

    @Test func aNoticeThatNamesNoKindIsReadByItsWords() {
        #expect(NoticeKind.read(nil) == .info)
        #expect(NoticeKind.read("Pulled") == .info)
        #expect(NoticeKind.read("The tasks are in order already.") == .info)
        #expect(NoticeKind.read("“Plan” is not in the vault yet.") == .info)
        #expect(NoticeKind.read("Work could not be saved: no space left") == .failure)
        #expect(NoticeKind.read("Work changed while it was formatted. Nothing was changed.") == .failure)
        #expect(NoticeKind.read("x.png is not a file of this vault, so it was not opened.") == .failure)
        #expect(NoticeKind.read("This vault is read-only.") == .failure)
        #expect(NoticeKind.read("Neovim did not start, so this note is in the plain editor.") == .failure)
    }

    @Test func aNoticeStaysAsLongAsItTakesToRead() {
        #expect(NoticeKind.seconds(for: "Pulled", kind: .info) == 5)
        #expect(NoticeKind.seconds(for: "Completed: Book the train", kind: .success, offer: .undo) == 8)
        #expect(NoticeKind.seconds(for: "Nothing was written.", kind: .failure) == 8)
        let long = "The note changed before the click. Nothing was written; the note is shown again. " + String(repeating: "more words ", count: 10)
        let seconds = NoticeKind.seconds(for: long, kind: .failure)
        #expect(seconds > 8 && seconds <= 20)
        #expect(NoticeKind.seconds(for: String(repeating: "word ", count: 500), kind: .info) == 20)
        #expect(NoticeKind.seconds(for: "Nothing was pushed.", kind: .failure, offer: .choice) == 20)
        // A longer notice never goes sooner.
        var last = 0.0
        for words in 1...80 {
            let now = NoticeKind.seconds(for: String(repeating: "word ", count: words), kind: .info)
            #expect(now >= last)
            last = now
        }
    }

    @Test func aKindHasASymbolAndIsSaid() {
        #expect(NoticeKind.info.symbol == nil)
        #expect(NoticeKind.success.symbol == "checkmark.circle.fill")
        #expect(NoticeKind.failure.symbol == "exclamationmark.triangle.fill")
        #expect(NoticeKind.failure.spoken("Nothing was written.") == "Problem: Nothing was written.")
        #expect(NoticeKind.success.spoken("Completed: x") == "Completed: x")
    }
}
