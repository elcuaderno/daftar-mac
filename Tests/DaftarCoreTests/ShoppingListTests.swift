import Foundation
import Testing

@testable import DaftarCore

/// `docs/specs/shopping-list.md` in daftar-linux, by the names of its own tests.
@Suite struct ShoppingListTests {
    private let today = Day("2026-12-27")!
    static let note =
        "## Food\n\n- [ ] Bread ➕ 2026-12-20\n- [x] Milk ✅ 2026-12-01\n- [x] milk ✅ 2026-12-10\n- [x] Rice ✅ 2026-12-12\n\n## House\n\n- [ ] Lamp\n"

    private func tasks(_ note: String) -> [ParsedTask] { NoteParser.parse(note).tasks }

    @Test func whatIsToBuy() {
        let found = ShoppingList.toBuy(tasks(Self.note), statuses: .defaults)
        #expect(found.map(\.title) == ["Food", "House"])
        #expect(found.map { $0.items.map(\.text) } == [["Bread"], ["Lamp"]])
        // One heading with something to buy is not named.
        #expect(ShoppingList.toBuy(tasks("## Food\n\n- [ ] Bread\n\n## House\n\n- [x] Lamp\n"), statuses: .defaults).map(\.title) == [""])
    }

    @Test func boughtBefore() {
        #expect(ShoppingList.boughtBefore(tasks(Self.note), statuses: .defaults) == ["milk", "Rice"])
        #expect(ShoppingList.boughtBefore(tasks(Self.note + "- [ ] Milk\n"), statuses: .defaults) == ["Rice"])
    }

    @Test func anItemHasNoDay() {
        let added = ShoppingList.adding("Eggs", to: Self.note, today: today, statuses: .defaults)
        #expect(added == .written(Self.note.replacingOccurrences(of: "2026-12-12\n", with: "2026-12-12\n- [ ] Eggs ➕ 2026-12-27\n")))
    }

    @Test func anItemIsAddedOnce() {
        #expect(ShoppingList.adding(" bread ", to: Self.note, today: today, statuses: .defaults) == .there("Bread"))
        #expect(ShoppingList.adding("كره", to: "- [ ] کره\n", today: today, statuses: .defaults) == .there("کره"))
        #expect(ShoppingList.adding("  ", to: Self.note, today: today, statuses: .defaults) == .empty)
        #expect(ShoppingList.adding("Eggs", to: "```\ncode\n", today: today, statuses: .defaults) == .inCode)
    }

    @Test func aNewNote() {
        let line = "- [ ] Eggs ➕ 2026-12-27\n"
        #expect(ShoppingList.adding("Eggs", to: nil, today: today, statuses: .defaults) == .written(line))
        #expect(ShoppingList.adding("Eggs", to: "# Shop\n", today: today, statuses: .defaults) == .written("# Shop\n\n" + line))
    }

    @Test func theNoteIsNamedInTheSettings() {
        #expect(ShoppingList.note(.resolved(vault: "[shopping]\nnote = \"Tasks/Shopping.md\"\n", computer: "")) == "Tasks/Shopping.md")
        #expect(ShoppingList.note(.resolved(vault: "[shopping]\nnote = \"../Shopping.md\"\n", computer: "")) == nil)
        #expect(ShoppingList.note(.resolved(vault: "", computer: "")) == nil)
    }
}
