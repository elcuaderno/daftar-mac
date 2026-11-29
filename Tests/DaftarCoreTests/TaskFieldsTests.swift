import Testing

@testable import DaftarCore

@Suite struct TaskFieldsTests {
    @Test func readsEveryPart() throws {
        let fields = try #require(TaskLine.fields("    - [/] Call [[Alpha]] #work 🔼 🔁 every week 🆔 abc ⏳ 2026-10-24 📅 2026-10-30 ^block-1"))
        #expect(fields.status == "/")
        #expect(fields.text == "Call [[Alpha]] #work")
        #expect(fields.priority == "🔼")
        #expect(fields.recurring == "every week")
        #expect(fields.scheduled == "2026-10-24")
        #expect(fields.due == "2026-10-30")
        #expect(fields.other == [TaskMetadata.Meta(emoji: "🆔", value: "abc")])
        #expect(TaskLine.fields("Just a line") == nil)
    }

    @Test func writesInThePluginsOrderAndKeepsTheRest() throws {
        let raw = "    - [/] Call [[Alpha]] #work 🔼 🔁 every week 🆔 abc ⏳ 2026-10-24 📅 2026-10-30 ^block-1"
        var fields = try #require(TaskLine.fields(raw))
        // Unchanged fields write the same line.
        #expect(TaskLine.edited(raw, fields) == raw)
        fields.due = "2026-11-02"
        fields.priority = "⏫"
        fields.start = "2026-10-26"
        fields.recurring = nil
        #expect(TaskLine.edited(raw, fields) == "    - [/] Call [[Alpha]] #work ⏫ 🆔 abc 🛫 2026-10-26 ⏳ 2026-10-24 📅 2026-11-02 ^block-1")
    }

    @Test func aNewTaskIsWrittenFromItsFields() throws {
        var fields = TaskFields()
        #expect(TaskLine.written(fields) == nil)
        fields.text = "  Call Sara\n about the trip "
        #expect(TaskLine.written(fields) == "- [ ] Call Sara about the trip")
        fields.priority = "⏫"
        fields.created = "2026-11-11"
        fields.scheduled = "2026-11-14"
        fields.recurring = "every week"
        #expect(TaskLine.written(fields) == "- [ ] Call Sara about the trip ⏫ 🔁 every week ➕ 2026-11-11 ⏳ 2026-11-14")
        // What it writes reads back as the same fields.
        let line = try #require(TaskLine.written(fields))
        let read = try #require(TaskLine.fields(line))
        #expect(read.text == "Call Sara about the trip" && read.created == "2026-11-11" && read.scheduled == "2026-11-14")
        fields.status = "/"
        #expect(TaskLine.written(fields)?.hasPrefix("- [/] Call") == true)
    }

    @Test func theCreatedDateCanBeChanged() throws {
        let raw = "- [ ] Pay rent ➕ 2026-11-01 📅 2026-11-05"
        var fields = try #require(TaskLine.fields(raw))
        #expect(fields.created == "2026-11-01")
        fields.created = "2026-10-28"
        #expect(TaskLine.edited(raw, fields) == "- [ ] Pay rent ➕ 2026-10-28 📅 2026-11-05")
        fields.created = nil
        #expect(TaskLine.edited(raw, fields) == "- [ ] Pay rent 📅 2026-11-05")
    }

    @Test func aFieldClearedLeavesNoEmoji() throws {
        var fields = try #require(TaskLine.fields("> - [ ] Pay 📅 2026-10-30"))
        fields.due = nil
        fields.text = "Pay the rent"
        #expect(TaskLine.edited("> - [ ] Pay 📅 2026-10-30", fields) == "> - [ ] Pay the rent")
    }

    @Test func theEditIsRefusedWhenTheLineChanged() throws {
        let text = "# Tasks\n- [ ] One 📅 2026-10-30\n- [ ] Two\n"
        let before = try #require(TaskLine.fields("- [ ] One 📅 2026-10-30"))
        var after = before
        after.due = "2026-11-01"
        #expect(try VaultEdits.editTask(in: text, line: 1, before: before, fields: after) == "# Tasks\n- [ ] One 📅 2026-11-01\n- [ ] Two\n")
        #expect(throws: VaultEdits.Failure.taskMoved) { try VaultEdits.editTask(in: text, line: 2, before: before, fields: after) }
    }

