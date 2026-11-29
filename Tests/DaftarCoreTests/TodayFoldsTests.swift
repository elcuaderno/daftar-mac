import Foundation
import Testing

@testable import DaftarCore

@Suite struct TodayFoldsTests {
    private func section(_ project: String, rows: Int, children: Int = 0) -> TaskLists.Section {
        let tasks = NoteParser.parse((0..<(rows + children)).map { "- [ ] \(project) \($0)" }.joined(separator: "\n")).tasks
            .map { VaultTask(path: "Tasks/Work.md", task: $0) }
        var made = tasks.prefix(rows).map { TaskLists.Row(task: $0) }
        if children > 0 { made[0].children = Array(tasks.suffix(children)) }
        return TaskLists.Section(path: "Tasks/Work.md", project: project, rows: made)
    }

    @Test func aShortGroupHasNoHeadingsAndShowsEverything() {
        var folds = TodayFolds()
        #expect(!TodayFolds.isHeaded(count: 6, sections: 3))
        #expect(TodayFolds.isHeaded(count: 7, sections: 2))
        // One project is never under a heading, however long.
        #expect(!TodayFolds.isHeaded(count: 40, sections: 1))
        #expect(folds.isOpen(card: "Slipped", section: "a", count: 6, sections: 3))
        // A flip kept from when the group was longer hides nothing in a group with no heading to open it.
        folds.flip(TodayFolds.id(card: "Slipped", section: "a"))
        #expect(folds.isOpen(card: "Slipped", section: "a", count: 6, sections: 3))
    }

    @Test func aGroupOverTwentyStartsFoldedAndAFlipTurnsItAround() {
        var folds = TodayFolds()
        #expect(folds.isOpen(card: "Slipped", section: "a", count: 20, sections: 2))
        #expect(!folds.isOpen(card: "Slipped", section: "a", count: 21, sections: 2))
        // What is due is always shown whole.
        #expect(folds.isOpen(card: "Overdue", section: "a", count: 21, sections: 2, folds: false))
        folds.flip(TodayFolds.id(card: "Slipped", section: "a"))
        #expect(folds.isOpen(card: "Slipped", section: "a", count: 21, sections: 2))
        #expect(!folds.isOpen(card: "Slipped", section: "a", count: 20, sections: 2))
        // The same project in another card, and another project of this one, are as the rule has them.
        #expect(!folds.isOpen(card: "Waiting", section: "a", count: 21, sections: 2))
        #expect(!folds.isOpen(card: "Slipped", section: "b", count: 21, sections: 2))
        folds.flip(TodayFolds.id(card: "Slipped", section: "a"))
        #expect(folds == TodayFolds())
    }

    @Test func aFewSubTasksShowAndManyAreOneLineUntilAsked() {
        var folds = TodayFolds()
        #expect(folds.showsSubTasks(card: "Slipped", row: "r", children: 3))
        #expect(!folds.showsSubTasks(card: "Slipped", row: "r", children: 4))
        folds.flip(TodayFolds.id(card: "Slipped", row: "r"))
        #expect(!folds.showsSubTasks(card: "Slipped", row: "r", children: 3))
        #expect(folds.showsSubTasks(card: "Slipped", row: "r", children: 4))
        // A row's id is never a section's.
        #expect(TodayFolds.id(card: "Slipped", row: "r") != TodayFolds.id(card: "Slipped", section: "r"))
    }

    @Test func theFileHoldsTheFoldsAndNotTheWholeSentences() throws {
        var folds = TodayFolds()
        folds.flip("b")
        folds.flip("a")
        folds.flipWhole("Tasks/Work.md:3")
        #expect(folds.showsWhole("Tasks/Work.md:3"))
        #expect(String(decoding: folds.data, as: UTF8.self) == #"{"flipped":["a","b"]}"#)
        let read = TodayFolds(data: folds.data)
        #expect(read.flipped == ["a", "b"] && read.whole.isEmpty)
        // A file that does not read is no folds.
        #expect(TodayFolds(data: Data("not json".utf8)) == TodayFolds())
        #expect(TodayFolds(data: Data(#"{"flipped":"x"}"#.utf8)) == TodayFolds())
        folds.flipWhole("Tasks/Work.md:3")
        #expect(!folds.showsWhole("Tasks/Work.md:3"))
    }

    @Test func pruningDropsWhatThePageNoLongerLists() {
        let trip = section("Trip", rows: 2, children: 4), kit = section("Kit", rows: 1)
        let ids = TodayFolds.ids([("Slipped", [trip, kit]), ("Waiting", [kit])])
        #expect(ids == [
            TodayFolds.id(card: "Slipped", section: trip.id), TodayFolds.id(card: "Slipped", section: kit.id),
            TodayFolds.id(card: "Slipped", row: trip.rows[0].id), TodayFolds.id(card: "Waiting", section: kit.id),
        ])
        var folds = TodayFolds()
        folds.flip(TodayFolds.id(card: "Slipped", section: trip.id))
        folds.flip(TodayFolds.id(card: "Slipped", section: "Tasks/Gone.md\u{1}Old"))
        folds.flip(TodayFolds.id(card: "Slipped", row: trip.rows[1].id))
        folds.flipWhole("Tasks/Work.md:0")
        let pruned = folds.pruned(to: ids)
        #expect(pruned.flipped == [TodayFolds.id(card: "Slipped", section: trip.id)])
        #expect(pruned.showsWhole("Tasks/Work.md:0"))
    }
}
