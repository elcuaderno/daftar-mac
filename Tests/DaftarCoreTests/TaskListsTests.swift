import Foundation
import Testing

@testable import DaftarCore

@Suite struct TaskListsTests {
    let today = Day(year: 2026, month: 11, day: 29)

    private func tasks(_ text: String, path: String = "Tasks/Work.md") -> [VaultTask] {
        NoteParser.parse(text).tasks.map { VaultTask(path: path, task: $0) }
    }

    @Test func aPassedScheduledDayIsSlippedAndOnlyAPassedDueDayIsOverdue() {
        let groups = TaskLists.groups(
            tasks("""
                - [ ] planned ⏳ 2026-11-01
                - [ ] deadline 📅 2026-11-20
                - [ ] both ⏳ 2026-11-01 📅 2026-12-20
                - [ ] now ⏳ 2026-11-29
                - [ ] soon 📅 2026-12-02
                - [ ] far 📅 2027-01-02
                - [ ] undated
                """), today: today)
        #expect(groups.slipped.map(\.task.text) == ["planned"])
        #expect(groups.overdue.map(\.task.text) == ["deadline"])
        #expect(groups.today.map(\.task.text) == ["now"])
        #expect(groups.upcoming.map(\.task.text) == ["soon"])
        #expect(groups.inProgress.isEmpty && groups.waiting.isEmpty)
    }

    @Test func aTaskUnderWayIsInProgressWithOrWithoutADay() {
        let groups = TaskLists.groups(
            tasks("""
                - [/] dated ⏳ 2026-11-01
                - [/] undated
                - [/] ahead ⏳ 2027-03-01
                """), today: today)
        #expect(groups.inProgress.map(\.task.text) == ["dated", "ahead", "undated"])
        #expect(groups.slipped.map(\.task.text) == ["dated"])
    }

    @Test func aSlippedTaskWithAReasonWaits() {
        let groups = TaskLists.groups(
            tasks("""
                - [ ] blocked [reason:: needs the key] ⏳ 2026-11-01
                - [ ] someday [reason:: after the move]
                - [ ] due all the same [reason:: late] 📅 2026-11-02
                - [ ] ahead [reason:: later] ⏳ 2026-11-30
                """), today: today)
        #expect(groups.waiting.map(\.task.text) == ["blocked", "someday"])
        #expect(groups.overdue.map(\.task.text) == ["due all the same"])
        #expect(groups.upcoming.map(\.task.text) == ["ahead"])
        #expect(groups.slipped.isEmpty)
    }

    @Test func aGroupIsInTheBoardsOrderDayThenPriority() {
        let groups = TaskLists.groups(
            tasks("""
                - [ ] low ⏳ 2026-11-29 🔽
                - [ ] plain ⏳ 2026-11-29
                - [ ] high ⏳ 2026-11-29 ⏫
                """), today: today)
        #expect(groups.today.map(\.task.text) == ["high", "plain", "low"])
    }

    @Test func aBoxWithNoDayOutsideTheTaskFoldersIsAChecklistItem() {
        let learning = tasks("- [/] read the chapter\n- [/] dated ⏳ 2026-11-29", path: "Learning/Go.md")
        let work = tasks("- [/] ship it")
        let groups = TaskLists.groups(learning + work, today: today, folders: ["Tasks"])
        #expect(groups.inProgress.map(\.task.text) == ["dated", "ship it"])
        #expect(TaskLists.groups(learning + work, today: today).inProgress.count == 3)
        #expect(TaskLists.inFolders("Tasks/Work.md", ["Tasks/"]) && !TaskLists.inFolders("Tasksy/Work.md", ["Tasks"]))
    }

    @Test func doneThisWeekCountsTheSevenDaysThatEndToday() {
        let groups = TaskLists.groups(
            tasks("""
                - [x] a ✅ 2026-11-29
                - [x] b ✅ 2026-11-23
                - [x] c ✅ 2026-11-22
                - [-] d ❌ 2026-11-29
                """), today: today)
        #expect(groups.doneThisWeek == 2)
    }

    @Test func theProjectIsTheNearestHeadingOfLevelOneOrTwo() {
        let parsed = NoteParser.parse("- [ ] top\n## Kit\n- [ ] a\n### Later\n- [ ] b\n## Trip\n- [ ] c\n").tasks
        #expect(parsed.map(\.project) == ["", "Kit", "Kit", "Trip"])
        #expect(parsed.map(\.section) == ["", "Kit", "Later", "Trip"])
        #expect(parsed.map(\.group) == ["", "Kit", "Kit", "Trip"])
    }