    /// Load Again after a refused save finds the task the form showed, not
    /// whatever task is on its old line now.
    @Test func loadAgainFindsTheTaskALineAboveMoved() throws {
        let before = try #require(TaskLine.fields("- [ ] Book the train 📅 2026-12-03"))
        let now = "# Tasks\n- [ ] Call the bank\n- [ ] Pay rent 📅 2026-12-01\n- [ ] Book the train 📅 2026-12-03\n"
        let line = try #require(VaultEdits.taskLine(of: before, in: now, near: 2))
        #expect(line == 3)
        var after = before
        after.due = "2026-12-10"
        let written = try VaultEdits.editTask(in: now, line: line, before: before, fields: after)
        #expect(written.contains("- [ ] Book the train 📅 2026-12-10") && written.contains("- [ ] Pay rent 📅 2026-12-01"))
        // A line taken away above moves it up; a task ticked elsewhere is still found.
        #expect(VaultEdits.taskLine(of: before, in: "- [x] Book the train ✅ 2026-11-29\n", near: 2) == 0)
        // Gone, or two at the same distance: the form cannot know which, so none.
        #expect(VaultEdits.taskLine(of: before, in: "- [ ] Pay rent\n", near: 0) == nil)
        #expect(VaultEdits.taskLine(of: before, in: "- [ ] Book the train\n- [ ] x\n- [ ] Book the train\n", near: 1) == nil)
    }

    /// The task form corrects a done or a cancelled date: the date changes where it is, and nothing else does.
    @Test func aClosedDateIsCorrectedInPlace() throws {
        let done = "- [x] Ship ⏫ 📅 2026-10-30 ✅ 2026-11-02 ^ship"
        let before = try #require(TaskLine.fields(done))
        var after = before
        after.done = "2026-11-01"
        #expect(try VaultEdits.editTask(in: done + "\n", line: 0, before: before, fields: after) == "- [x] Ship ⏫ 📅 2026-10-30 ✅ 2026-11-01 ^ship\n")
        let cancelled = "- [-] Drop [reason:: no time] ❌ 2026-11-02"
        let was = try #require(TaskLine.fields(cancelled))
        var now = was
        now.cancelled = "2026-10-31"
        #expect(try VaultEdits.editTask(in: cancelled, line: 0, before: was, fields: now) == "- [-] Drop [reason:: no time] ❌ 2026-10-31")
    }

    @Test func aPriorityTakesNoValueAndADateOnlyADate() throws {
        let urgent = "- [ ] 🔺 urgent thing"
        let fields = try #require(TaskLine.fields(urgent))
        #expect(fields.priority == nil)
        #expect(fields.text == "🔺 urgent thing")
        #expect(TaskLine.edited(urgent, fields) == urgent)
        let split = TaskMetadata.split("Call 📅 tomorrow morning ⏫")
        #expect(split.text == "Call 📅 tomorrow morning")
        #expect(split.meta == [.init(emoji: "⏫", value: "")])
        // The recurrence keeps its words.
        #expect(TaskMetadata.split("Gym 🔁 every week").meta == [.init(emoji: "🔁", value: "every week")])
    }

    @Test func twoFieldsOfOneKindDropNothing() throws {
        for raw in ["- [ ] Move 📅 2026-10-25 then 📅 2026-10-26", "- [ ] Run 🔁 every day or 🔁 every week", "- [ ] Pick 🔼 ⏫"] {
            let fields = try #require(TaskLine.fields(raw))
            #expect(TaskLine.edited(raw, fields) == raw)
        }
    }

    @Test func onCompletionIsAField() throws {
        let fields = try #require(TaskLine.fields("- [ ] Bins 🔁 every day 🏁 delete 📅 2026-10-25"))
        #expect(fields.text == "Bins")
        #expect(fields.recurring == "every day")
        #expect(fields.due == "2026-10-25")
        #expect(fields.other == [TaskMetadata.Meta(emoji: "🏁", value: "delete")])
        #expect(TaskLine.edited("- [ ] Bins 🔁 every day 🏁 delete 📅 2026-10-25", fields) == "- [ ] Bins 🔁 every day 🏁 delete 📅 2026-10-25")
    }
}
