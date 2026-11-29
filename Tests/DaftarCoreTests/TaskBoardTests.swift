import Foundation
import Testing

@testable import DaftarCore

@Suite struct TaskBoardTests {
    let today = Day(year: 2026, month: 10, day: 25)

    func task(_ raw: String, path: String = "Tasks/Work.md", line: Int = 0) -> VaultTask {
        VaultTask(path: path, task: TaskLine.parse(raw, line: line, section: "Kit")!)
    }

    @Test func statusColumnsKeepRecentlyClosedOnly() {
        let tasks = [
            task("- [ ] Write 📅 2026-10-27", line: 0),
            task("- [ ] Urgent ⏫ 📅 2026-10-27", line: 1),
            task("- [/] Build", line: 2),
            task("- [x] Shipped ✅ 2026-10-20", line: 3),
            task("- [x] Long ago ✅ 2026-01-01", line: 4),
            task("- [-] Dropped ❌ 2026-10-24", line: 5),
        ]
        let columns = TaskBoard.columns(tasks, by: .status, today: today)
        #expect(columns.map(\.id) == ["todo", "doing", "done", "cancelled"])
        // The same day: the higher priority first.
        #expect(columns[0].tasks.map(\.task.text) == ["Urgent", "Write"])
        #expect(columns[1].tasks.map(\.task.text) == ["Build"])
        #expect(columns[2].tasks.map(\.task.text) == ["Shipped"])
        #expect(columns[3].tasks.map(\.task.text) == ["Dropped"])
        #expect(TaskBoard.columns(tasks, by: .status, today: today, closedWithin: nil)[2].tasks.count == 2)
    }

    @Test func dayColumns() {
        let tasks = [
            task("- [ ] Late 📅 2026-10-20"), task("- [ ] Planned ⏳ 2026-10-20"), task("- [ ] Now ⏳ 2026-10-25"), task("- [ ] Next 📅 2026-10-26"),
            task("- [ ] Soon 📅 2026-11-01"), task("- [ ] Far 📅 2026-12-01"), task("- [ ] Whenever"), task("- [x] Done 📅 2026-10-25"),
        ]
        let columns = TaskBoard.columns(tasks, by: .day, today: today)
        #expect(columns.map { $0.tasks.map(\.task.text) } == [["Late"], ["Planned"], ["Now"], ["Next"], ["Soon"], ["Far"], ["Whenever"]])
        // Only a due day that passed is overdue: a scheduled one slipped.
        #expect(columns.map(\.id) == ["overdue", "slipped", "today", "tomorrow", "week", "later", "none"])
        #expect(columns[0].drop == nil && columns[1].drop == nil && columns[5].drop == nil)
        #expect(columns[2].drop == .due("2026-10-25") && columns[6].drop == .due(nil))
    }

