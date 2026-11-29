import Foundation
import Testing

@testable import DaftarCore

@Suite struct LauncherTests {
    @Test func aLeadingAngleAsksForTheCommands() {
        #expect(Launcher.read("plan").mode == .files)
        #expect(Launcher.read("plan").query == "plan")
        #expect(Launcher.read("").mode == .files)
        #expect(Launcher.read(">").mode == .commands)
        #expect(Launcher.read(">").query == "")
        #expect(Launcher.read("> sync now ").query == "sync now")
        // Only as the first letter: a name may hold one.
        #expect(Launcher.read("a > b").mode == .files)
        #expect(Launcher.read(" >x").mode == .files)
        // The palette lists commands whatever is typed, and keeps the text as it is.
        #expect(Launcher.read("sync", palette: true).mode == .commands)
        #expect(Launcher.read(">x", palette: true).query == ">x")
    }

    @Test func theModifiersSayWhereANoteOpens() {
        #expect(Launcher.destination(command: false, option: false) == .here)
        #expect(Launcher.destination(command: true, option: false) == .newTab)
        #expect(Launcher.destination(command: false, option: true) == .otherPane)
        #expect(Launcher.destination(command: true, option: true) == .newTab)
    }

    @Test func anEmptyPanelListsTheNotesReadLast() {
        let files: Set = ["A.md", "B.md", "C.md", "D.md"]
        let rows = Launcher.recent(opened: ["B.md", "Gone.md"], read: ["C.md", "B.md", "A.md", "D.md"], current: "C.md", exists: files.contains)
        // The tab's own first, then the last read; each once, not the note on screen, not a deleted one.
        #expect(rows == ["B.md", "A.md", "D.md"])
        // A new tab has opened nothing: it still lists what was read.
        #expect(Launcher.recent(opened: [], read: ["C.md", "A.md"], current: nil, exists: files.contains) == ["C.md", "A.md"])
        #expect(Launcher.recent(opened: [], read: ["A.md", "B.md", "C.md"], current: nil, exists: files.contains, limit: 2) == ["A.md", "B.md"])
        #expect(Launcher.recent(opened: [], read: [], current: nil, exists: files.contains).isEmpty)
    }

    @Test func theChosenRowStopsAtBothEnds() {
        #expect(Launcher.moved(0, by: 1, count: 3) == 1)
        #expect(Launcher.moved(2, by: 1, count: 3) == 2)
        #expect(Launcher.moved(0, by: -1, count: 3) == 0)
        #expect(Launcher.moved(0, by: 1, count: 0) == 0)
    }

    @Test func theLineOfKeysNamesOnlyWhatWorks() {
        #expect(Launcher.keys(.files, hasRows: true).map(\.key) == ["↩", "⌘↩", "⌥↩", ">", "esc"])
        #expect(Launcher.keys(.files, hasRows: false).map(\.does) == ["Commands", "Close"])
        #expect(Launcher.keys(.commands, hasRows: true).map(\.does) == ["Run", "Close"])
        #expect(Launcher.keys(.commands, hasRows: false).map(\.key) == ["esc"])
    }
}
