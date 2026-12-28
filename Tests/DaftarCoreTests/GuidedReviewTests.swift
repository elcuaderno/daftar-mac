import Foundation
import Testing

@testable import DaftarCore

/// `docs/specs/guided-review.md` in daftar-linux, by the names of its own tests.
@Suite struct GuidedReviewTests {
    private let today = Day("2026-12-27")!
    private let statuses = TaskStatuses(json: Data(#"{"statusSettings":{"customStatuses":[{"symbol":"w","name":"Waiting","nextStatusSymbol":"x","type":"ON_HOLD"}]}}"#.utf8))

    private func tasks(_ lines: [String], path: String = "Tasks/Work.md") -> [VaultTask] {
        NoteParser.parse(lines.joined(separator: "\n")).tasks.map { VaultTask(path: path, task: $0) }
    }
    private func late(_ lines: [String]) -> [GuidedReview.Late] { GuidedReview.late(tasks(lines), today: today, statuses: statuses) }

    @Test func theLateTasksAreTheOnesToDecide() {
        let found = late([
            "- [ ] A 📅 2026-12-10", "- [ ] B ⏳ 2026-11-01", "- [ ] C ⏳ 2026-12-01 📅 2027-01-05", "- [/] D 📅 2026-12-10",
            "- [w] E ⏳ 2026-12-01", "- [ ] F [waiting:: Sara] ⏳ 2026-12-01", "- [ ] G [reason:: no parts] ⏳ 2026-12-01",
            "- [x] H 📅 2026-12-10 ✅ 2026-12-10", "- [ ] I 📅 2026-12-27",
        ])
        #expect(found.map(\.task.task.text) == ["B", "A"])
        #expect(found.map(\.daysLate) == [56, 17])
        #expect(found.map(\.isLong) == [true, false])
    }

    @Test func aDayChangesOnlyTheLateField() {
        let day = Day("2026-12-30")!
        #expect(GuidedReview.moved("- [ ] Call ⏫ ⏳ 2026-12-06 📅 2026-12-10 ^c", to: day) == "- [ ] Call ⏫ ⏳ 2026-12-06 📅 2026-12-30 ^c")
        #expect(GuidedReview.moved("- [ ] Call ⏳ 2026-12-06", to: day) == "- [ ] Call ⏳ 2026-12-30")
        // Every other byte stays: the order, the spaces and the tags, and a date in the sentence.
        #expect(GuidedReview.moved("  * [ ]  Call  of ⏳ 2026-12-06 today 📅  2026-12-06 ⏫ #kit  ", to: day)
            == "  * [ ]  Call  of ⏳ 2026-12-06 today 📅  2026-12-30 ⏫ #kit  ")
        #expect(GuidedReview.moved("- [ ] Call", to: day) == nil)
    }

    @Test func somedayTakesTheDaysOff() {
        #expect(GuidedReview.someday("- [ ] Call ➕ 2026-12-01 ⏳ 2026-12-06 📅 2026-12-10") == "- [ ] Call ➕ 2026-12-01")
        #expect(GuidedReview.someday("- [ ] Call ⏳ 2026-12-06 ⏫ ^c") == "- [ ] Call ⏫ ^c")
        #expect(GuidedReview.someday("- [ ] Water 🔁 every week ⏳ 2026-12-06") == nil)
        #expect(late(["- [ ] Water 🔁 every week ⏳ 2026-12-06"])[0].repeats)
    }

    @Test func theLightestDayIsTheEarliestOfTheFewest() {
        var lines = [
            "- [ ] A ⏳ 2026-12-28", "- [ ] B 📅 2026-12-28", "- [ ] C ⏳ 2026-12-29", "- [ ] D ⏳ 2026-12-31", "- [ ] E ⏳ 2027-01-02",
            "- [ ] F ⏳ 2027-01-02", "- [ ] G ⏳ 2027-01-02", "- [x] H ⏳ 2026-12-30 ✅ 2026-12-20",
        ]
        func lightest() -> String { GuidedReview.lightestDay(tasks(lines), today: today, statuses: statuses).description }
        #expect(lightest() == "2026-12-30")
        lines.append("- [ ] I ⏳ 2026-12-30")
        #expect(lightest() == "2027-01-01")
        lines = []
        #expect(lightest() == "2026-12-28")
    }

    @Test func theShoppingListIsNotLate() {
        let item = tasks(["- [ ] Bread ⏳ 2026-12-01"], path: "Tasks/Shopping.md")
        #expect(GuidedReview.late(item, today: today, statuses: statuses).count == 1)
        #expect(GuidedReview.late(item, today: today, statuses: statuses, shopping: "Tasks/Shopping.md").isEmpty)
    }

    @Test func threePrioritiesAtMost() {
        let lines = ["- [ ] A ⏫ 📅 2026-12-28", "- [ ] B 🔺 📅 2026-12-28", "- [ ] C ⏫ 📅 2026-12-29", "- [ ] D 🔼 📅 2026-12-29 ^d"]
        #expect(!GuidedReview.canChoose(tasks(lines)))
        let off = GuidedReview.chosen(lines[0], false)
        #expect(off == "- [ ] A 📅 2026-12-28")
        #expect(GuidedReview.canChoose(tasks([off!] + lines.dropFirst())))
        #expect(GuidedReview.chosen(lines[3], true) == "- [ ] D ⏫ 📅 2026-12-29 ^d")
        #expect(GuidedReview.chosen("- [ ] E ➕ 2026-12-01", true) == "- [ ] E ⏫ ➕ 2026-12-01")
        #expect(GuidedReview.chosen("- [ ] F ^f", true) == "- [ ] F ⏫ ^f")
    }

    @Test func aTaskThatMovedIsRefused() throws {
        let text = "- [ ] Call Sara ⏳ 2026-12-06\n"
        #expect(try VaultEdits.editLine(in: text, line: 0, expected: "Call Sara", GuidedReview.someday) == "- [ ] Call Sara\n")
        #expect(throws: VaultEdits.Failure.taskMoved) { try VaultEdits.editLine(in: text, line: 0, expected: "Call Bo", GuidedReview.someday) }
        #expect(throws: VaultEdits.Failure.taskMoved) { try VaultEdits.editLine(in: "\n" + text, line: 0, expected: "Call Sara", GuidedReview.someday) }
    }

    @Test func aTaskIsFoundWhereItIsNow() {
        let was = late(["- [ ] Rent 🔁 every month 📅 2026-12-01", "- [ ] Call ⏳ 2026-12-06"])[1]
        // A repeating task done above it left a line more.
        let now = "- [ ] Rent 🔁 every month 📅 2027-01-01\n- [x] Rent 🔁 every month 📅 2026-12-01 ✅ 2026-12-27\n- [ ] Call ⏳ 2026-12-06\n"
        let found = GuidedReview.find(was, in: now, today: today, statuses: statuses)
        #expect(found?.task.task.line == 2 && found?.id == was.id)
        for gone in ["", "- [x] Call ⏳ 2026-12-06 ✅ 2026-12-27", "- [ ] Call ⏳ 2026-12-30"] {
            #expect(GuidedReview.find(was, in: gone, today: today, statuses: statuses) == nil, "\(gone)")
        }
    }

    @Test func aReviewGoesOnAndBack() {
        var review = GuidedReview.Session(late(["- [ ] A 📅 2026-12-10", "- [ ] B 📅 2026-12-11", "- [ ] C 📅 2026-12-12"]))
        #expect(review.place == (1, 3) && !review.showsWeek)
        let first = review.current!.id
        review.answer(.done)
        review.answer(.skipped)
        #expect(review.place == (3, 3) && review.current?.task.task.text == "C")
        // The tick taken back: its task is the one shown, and the one skipped after it is not asked again.
        review.undo(first)
        #expect(review.current?.task.task.text == "A" && review.place == (2, 3) && review.summary == "Nothing changed")
        review.answer(.moved)
        review.answer(.dropped)
        #expect(review.current == nil && review.showsWeek && review.summary == "1 moved, 1 dropped")
        #expect(GuidedReview.Session([]).showsWeek)
    }
}
