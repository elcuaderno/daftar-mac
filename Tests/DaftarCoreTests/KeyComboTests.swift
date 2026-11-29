import Foundation
import Testing

@testable import DaftarCore

@Suite struct KeyComboTests {
    @Test func aShortcutIsWrittenOneWay() {
        #expect(KeyCombo("h", [.command, .shift]).text == "⇧⌘H")
        #expect(KeyCombo("↑", [.option, .command, .control]).text == "⌃⌥⌘↑")
        #expect(KeyCombo("Space", [.command]).text == "⌘Space")
        #expect(KeyCombo("h", [.command, .shift]).caps == ["⇧", "⌘", "H"])
    }

    @Test func aShortcutIsReadFromItsText() {
        #expect(KeyCombo.parse("⌘B") == KeyCombo("B", .command))
        // The modifiers in any order, and written back in the menu's order.
        #expect(KeyCombo.parse("⌘⇧h")?.text == "⇧⌘H")
        #expect(KeyCombo.parse("⌃⇧⇥") == KeyCombo("⇥", [.control, .shift]))
        #expect(KeyCombo.parse("⌥⌘↑")?.key == "↑")
        #expect(KeyCombo.parse("⌃`")?.text == "⌃`")
        #expect(KeyCombo.parse("⌘−")?.key == "−")
        #expect(KeyCombo.parse("F13") == KeyCombo("F13", []))
        // No key, a modifier twice, a space, a modifier after the key: none.
        for text in ["", "⌘", "⌘⌘B", "⌘ B", "B⌘"] { #expect(KeyCombo.parse(text) == nil) }
    }
}