    @Test func aSubTasksParentIsTheNearestTaskIndentedLess() {
        let parsed = NoteParser.parse("""
            - [ ] parent
                - [x] one
                - [ ] two
                    - [ ] deep
            - [ ] next
            plain text
                - [ ] stray
            ## Other
                - [ ] indented alone
            """).tasks
        #expect(parsed.map(\.parent) == [nil, 0, 0, 2, nil, nil, nil])
        #expect(parsed.map(\.indent) == [0, 4, 4, 8, 0, 4, 4])
    }

    @Test func sectionsCutAListByProjectAndFoldSubTasksUnderTheirParents() {
        let note = """
            ## Kit
            - [ ] parent ⏳ 2026-11-01
                - [x] one ✅ 2026-11-02
                - [ ] two ⏳ 2026-11-03
                    - [ ] deep ⏳ 2026-11-04
                - [-] dropped ❌ 2026-11-02
            ## Trip
            - [ ] book ⏳ 2026-11-02
            ## Kit
            - [ ] alone ⏳ 2026-11-05
            """
        let all = NoteParser.parse(note).tasks
        let open = all.filter { $0.isOpen(in: .current) }.map { VaultTask(path: "Tasks/Work.md", task: $0) }
        let sections = TaskLists.sections(TaskBoard.sortedOpen(open)) { _ in all }
        #expect(sections.map(\.project) == ["Kit", "Trip"])
        #expect(sections[0].rows.map(\.task.task.text) == ["parent", "alone"])
        #expect(sections[0].rows[0].children.map(\.task.text) == ["two", "deep"])
        #expect(sections[0].rows[0].progress == TaskLists.Progress(done: 1, total: 2))
        #expect(sections[0].count == 4 && sections[1].count == 1)
    }

    @Test func aSubTaskWhoseParentIsNotInTheListSaysItsParent() {
        let all = NoteParser.parse("- [ ] parent\n    - [ ] child ⏳ 2026-11-03\n").tasks
        let sections = TaskLists.sections([VaultTask(path: "a.md", task: all[1])]) { _ in all }
        #expect(sections[0].rows[0].parent == "parent")
        #expect(sections[0].rows[0].children.isEmpty)
    }

    @Test func aDayIsSaidNextToToday() {
        func label(_ text: String, due: Bool = false) -> String { RelativeDay.label(Day(text)!, today: today, due: due) }
        #expect(label("2026-11-29") == "today")
        #expect(label("2026-11-30") == "tomorrow")
        #expect(label("2026-11-28") == "yesterday")
        #expect(label("2026-12-03") == "Thu")
        #expect(label("2026-12-12") == "12 Dec")
        #expect(label("2027-01-12") == "12 Jan 2027")
        #expect(label("2026-11-24") == "5 days ago")
        #expect(label("2026-11-24", due: true) == "5 days late")
        #expect(label("2026-10-14") == "6 weeks ago")
        #expect(label("2026-08-25") == "3 months ago")
    }

    @Test func aTasksTextIsReadAsRuns() {
        #expect(TaskText.runs("Call Sara") == [.plain("Call Sara")])
        #expect(
            TaskText.runs("Pay **now** with `gopass` — see [[Spain/Immigration Lawyer|the lawyer]] and [[Notes#Plan]] #kit")
                == [
                    .plain("Pay "), .bold("now"), .plain(" with "), .code("gopass"), .plain(" — see "),
                    .link(label: "the lawyer", target: "Spain/Immigration Lawyer"), .plain(" and "),
                    .link(label: "Notes › Plan", target: "Notes#Plan"), .plain(" "), .tag("#kit"),
                ])
        #expect(TaskText.runs("ie-assignments#9 and snake_case_name") == [.plain("ie-assignments#9 and snake_case_name")])
        #expect(TaskText.runs("a _contrato_ at [site](https://example.com)") == [.plain("a "), .italic("contrato"), .plain(" at "), .web(label: "site", address: "https://example.com")])
        #expect(TaskText.plain("==🔴never== do **this**") == "never do this")
        #expect(TaskText.links("[[A]] then [[A]] and [[B|b]]").map(\.target) == ["A", "B"])
    }
}
