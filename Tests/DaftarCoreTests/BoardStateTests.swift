import Foundation
import Testing

@testable import DaftarCore

/// How the board was left, kept in a file of the app's own.
@Suite struct BoardStateTests {
    @Test func aStateComesBackAsItWasWrittenWithoutTheTypedWords() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "daftar-board-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        // The folder is made by the write.
        let file = folder.appending(path: "state/board-0011223344556677.json")
        let state = BoardState(grouping: .day, file: "Tasks/Home.md", query: "shelf", allClosed: true, checklists: true)
        #expect(state.write(to: file))
        let back = BoardState.read(from: file)
        #expect(back == state.kept)
        #expect(back.query.isEmpty && back.grouping == .day && back.file == "Tasks/Home.md" && back.allClosed && back.checklists)
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("shelf"))
        // The same state is the same bytes, so a write of it changes nothing.
        #expect(state.encoded() == state.kept.encoded())
    }

    @Test func noFileIsTheDefault() {
        #expect(BoardState.read(from: URL(filePath: "/nonexistent/daftar/board.json")) == BoardState())
    }

    @Test func whatCannotBeReadIsTheDefaultNeverAnError() {
        func decode(_ text: String) -> BoardState { BoardState.decode(Data(text.utf8)) }
        #expect(decode("") == BoardState())
        #expect(decode("not json") == BoardState())
        #expect(decode("[1, 2]") == BoardState())
        #expect(decode("{}") == BoardState())
        // A grouping a later version wrote, a value of another kind: each is its default, the rest is read.
        #expect(decode(#"{"grouping": "priority", "file": "A.md", "allClosed": true}"#) == BoardState(file: "A.md", allClosed: true))
        #expect(decode(#"{"grouping": 3, "file": 7, "allClosed": "yes", "checklists": true}"#) == BoardState(checklists: true))
        #expect(decode(#"{"grouping": "project", "file": "", "more": {"a": 1}}"#) == BoardState(grouping: .project))
        // The typed words are never read back, even from a file that has them.
        #expect(decode(#"{"grouping": "file", "query": "x"}"#) == BoardState(grouping: .file))
    }
}