    @Test func aColumnThatTakesNoDropSaysWhyAndGoesWhenEmpty() {
        let tasks = [task("- [ ] Late 📅 2026-10-20", line: 0), task("- [ ] Now ⏳ 2026-10-25", line: 1), task("- [/] Build", line: 2), task("- [x] Shipped ✅ 2026-10-20", line: 3)]
        let day = TaskBoard.columns(tasks, by: .day, today: today)
        // A reason for each column with no drop, and for no other.
        #expect(day.allSatisfy { ($0.drop == nil) == ($0.refuses != nil) })
        #expect(day.first { $0.id == "overdue" }?.refuses == TaskBoard.Refusal.overdue)
        #expect(day.first { $0.id == "later" }?.refuses == TaskBoard.Refusal.later)
        // Slipped and Later are empty and take no drop: gone. Tomorrow and Next 7 Days are empty and stay to drop on.
        #expect(TaskBoard.visible(day).map(\.id) == ["overdue", "today", "tomorrow", "week", "none"])
        // By status every column takes a drop: all stay, and none refuses.
        let status = TaskBoard.columns(tasks, by: .status, today: today)
        #expect(TaskBoard.visible(status) == status && status.allSatisfy { $0.refuses == nil })
        for grouping in TaskBoard.Grouping.allCases {
            let columns = TaskBoard.columns(tasks, by: grouping, today: today)
            // Hiding a column never hides a task.
            #expect(TaskBoard.visible(columns).flatMap(\.tasks) == columns.flatMap(\.tasks))
            if grouping == .file || grouping == .project { #expect(columns.allSatisfy { $0.refuses == TaskBoard.Refusal.grouping }) }
        }
        #expect(TaskBoard.visible(TaskBoard.columns([], by: .day, today: today)).map(\.id) == ["today", "tomorrow", "week", "none"])
        // The reason is part of what a column is: a kept value must not hide a change of it.
        #expect(TaskBoard.Column(id: "a", title: "A", tasks: [], drop: nil, refuses: "x") != TaskBoard.Column(id: "a", title: "A", tasks: [], drop: nil))
        #expect(TaskBoard.Column(id: "a", title: "A", tasks: [], drop: .due(nil), refuses: "x").refuses == nil)
    }

    @Test func projectColumnsAreANotesProjectsInItsOrder() {
        let work = NoteParser.parse("## Trip\n- [ ] book\n### Later\n- [ ] pack\n## Kit\n- [ ] buy\n- [x] done\n").tasks.map { VaultTask(path: "Tasks/Work.md", task: $0) }
        let home = NoteParser.parse("- [ ] call\n").tasks.map { VaultTask(path: "Tasks/Home.md", task: $0) }
        let columns = TaskBoard.columns(work + home, by: .project, today: today)
        #expect(columns.map(\.title) == ["Home", "Work › Trip", "Work › Kit"])
        #expect(columns[1].tasks.map(\.task.text) == ["book", "pack"])
    }

    @Test func aCardMovesToEveryColumnThatTakesADropButItsOwn() {
        let build = task("- [/] Build", line: 2), late = task("- [ ] Late 📅 2026-10-20", line: 3)
        let tasks = [task("- [ ] Write 📅 2026-10-27", line: 0), build, late]
        let status = TaskBoard.columns(tasks, by: .status, today: today)
        #expect(TaskBoard.targets(for: build, in: status).map(\.id) == ["todo", "done", "cancelled"])
        #expect(TaskBoard.targets(from: "doing", in: status).map(\.id) == ["todo", "done", "cancelled"])
        #expect(TaskBoard.targets(for: late, in: status).map(\.id) == ["doing", "done", "cancelled"])
        // By day: Overdue, Slipped and Later take no drop, and an overdue card is in none of the ones that do.
        let day = TaskBoard.columns(tasks, by: .day, today: today)
        #expect(TaskBoard.targets(for: late, in: day).map(\.id) == ["today", "tomorrow", "week", "none"])
        #expect(TaskBoard.targets(for: build, in: day).map(\.id) == ["today", "tomorrow", "week"])
        #expect(TaskBoard.targets(for: build, in: day) == TaskBoard.targets(from: "none", in: day))
        // A task on no column of the board can go to each.
        #expect(TaskBoard.targets(for: task("- [ ] Elsewhere", line: 9), in: status).count == 4)
        // By file and by project nothing is written by a drop: no target.
        #expect(TaskBoard.targets(for: build, in: TaskBoard.columns(tasks, by: .file, today: today)).isEmpty)
        #expect(TaskBoard.targets(for: build, in: TaskBoard.columns(tasks, by: .project, today: today)).isEmpty)
    }

    @Test func theArrowsGoFromCardToCard() {
        // To Do: A, B, C. In Progress: none. Done: D. Cancelled: E, F.
        let tasks = [
            task("- [ ] A 📅 2026-10-26", line: 0), task("- [ ] B 📅 2026-10-27", line: 1), task("- [ ] C 📅 2026-10-28", line: 2),
            task("- [x] D ✅ 2026-10-24", line: 3), task("- [-] E ❌ 2026-10-24", line: 4), task("- [-] F ❌ 2026-10-23", line: 5),
        ]
        let columns = TaskBoard.columns(tasks, by: .status, today: today)
        let id = { (line: Int) in tasks[line].id }
        // Up and down within the column, held at its ends.
        #expect(TaskBoard.step(from: id(1), .down, in: columns) == id(2))
        #expect(TaskBoard.step(from: id(2), .down, in: columns) == id(2))
        #expect(TaskBoard.step(from: id(1), .up, in: columns) == id(0))
        #expect(TaskBoard.step(from: id(0), .up, in: columns) == id(0))
        // Right passes the empty In Progress, at the row Done has: its last.
        #expect(TaskBoard.step(from: id(2), .right, in: columns) == id(3))
        #expect(TaskBoard.step(from: id(1), .right, in: columns) == id(3))
        // The same row where the column has one.
        #expect(TaskBoard.step(from: id(3), .right, in: columns) == id(4))
        #expect(TaskBoard.step(from: id(5), .left, in: columns) == id(3))
        #expect(TaskBoard.step(from: id(3), .left, in: columns) == id(0))
        // Nowhere past the edges.
        #expect(TaskBoard.step(from: id(0), .left, in: columns) == id(0))
        #expect(TaskBoard.step(from: id(5), .right, in: columns) == id(5))
        // No card yet, or one the filter took away: the first card.
        #expect(TaskBoard.step(from: nil, .down, in: columns) == id(0))
        #expect(TaskBoard.step(from: "Tasks/Gone.md:3", .right, in: columns) == id(0))
        #expect(TaskBoard.step(from: nil, .down, in: TaskBoard.columns([], by: .status, today: today)) == nil)
    }

    @Test func shiftArrowsMoveACardToTheNextColumnThatTakesIt() {
        let tasks = [task("- [ ] Late 📅 2026-10-20", line: 0), task("- [ ] Now 📅 2026-10-25", line: 1), task("- [ ] Far 📅 2026-12-01", line: 2)]
        let status = TaskBoard.columns(tasks, by: .status, today: today)
        #expect(TaskBoard.neighbourDrop(of: "todo", .right, in: status)?.column.id == "doing")
        #expect(TaskBoard.neighbourDrop(of: "todo", .right, in: status)?.drop == .status("/"))
        #expect(TaskBoard.neighbourDrop(of: "todo", .left, in: status) == nil)
        #expect(TaskBoard.neighbourDrop(of: "cancelled", .right, in: status) == nil)
        #expect(TaskBoard.neighbourDrop(of: "done", .left, in: status)?.column.id == "doing")
        #expect(TaskBoard.neighbourDrop(of: "todo", .down, in: status) == nil)
        // By day the columns that take no drop are passed over.
        let day = TaskBoard.columns(tasks, by: .day, today: today)
        #expect(TaskBoard.neighbourDrop(of: "overdue", .right, in: day)?.column.id == "today")
        #expect(TaskBoard.neighbourDrop(of: "today", .left, in: day) == nil)
        #expect(TaskBoard.neighbourDrop(of: "later", .right, in: day)?.drop == .due(nil))
        #expect(TaskBoard.neighbourDrop(of: "later", .left, in: day)?.column.id == "week")
        // By file nothing moves, and a column that is not there goes nowhere.
        let file = TaskBoard.columns(tasks, by: .file, today: today)
        #expect(TaskBoard.neighbourDrop(of: file[0].id, .right, in: file) == nil)
        #expect(TaskBoard.neighbourDrop(of: "nowhere", .right, in: status) == nil)
    }

    @Test func fileColumns() {
        let tasks = [task("- [ ] B", path: "Tasks/Zeta.md"), task("- [ ] A", path: "Tasks/Alpha.md"), task("- [x] C", path: "Tasks/Beta.md")]
        #expect(TaskBoard.columns(tasks, by: .file, today: today).map(\.title) == ["Alpha", "Zeta"])
    }

    @Test func aDropWritesTheLine() {
        let date = today.description
        #expect(TaskBoard.moved("- [ ] Write 📅 2026-10-27", to: .status("/"), today: today) == ["- [/] Write 📅 2026-10-27"])
        #expect(TaskBoard.moved("- [/] Write", to: .status("x"), today: today) == ["- [x] Write ✅ \(date)"])
        #expect(TaskBoard.moved("- [ ] Write", to: .status("-"), today: today) == ["- [-] Write ❌ \(date)"])
        #expect(TaskBoard.moved("- [x] Write ✅ 2026-10-20", to: .status(" "), today: today) == ["- [ ] Write"])
        #expect(TaskBoard.moved("- [x] Write ✅ 2026-10-20", to: .status("/"), today: today) == ["- [/] Write"])
        #expect(TaskBoard.moved("- [ ] Write", to: .status(" "), today: today) == nil)
        #expect(TaskBoard.moved("- [ ] Write 📅 2026-10-27", to: .due("2026-10-25"), today: today) == ["- [ ] Write 📅 2026-10-25"])
        #expect(TaskBoard.moved("- [ ] Write 📅 2026-10-27", to: .due(nil), today: today) == ["- [ ] Write"])
        // A recurring task is ticked as a click ticks it: the next one comes above.
        let recurring = TaskBoard.moved("- [ ] Water 🔁 every week 📅 2026-10-25", to: .status("x"), today: today)
        #expect(recurring == ["- [ ] Water 🔁 every week 📅 2026-11-01", "- [x] Water 🔁 every week 📅 2026-10-25 ✅ \(date)"])
    }

    @Test func aDropRefusesALineThatChanged() throws {
        let text = "# Kit\n- [ ] Write\n- [ ] Read\n"
        let shown = task("- [ ] Write").task
        #expect(try VaultEdits.moveTask(in: text, line: 1, task: shown, to: .status("/"), today: today) == "# Kit\n- [/] Write\n- [ ] Read\n")
        #expect(throws: VaultEdits.Failure.taskMoved) { try VaultEdits.moveTask(in: text, line: 2, task: shown, to: .status("/"), today: today) }
    }
}

@Suite struct PostponeTests {
    let today = Day(year: 2026, month: 10, day: 26)

