import DaftarCore
import SwiftUI
import Testing

@testable import DaftarUI

@MainActor
@Suite struct PaletteTests {
    let commands = [
        ("file.new-note", "New Note"), ("file.new-folder", "New Folder"), ("go.random-note", "Open Random Note"), ("note.rename", "Rename"),
        ("file.sync", "Sync Now"), ("note.graph", "Show the Graph"),
    ].map { id, title in
        PaletteCommand(id: id, title: title, group: "Test", symbol: "star", color: .orange) {}
    }

    @Test func ranksByTheMatch() {
        #expect(PaletteCommands.filter(commands, "rn", recent: []).first?.command.title == "Open Random Note")
        #expect(PaletteCommands.filter(commands, "nn", recent: []).first?.command.title == "New Note")
        #expect(PaletteCommands.filter(commands, "graph", recent: []).map(\.command.title) == ["Show the Graph"])
        #expect(PaletteCommands.filter(commands, "zzz", recent: []).isEmpty)
    }

    @Test func recentCommandsComeFirst() {
        #expect(PaletteCommands.filter(commands, "", recent: ["file.sync"]).first?.command.title == "Sync Now")
        // A recent command wins a near tie.
        #expect(PaletteCommands.filter(commands, "new", recent: ["file.new-folder"]).first?.command.title == "New Folder")
    }

    @Test func theMatchedLettersAreMarked() {
        let result = PaletteCommands.filter(commands, "sn", recent: [])
        #expect(result.first?.command.title == "Sync Now")
        #expect(result.first?.positions == [0, 5])
    }
}
