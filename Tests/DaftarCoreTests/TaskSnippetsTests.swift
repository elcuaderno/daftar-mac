import Foundation
import Testing

@testable import DaftarCore

@Suite struct TaskSnippetsTests {
    let today = Day(year: 2026, month: 12, day: 28)

    func edit(_ id: String, _ text: String, defaultScheduled: Int = 0) -> String? {
        let snippet = TaskSnippets.items(today: today, defaultScheduled: defaultScheduled).first { $0.id == "task-field-" + id }!
        let ns = text as NSString
        let slash = ns.range(of: " /", options: .backwards).location + 1
        let query = ns.substring(from: slash + 1).prefix { !$0.isWhitespace }.utf16.count
        guard let edit = TaskSnippets.edit(snippet, slashAt: slash, query: query, in: ns) else { return nil }
        let result = ns.replacingCharacters(in: edit.range, with: edit.text)
        return (result as NSString).replacingCharacters(in: NSRange(location: edit.cursor, length: 0), with: "|")
    }

    @Test func everyItemsTextForADay() {
        let items = TaskSnippets.items(today: today, defaultScheduled: 0)
        let texts = Dictionary(uniqueKeysWithValues: items.map { ($0.id.replacingOccurrences(of: "task-field-", with: ""), $0.text) })
        // The year turns over for tomorrow and next week.
        #expect(texts["due-today"] == "📅 2026-12-28")
        #expect(texts["due-tomorrow"] == "📅 2026-12-29")
        #expect(texts["due-week"] == "📅 2027-01-04")
        #expect(texts["scheduled-today"] == "⏳ 2026-12-28" && texts["scheduled-week"] == "⏳ 2027-01-04")
        #expect(texts["start-today"] == "🛫 2026-12-28")
        #expect(texts["priority-high"] == "⏫" && texts["priority-medium"] == "🔼" && texts["priority-low"] == "🔽")
        #expect(texts["repeat-week"] == "🔁 every week")
        #expect(texts["scheduled-default"] == nil)
        #expect(items.allSatisfy { $0.group == "Task" && !$0.block })
        // The month turns over too.
        #expect(TaskSnippets.items(today: Day(year: 2026, month: 1, day: 31), defaultScheduled: 0).first { $0.id.hasSuffix("due-tomorrow") }?.text == "📅 2026-02-01")
    }

    @Test func theDefaultScheduledDayIsAnItemOfItsOwn() {
        #expect(TaskSnippets.items(today: today, defaultScheduled: 3).first { $0.id.hasSuffix("scheduled-default") }?.title == "Scheduled in 3 days")
        #expect(TaskSnippets.items(today: today, defaultScheduled: 3).first { $0.id.hasSuffix("scheduled-default") }?.text == "⏳ 2026-12-31")
        // A day another item names is not listed twice.
        for days in [0, 1, 7] { #expect(!TaskSnippets.items(today: today, defaultScheduled: days).contains { $0.id.hasSuffix("scheduled-default") }) }
    }

    @Test func aNewTaskGetsTheDatesTheNewTaskFormWrites() {
        let three = TaskSnippets.newTask(today: today, defaultScheduled: 3)
        #expect(three.text == "- [ ]  ➕ 2026-12-28 ⏳ 2026-12-31" && three.cursor == 6 && three.block)
        #expect(TaskSnippets.newTask(today: today, defaultScheduled: 0).text == "- [ ]  ➕ 2026-12-28")
        // The same signifiers in the same order as the form's line.
        var fields = TaskFields.new(today: today, scheduled: 3)
        fields.text = "x"
        #expect(TaskLine.written(fields) == "- [ ] x ➕ 2026-12-28 ⏳ 2026-12-31")
    }

    @Test func aFieldIsSetAtTheTasksEnd() {
        #expect(edit("due-today", "- [ ] Call /due") == "- [ ] Call 📅 2026-12-28|")
        #expect(edit("due-today", "- [ ] Call /") == "- [ ] Call 📅 2026-12-28|")
        // A `/` in the middle of the text: the field still goes to the end, as the Tasks plugin reads it.
        #expect(edit("scheduled-tomorrow", "- [ ] Call /sch the bank") == "- [ ] Call the bank ⏳ 2026-12-29|")
        // In the Tasks plugin's order, the block id kept last and the caret before it.
        #expect(edit("priority-high", "- [ ] Call ➕ 2026-12-01 📅 2026-12-30 /prio ^abc") == "- [ ] Call ⏫ ➕ 2026-12-01 📅 2026-12-30| ^abc")
        #expect(edit("repeat-week", "  - [/] Sub /rep") == "  - [/] Sub 🔁 every week|")
        #expect(edit("start-today", "> - [ ] Quoted /st") == "> - [ ] Quoted 🛫 2026-12-28|")
    }

    @Test func aFieldOfTheSameKindIsReplacedNotAddedTwice() {
        #expect(edit("due-tomorrow", "- [ ] Call 📅 2026-12-01 /due") == "- [ ] Call 📅 2026-12-29|")
        #expect(edit("priority-low", "- [ ] Call ⏫ /prio") == "- [ ] Call 🔽|")
    }

    @Test func notATaskLineIsLeftToTheUsualInsert() {
        #expect(edit("due-today", "Some text /due") == nil)
        let usual = EditorCommands.slashCommands(today: today, time: "09:00")[0]
        #expect(TaskSnippets.edit(usual, slashAt: 6, query: 0, in: "- [ ] /" as NSString) == nil)
    }

    @Test func theBarListsTheTaskItemsFirstOnATaskLine() {
        let task = "- [ ] x /" as NSString
        let onTask = TaskSnippets.slashCommands(slashAt: 8, in: task, today: today, time: "09:00", defaultScheduled: 3)
        #expect(onTask.first?.id == "task-field-due-today" && onTask.contains { $0.id == "h1" })
        let plain = "x /" as NSString
        let other = TaskSnippets.slashCommands(slashAt: 2, in: plain, today: today, time: "09:00", defaultScheduled: 3)
        #expect(!other.contains { TaskSnippets.isField($0) })
        let ids = other.map(\.id)
        #expect(ids[ids.firstIndex(of: "task")! + 1] == "task-new")
        // `/due` finds the due items by name.
        #expect(SlashBar.matches("due", in: onTask).first?.id == "task-field-due-today")
        #expect(SlashBar.matches("prio", in: onTask).first?.group == "Task")
    }

    @Test func theSlashBarsEditGoesThroughTheTaskWriter() throws {
        let text = "- [ ] Call /due" as NSString
        let items = TaskSnippets.slashCommands(slashAt: 11, in: "- [ ] Call /" as NSString, today: today, time: "09:00", defaultScheduled: 0)
        let bar = try #require(SlashBar(typedAt: 12, in: "- [ ] Call /" as NSString, items: items)?.following(text, caret: 15))
        let choice = try #require(bar.choice)
        #expect(choice.id == "task-field-due-today")
        let edit = bar.edit(choice, in: text)
        #expect(text.replacingCharacters(in: edit.range, with: edit.text) == "- [ ] Call 📅 2026-12-28")
    }
}