    func postponed(_ raw: String, _ amount: TaskLine.Postpone) -> String? {
        TaskBoard.moved(raw, to: .postpone(amount), today: today)?.first
    }

    @Test func theDueDateMovesOnFromItselfOrFromToday() {
        #expect(postponed("- [ ] Report 📅 2026-10-30", .day) == "- [ ] Report 📅 2026-10-31")
        #expect(postponed("- [ ] Report 📅 2026-10-30", .month) == "- [ ] Report 📅 2026-11-30")
        // Overdue: from today, so it is not overdue again at once.
        #expect(postponed("- [ ] Report 📅 2026-10-01", .week) == "- [ ] Report 📅 2026-11-02")
        #expect(postponed("- [ ] Report 📅 2026-10-26", .twoDays) == "- [ ] Report 📅 2026-10-28")
    }

    @Test func withoutADueDateTheScheduledThenTheStartDateMoves() {
        #expect(postponed("- [ ] Plan ⏳ 2026-10-27 🛫 2026-10-20", .threeDays) == "- [ ] Plan 🛫 2026-10-20 ⏳ 2026-10-30")
        #expect(postponed("- [/] Plan 🛫 2026-10-20 ^id-1", .twoWeeks) == "- [/] Plan 🛫 2026-11-09 ^id-1")
    }

