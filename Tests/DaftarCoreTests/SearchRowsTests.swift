import Foundation
import Testing

@testable import DaftarCore

@Suite struct SearchRowsTests {
    @Test func theRowsAreNamesThenTextThenMeaning() {
        let rows = SearchRows.flatten(
            names: ["Plan.md", "Work/Plan B.md"],
            text: ["Notes/Inbox.md", "Diary.md"],
            meaning: [Meaning.Hit(path: "Ideas.md", line: 12, score: 0.8, snippet: "")])
        #expect(rows.map(\.path) == ["Plan.md", "Work/Plan B.md", "Notes/Inbox.md", "Diary.md", "Ideas.md"])
        #expect(rows.map(\.kind) == [.name, .name, .text, .text, .meaning])
        // A hit by meaning opens at its section; the line is zero-based there.
        #expect(rows.last?.line == 11)
        #expect(rows.first?.line == nil)
    }

    @Test func aNoteIsOneRowInTheFirstListThatHasIt() {
        let rows = SearchRows.flatten(
            names: ["Plan.md"],
            text: ["Plan.md", "Diary.md"],
            meaning: [
                Meaning.Hit(path: "Diary.md", line: 3, score: 0.9, snippet: ""),
                Meaning.Hit(path: "Plan.md", line: 1, score: 0.8, snippet: ""),
                Meaning.Hit(path: "Ideas.md", line: 1, score: 0.7, snippet: ""),
            ])
        #expect(rows == [
            SearchRows.Row(kind: .name, path: "Plan.md"),
            SearchRows.Row(kind: .text, path: "Diary.md"),
            SearchRows.Row(kind: .meaning, path: "Ideas.md", line: 0),
        ])
        #expect(SearchRows.flatten(names: [], text: []).isEmpty)
    }

    @Test func theChosenRowStaysInTheList() {
        #expect(SearchRows.moved(0, by: 1, count: 3) == 1)
        #expect(SearchRows.moved(2, by: 1, count: 3) == 2)
        #expect(SearchRows.moved(0, by: -1, count: 3) == 0)
        // The text hits came and went: the row chosen is the last one left.
        #expect(SearchRows.clamped(7, count: 3) == 2)
        #expect(SearchRows.clamped(7, count: 0) == 0)
        #expect(SearchRows.moved(0, by: 1, count: 0) == 0)
    }
}
