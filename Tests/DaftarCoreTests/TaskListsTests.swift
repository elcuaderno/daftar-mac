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
        // Under way is not a plan that slipped (`docs/specs/redesign.md`, 7.3).
        #expect(groups.slipped.isEmpty)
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

    /// A task in a quote or a callout is no sub-task of a task outside it,
    /// and a task after the quote is no sub-task of one inside it.
    @Test func aTaskInAQuoteIsNoSubTaskOfOneOutside() {
        let parsed = NoteParser.parse("""
            - [x] Ship ✅ 2026-11-01
            >     - [ ] Quoted under nothing
            > - [ ] Write the post
            >     - [ ] Draft
                - [ ] After the quote
            - [ ] After
                - [ ] Under
            """).tasks
        #expect(parsed.map(\.parent) == [nil, nil, nil, 2, nil, nil, 5])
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
        #expect(TaskText.runs("~~old~~ and *new one*") == [.strikethrough("old"), .plain(" and "), .italic("new one")])
        #expect(TaskText.runs("5 * 3 * 2 and *.log ~5 €") == [.plain("5 * 3 * 2 and *.log ~5 €")])
        #expect(TaskText.links("[[A]] then [[A]] and [[B|b]]").map(\.target) == ["A", "B"])
    }

    /// Two projects of [each] tasks in one note, as a card's sections.
    private func projects(_ each: Int, children: Int = 0) -> [TaskLists.Section] {
        var text = ""
        for project in ["Kit", "Trip"] {
            text += "## \(project)\n"
            for index in 0..<each { text += "- [ ] \(project) \(index) ⏳ 2026-11-01\n" }
            for index in 0..<children { text += "    - [ ] \(project) sub \(index) ⏳ 2026-11-01\n" }
        }
        let parsed = NoteParser.parse(text).tasks
        return TaskLists.sections(parsed.map { VaultTask(path: "Tasks/Work.md", task: $0) }) { _ in parsed }
    }

    @Test func theCursorGoesThroughTheCardsInOrderAndStopsAtTheEnds() {
        let overdue = TaskLists.Cursor.Card(title: "Overdue", sections: projects(1), folds: false)
        let slipped = TaskLists.Cursor.Card(title: "Slipped", sections: projects(2))
        let cursor = TaskLists.Cursor(cards: [overdue, slipped], folds: TodayFolds())
        // Short cards have no headings: the places are the rows, a task once for each card it is in.
        #expect(cursor.places.map { $0.card + " " + ($0.task?.task.text ?? "-") } == [
            "Overdue Kit 0", "Overdue Trip 0", "Slipped Kit 0", "Slipped Kit 1", "Slipped Trip 0", "Slipped Trip 1",
        ])
        #expect(Set(cursor.places.map(\.id)).count == 6 && cursor.places.allSatisfy { !$0.folds })
        let first = cursor.moved(from: nil, by: 1), last = cursor.moved(from: nil, by: -1)
        #expect(first == cursor.places[0].id && last == cursor.places[5].id)
        #expect(cursor.moved(from: first, by: -1) == first && cursor.moved(from: last, by: 1) == last)
        // From the end of one card to the start of the next.
        #expect(cursor.moved(from: cursor.places[1].id, by: 1) == cursor.places[2].id)
        // A place that is gone is no place.
        #expect(cursor.moved(from: "gone", by: 1) == first)
        #expect(cursor.place(first)?.task?.task.text == "Kit 0" && cursor.place(nil) == nil)
    }

    @Test func theCursorSkipsWhatIsFoldedAndStandsOnAHeading() {
        // Eleven tasks a project: over twenty, so the projects start folded and only their headings are places.
        let card = TaskLists.Cursor.Card(title: "Slipped", sections: projects(11))
        var folds = TodayFolds()
        var cursor = TaskLists.Cursor(cards: [card], folds: folds)
        #expect(cursor.places.count == 2 && cursor.places.allSatisfy { $0.task == nil && $0.folds })
        #expect(cursor.places[0].id == TodayFolds.id(card: "Slipped", section: card.sections[0].id))
        // Opened, its rows come between the two headings.
        folds.flip(cursor.places[0].id)
        cursor = TaskLists.Cursor(cards: [card], folds: folds)
        #expect(cursor.places.count == 13 && cursor.places[12].task == nil)
        #expect(cursor.places[1].section == cursor.places[0].id && cursor.places[1].folds)
        // Four sub-tasks are one line until asked for; three are places under their parent.
        let many = TaskLists.Cursor(cards: [.init(title: "Slipped", sections: projects(1, children: 4))], folds: TodayFolds())
        #expect(many.places.map { $0.task?.task.text } == [nil, "Kit 0", nil, "Trip 0"])
        let few = TaskLists.Cursor(cards: [.init(title: "Slipped", sections: projects(1, children: 3))], folds: TodayFolds())
        #expect(few.places.map { $0.task?.task.text } == [nil, "Kit 0", "Kit sub 0", "Kit sub 1", "Kit sub 2", nil, "Trip 0", "Trip sub 0", "Trip sub 1", "Trip sub 2"])
    }

    @Test func theSelectionGoesToTheNextRowWhenItsOwnLeaves() {
        let cursor = TaskLists.Cursor(cards: [.init(title: "Overdue", sections: projects(1), folds: false)], folds: TodayFolds())
        let ids = cursor.places.map(\.id)
        #expect(cursor.after(removing: ids[0]) == ids[1])
        // The last one gives it to the one before.
        #expect(cursor.after(removing: ids[1]) == ids[0])
        #expect(cursor.after(removing: "gone") == nil)
        let one = TaskLists.Cursor([cursor.places[0]])
        #expect(one.after(removing: ids[0]) == nil)
        // A task under way is in two cards: ticked in one, it leaves both, and the selection goes past it.
        let twice = TaskLists.Cursor(
            cards: [.init(title: "Due today", sections: projects(1), folds: false), .init(title: "In progress", sections: projects(1))], folds: TodayFolds())
        #expect(twice.after(removing: twice.places[1].id) == twice.places[2].id)
        #expect(twice.after(removing: twice.places[0].id) == twice.places[1].id)
        #expect(twice.after(removing: twice.places[3].id) == twice.places[2].id)
        // A row that left by another hand: the row now at its place has the selection.
        #expect(cursor.resolved(ids[1], at: 1) == ids[1] && cursor.resolved("gone", at: 1) == ids[1])
        #expect(cursor.resolved("gone", at: 9) == ids[1] && cursor.resolved(nil, at: 0) == nil)
        #expect(cursor.index(of: ids[1]) == 1 && cursor.isOpen(cursor.places[0]))
        let none = TaskLists.Cursor()
        #expect(none.moved(from: nil, by: 1) == nil && none.moved(from: "x", by: -1) == nil)
    }

    @Test func aProjectsHeadingIsFoundByItsLineAndNotItsName() {
        let text = """
            - [ ] loose ⏳ 2026-11-01
            ## Work
            - [ ] first ⏳ 2026-11-01
            ### Detail
            - [ ] deeper ⏳ 2026-11-01
            ## Home
            - [ ] chores ⏳ 2026-11-01
            ## Work
            - [ ] second ⏳ 2026-11-01
            """
        let parsed = NoteParser.parse(text)
        let headings = Sections.headings(in: text)
        let listed = parsed.tasks.map { VaultTask(path: "Tasks/Work.md", task: $0) }
        // Each task alone, so the two Work sections are two sections, as two notes would make them.
        func line(_ words: String) -> Int? {
            let task = listed.filter { $0.task.text == words }
            return TaskLists.sections(task) { _ in parsed.tasks }.first.flatMap { TaskLists.headingLine(of: $0, in: headings) }
        }
        #expect(line("first") == 1 && line("second") == 7)
        // A ### under a project does not split it: the task is filed under the ## above.
        #expect(line("deeper") == 1 && line("chores") == 5)
        // Above every heading there is no section to file in.
        #expect(line("loose") == nil)
        // Under a ### with no project above, the ### is the section.
        let lone = "### Inbox\n- [ ] note ⏳ 2026-11-01\n"
        let loneTasks = NoteParser.parse(lone).tasks
        let section = TaskLists.sections(loneTasks.map { VaultTask(path: "A.md", task: $0) }) { _ in loneTasks }[0]
        #expect(section.project == "Inbox" && TaskLists.headingLine(of: section, in: Sections.headings(in: lone)) == 0)
        // A heading renamed since the list was made is not a place.
        #expect(TaskLists.headingLine(of: section, in: [Heading(level: 3, text: "Other", line: 0)]) == nil)
    }

    @Test func quickAddMakesATaskForTodayAsNewTaskWritesIt() throws {
        #expect(TaskLists.quickTask("   ", today: today) == nil)
        let fields = try #require(TaskLists.quickTask("  Buy **milk**  ", today: today))
        #expect(TaskLine.written(fields) == "- [ ] Buy **milk** ➕ 2026-11-29 ⏳ 2026-11-29")
        // It is in Due today at once.
        let groups = TaskLists.groups(tasks(TaskLine.written(fields)!), today: today)
        #expect(groups.today.map(\.task.text) == ["Buy **milk**"])
        // A date typed is that field, written once; a pasted task line is that task.
        #expect(TaskLists.quickTask("Call the bank ⏳ 2026-12-05", today: today).flatMap(TaskLine.written) == "- [ ] Call the bank ➕ 2026-11-29 ⏳ 2026-12-05")
        #expect(TaskLists.quickTask("Pay rent 📅 2026-12-01 ⏫", today: today).flatMap(TaskLine.written) == "- [ ] Pay rent ⏫ ➕ 2026-11-29 ⏳ 2026-11-29 📅 2026-12-01")
        #expect(TaskLists.quickTask("- [ ] Book the train", today: today).flatMap(TaskLine.written) == "- [ ] Book the train ➕ 2026-11-29 ⏳ 2026-11-29")
        #expect(TaskLists.quickTask("- [ ] ", today: today) == nil)
    }

    @Test func theMenuSharesItsRowsAndSaysWhatItLeftOut() {
        var text = ""
        for index in 0..<12 { text += "- [ ] late \(index) 📅 2026-11-0\(index % 9 + 1)\n" }
        for index in 0..<5 { text += "- [ ] now \(index) 📅 2026-11-29\n" }
        var groups = TaskLists.groups(tasks(text), today: today)
        #expect(groups.overdue.count == 12 && groups.today.count == 5)
        var slices = TaskLists.menu(groups)
        #expect(slices.map(\.kind) == [.overdue, .today])
        // Ten rows in all; the overdue fill what is left after today's first.
        #expect(slices.map(\.tasks.count) == [9, 1] && slices.map(\.hidden) == [3, 4])
        #expect(slices.map(\.total) == [12, 5] && slices.reduce(0) { $0 + $1.tasks.count } == 10)
        #expect(slices[1].title == "Due today" && slices[0].title == "Overdue")
        // Under way: three at most, first, and a dated one is not shown twice.
        text = ""
        for index in 0..<5 { text += "- [/] doing \(index)\n" }
        text += "- [/] doing today 📅 2026-11-29\n- [ ] now 📅 2026-11-29\n"
        groups = TaskLists.groups(tasks(text), today: today)
        #expect(groups.inProgress.count == 6 && groups.today.count == 2)
        slices = TaskLists.menu(groups)
        #expect(slices.map(\.kind) == [.inProgress, .today])
        #expect(slices[0].tasks.count == 3 && slices[0].hidden == 3)
        let shown = slices.flatMap(\.tasks).map(\.id)
        #expect(Set(shown).count == shown.count)
        #expect(slices[1].total + slices[0].total == 7)
        // A budget smaller than the lists: the first ones get a row each.
        #expect(TaskLists.menu(groups, limit: 1).map(\.tasks.count) == [1, 0])
        // Nothing open, no slice.
        #expect(TaskLists.menu(TaskLists.Groups()).isEmpty)
    }

    @Test func theDigestIsTitledByWhatPressesMostAndNamesTheTasks() throws {
        func made(_ prefix: String, _ count: Int) -> [VaultTask] {
            tasks((0..<count).map { "- [ ] \(prefix) \($0)" }.joined(separator: "\n"))
        }
        #expect(TaskLists.digest(due: [], overdue: [], slipped: []) == nil)
        // Nothing due but some overdue: the alert says so, never "Nothing due today".
        var digest = try #require(TaskLists.digest(due: [], overdue: made("late", 3), slipped: made("slip", 2)))
        #expect(digest.title == "3 overdue, 2 slipped")
        #expect(digest.body == "• late 0 (overdue)\n• late 1 (overdue)\n• late 2 (overdue)")
        digest = try #require(TaskLists.digest(due: [], overdue: made("late", 5), slipped: []))
        #expect(digest.title == "5 overdue" && digest.body.hasSuffix("• late 2 (overdue)\n2 more overdue"))
        digest = try #require(TaskLists.digest(due: [], overdue: [], slipped: made("slip", 4)))
        #expect(digest.title == "4 slipped" && digest.body == "• slip 0\n• slip 1\n• slip 2\n1 more slipped")
        // Due today first; with five or more, the overdue are only counted.
        digest = try #require(TaskLists.digest(due: made("now", 6), overdue: made("late", 2), slipped: made("slip", 1)))
        #expect(digest.title == "6 due today")
        #expect(digest.body.components(separatedBy: "\n").suffix(2) == ["and 1 more due today", "2 overdue · 1 slipped"])
        // With fewer due, up to three overdue are named after them.
        digest = try #require(TaskLists.digest(due: tasks("- [ ] **Pay** the rent"), overdue: made("late", 4), slipped: made("slip", 3)))
        #expect(digest.body == "• Pay the rent\n• late 0 (overdue)\n• late 1 (overdue)\n• late 2 (overdue)\n1 more overdue · 3 slipped")
    }
}