    @Test func aTaskWithNoDateOrClosedStays() {
        #expect(postponed("- [ ] No date", .day) == nil)
        #expect(postponed("- [x] Done 📅 2026-10-30 ✅ 2026-10-25", .day) == nil)
        #expect(postponed("- [-] Dropped 📅 2026-10-30", .day) == nil)
        #expect(postponed("- [ ] Bad date 📅 2026-13-40", .day) == nil)
    }

    @Test func aDayColumnMovesTheDateTheCardIsFiledBy() {
        let today = Day("2026-10-25")!
        // Filed by its scheduled date: that date moves, and no due date is added beside a stale one.
        #expect(TaskBoard.moved("- [ ] Plan ➕ 2026-10-01 ⏳ 2026-10-20", to: .due("2026-10-25"), today: today) == ["- [ ] Plan ➕ 2026-10-01 ⏳ 2026-10-25"])
        #expect(TaskBoard.moved("- [ ] Plan ⏳ 2026-10-25", to: .due("2026-10-25"), today: today) == nil)
        // No Date takes the card off both dates, or it would stay where it is.
        #expect(TaskBoard.moved("- [ ] Plan ⏳ 2026-10-20", to: .due(nil), today: today) == ["- [ ] Plan"])
        #expect(TaskBoard.moved("- [ ] Plan ⏳ 2026-10-20 📅 2026-10-27", to: .due(nil), today: today) == ["- [ ] Plan"])
        #expect(TaskBoard.moved("- [ ] Plan", to: .due(nil), today: today) == nil)
        // With both, the due date is the one it is filed by; with neither, it gets a due date.
        #expect(TaskBoard.moved("- [ ] Plan ⏳ 2026-10-20 📅 2026-10-27", to: .due("2026-10-26"), today: today) == ["- [ ] Plan ⏳ 2026-10-20 📅 2026-10-26"])
        #expect(TaskBoard.moved("- [ ] Plan", to: .due("2026-10-26"), today: today) == ["- [ ] Plan 📅 2026-10-26"])
        // The card lands in the column it was dropped on.
        let moved = TaskBoard.moved("- [ ] Plan ⏳ 2026-10-20", to: .due("2026-10-26"), today: today)![0]
        #expect(TaskLine.parse(moved, line: 0, section: "")?.day == "2026-10-26")
    }
}
