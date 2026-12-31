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
        let added = ShoppingList.adding(["Eggs"], to: Self.note, today: today, statuses: .defaults)
        #expect(added == .written(Self.note.replacingOccurrences(of: "2026-12-12\n", with: "2026-12-12\n- [ ] Eggs ➕ 2026-12-27\n")))
    }

    @Test func anItemIsAddedOnce() {
        #expect(ShoppingList.adding([" bread "], to: Self.note, today: today, statuses: .defaults) == .there("Bread"))
        #expect(ShoppingList.adding(["كره"], to: "- [ ] کره\n", today: today, statuses: .defaults) == .there("کره"))
        #expect(ShoppingList.adding(["  "], to: Self.note, today: today, statuses: .defaults) == .empty)
        #expect(ShoppingList.adding(["Eggs"], to: "```\ncode\n", today: today, statuses: .defaults) == .inCode)
    }

    @Test func aNewNote() {
        let line = "- [ ] Eggs ➕ 2026-12-27\n"
        #expect(ShoppingList.adding(["Eggs"], to: nil, today: today, statuses: .defaults) == .written(line))
        #expect(ShoppingList.adding(["Eggs"], to: "# Shop\n", today: today, statuses: .defaults) == .written("# Shop\n\n" + line))
    }

    @Test func theNoteIsNamedInTheSettings() {
        #expect(ShoppingList.note(.resolved(vault: "[shopping]\nnote = \"Tasks/Shopping.md\"\n", computer: "")) == "Tasks/Shopping.md")
        #expect(ShoppingList.note(.resolved(vault: "[shopping]\nnote = \"../Shopping.md\"\n", computer: "")) == nil)
        #expect(ShoppingList.note(.resolved(vault: "", computer: "")) == nil)
    }

    // MARK: The rules of 2026-12-31

    private func added(_ note: String, _ items: [String], _ section: String? = nil, move: Bool = false) -> ShoppingList.Added {
        ShoppingList.adding(items, to: note, section: section, move: move, today: today, statuses: .defaults)
    }

    private func has(_ note: String, _ item: String) -> Bool { ShoppingList.look([item], in: note, section: nil, statuses: .defaults).new.isEmpty }

    @Test func onlyTheBracketsDiffer() {
        let soap = "- [ ] Soap (jabón)\n"
        for item in ["soap", "Soap (hand)", "SOAP  (jabón)", "**Soap**"] { #expect(has(soap, item), "\(item)") }
        for item in ["Soap dish", "(jabón)"] { #expect(!has(soap, item), "\(item)") }
        #expect(has("- [ ] نیم کره\n", "نیم\u{200C}کره"))
        #expect(has("- [ ] **Soap**\n", "soap"))
        let bought = "- [x] Soap (hand) ✅ 2026-12-01\n- [x] Tea ✅ 2026-12-05\n- [x] soap ✅ 2026-12-02\n"
        #expect(ShoppingList.boughtBefore(tasks(bought), statuses: .defaults) == ["soap", "Tea"])
    }

    @Test func anItemGoesInItsSection() {
        #expect(added(Self.note, ["Eggs"], "House") == .written(Self.note + "- [ ] Eggs ➕ 2026-12-27\n"))
        #expect(added(Self.note, ["Eggs"], "Food")
            == .written(Self.note.replacingOccurrences(of: "2026-12-12\n", with: "2026-12-12\n- [ ] Eggs ➕ 2026-12-27\n")))
        #expect(added("- [ ] Bread", ["Eggs"]) == .written("- [ ] Bread\n- [ ] Eggs ➕ 2026-12-27\n"))
    }

    @Test func anItemKeepsItsLines() {
        let note = "## A\n\n- [ ] Bread\n    - brown\n\n## A\n\n- [ ] Lamp\n"
        #expect(added(note, ["Eggs"]) == .written(note.replacingOccurrences(of: "- brown\n", with: "- brown\n- [ ] Eggs ➕ 2026-12-27\n")))
    }

    @Test func anEmptySectionGetsABlankLine() {
        let filled = "## Food\n\n- [ ] Eggs ➕ 2026-12-27\n\n## House\n\n- [ ] Lamp\n"
        #expect(added("## Food\n\n## House\n\n- [ ] Lamp\n", ["Eggs"], "Food") == .written(filled))
        #expect(added("## Food\n## House\n\n- [ ] Lamp\n", ["Eggs"], "Food") == .written(filled))
        #expect(added("## Food\nBy Friday.", ["Eggs"], "Food") == .written("## Food\nBy Friday.\n\n- [ ] Eggs ➕ 2026-12-27\n"))
    }

    @Test func aSectionThatIsNotThereIsMade() {
        let made = ShoppingList.Added.written(Self.note + "\n## Corner shop\n\n- [ ] Soap ➕ 2026-12-27\n")
        #expect(added(Self.note, ["Soap"], "Corner shop") == made)
        #expect(added(Self.note, ["Soap"], " ## Corner\n  shop ") == made)
        #expect(added("", ["Soap"], "Corner shop") == .written("## Corner shop\n\n- [ ] Soap ➕ 2026-12-27\n"))
        #expect(added(Self.note, ["Eggs"], " # ") == added(Self.note, ["Eggs"]))
    }

    /// What the note offers and what a person typed name one heading, whatever is in it.
    @Test func aSectionIsFoundAgain() {
        let headings = "# Shop\n\n## [[Places/Corner|Corner]] *shop*\n\n## #1 Market\n\n## Two  words\n"
        #expect(ShoppingList.sections(headings) == ["Corner shop", "#1 Market", "Two words"])
        for section in ShoppingList.sections(headings) {
            guard case .written(let text) = added(headings, ["Soap"], section) else { Issue.record("\(section)"); continue }
            #expect(Sections.headings(in: text).map(\.text) == Sections.headings(in: headings).map(\.text), "\(section)")
        }
        for section in ["*Big* shop", "Shop C#", "a_b"] {
            guard case .written(let once) = added("", ["Soap"], section) else { Issue.record("\(section)"); continue }
            #expect(added(once, ["Eggs"], section) == .written(once + "- [ ] Eggs ➕ 2026-12-27\n"), "\(section)")
        }
    }

    @Test func twoSectionsOfOneName() {
        let two = "## A\n\n- [ ] Rice\n\n## A\n\n- [x] Lamp ✅ 2026-12-01\n"
        #expect(added(two, ["Eggs"], "A") == .written(two.replacingOccurrences(of: "Rice\n", with: "Rice\n- [ ] Eggs ➕ 2026-12-27\n")))
        let done = two.replacingOccurrences(of: "[ ] Rice", with: "[x] Rice")
        #expect(added(done, ["Eggs"], "A") == .written(done + "- [ ] Eggs ➕ 2026-12-27\n"))
    }

    @Test func theSectionsOffered() {
        #expect(ShoppingList.sections("# Shop\n\n## A\n\n## B\n\n## A\n") == ["A", "B"])
        #expect(ShoppingList.sections("# Shop\n\n- [x] Tea\n\n## A\n") == ["Shop", "A"])
    }

    @Test func theSectionOfferedIsTheLastAddedTo() {
        #expect(ShoppingList.offered(Self.note, statuses: .defaults) == "Food")
        #expect(ShoppingList.offered(Self.note.replacingOccurrences(of: "Lamp", with: "Lamp ➕ 2026-12-20"), statuses: .defaults) == "House")
        #expect(ShoppingList.offered(Self.note.replacingOccurrences(of: "[ ]", with: "[x]"), statuses: .defaults) == nil)
        #expect(ShoppingList.offered("- [ ] Tea ➕ 2026-12-21\n\n" + Self.note, statuses: .defaults) == nil)
    }

    @Test func severalAreOneWrite() {
        #expect(added(Self.note, ["Eggs", "bread", "eggs (large)", "Soap"], "House")
            == .written(Self.note + "- [ ] Eggs ➕ 2026-12-27\n- [ ] Soap ➕ 2026-12-27\n"))
        #expect(added(Self.note, ["Bread"], "House") == .there("Bread"))
        #expect(added(Self.note, [" ", ""], "Corner shop") == .empty)
    }

    private func moved(_ note: String, _ item: String, _ section: String, line: Int? = nil) -> ShoppingList.Moved {
        let at = line ?? note.components(separatedBy: "\n").firstIndex { $0.contains(item) } ?? 0
        return ShoppingList.moving(item, line: at, in: note, to: section, statuses: .defaults)
    }

    @Test func anItemMovesWithItsLines() {
        let bread = "- [ ] Bread ➕ 2026-12-20 ⏳ 2026-12-30\n    - brown\n"
        let after = "## A\n\n- [ ] Eggs\n\n## B\n\n- [ ] Lamp\n" + bread
        let before = "## A\n\n\(bread)- [ ] Eggs\n\n## B\n\n- [ ] Lamp\n"
        #expect(moved(before, "Bread", "B") == .written(after))
        #expect(moved(before, "Bread", "A") == .there)
        #expect(moved(after, "Bread", "B", line: 2) == .there)
        // Two that read the same: the one on the line is the one that goes.
        let two = "## A\n\n- [ ] Eggs\n- [ ] Eggs ➕ 2026-12-20\n\n## B\n"
        #expect(moved(two, "Eggs", "B", line: 3) == .written("## A\n\n- [ ] Eggs\n\n## B\n\n- [ ] Eggs ➕ 2026-12-20\n"))
    }

    @Test func anItemUnderAnotherLosesItsIndentation() {
        let nested = "## A\n\n- [ ] Cake\n    - [ ] Eggs\n        - large\n    - [ ] Milk\n\n## B\n\n- [ ] Lamp\n"
        #expect(moved(nested, "Eggs", "B")
            == .written("## A\n\n- [ ] Cake\n    - [ ] Milk\n\n## B\n\n- [ ] Lamp\n- [ ] Eggs\n    - large\n"))
    }

    @Test func theHeadingItLeavesStays() {
        let two = "## A\n\n- [ ] Eggs\n\n## B\n\n- [ ] Lamp\n"
        #expect(moved(two, "Eggs", "B") == .written("## A\n\n## B\n\n- [ ] Lamp\n- [ ] Eggs\n"))
        #expect(moved(two, "Lamp", "A") == .written("## A\n\n- [ ] Eggs\n- [ ] Lamp\n\n## B\n"))
        #expect(moved(two, "Lamp", "C") == .written("## A\n\n- [ ] Eggs\n\n## B\n\n## C\n\n- [ ] Lamp\n"))
    }

    @Test func anItemThatIsGoneIsNotMoved() {
        #expect(moved(Self.note, "Tea", "House") == .gone)
        #expect(moved(Self.note, "Rice", "House") == .gone)
        // A line of a quote cannot be taken out of it.
        #expect(moved("> - [ ] Tea\n\n" + Self.note, "Tea", "House") == .gone)
    }

    @Test func anItemUnderAnotherHeadingIsMovedByAdd() {
        let left = Self.note.replacingOccurrences(of: "- [ ] Bread ➕ 2026-12-20\n", with: "")
        let bread = "- [ ] Bread ➕ 2026-12-20\n", eggs = "- [ ] Eggs ➕ 2026-12-27\n"
        #expect(added(Self.note, ["Bread", "Eggs"], "House", move: true) == .written(left + bread + eggs))
        #expect(added(Self.note, ["Eggs", "Bread"], "House", move: true) == .written(left + eggs + bread))
        #expect(added(Self.note, ["Bread", "Eggs"], "House") == .written(Self.note + eggs))
        #expect(added(Self.note + "- [ ] bread\n", ["Bread"], "House", move: true) == .there("Bread"))
    }

    @Test func whatAnAddFindsIsSaid() {
        let items = ["Eggs", "bread", "Lamp", "eggs (large)", " "]
        let inHouse = ShoppingList.look(items, in: Self.note, section: "House", statuses: .defaults)
        #expect(inHouse.new == ["Eggs"] && inHouse.here.map(\.text) == ["Lamp"])
        #expect(inHouse.elsewhere == [.init(item: "bread", text: "Bread", section: "Food")])
        let anywhere = ShoppingList.look(items, in: Self.note, section: nil, statuses: .defaults)
        #expect(anywhere.new == ["Eggs"] && anywhere.here.map(\.section) == ["Food", "House"] && anywhere.elsewhere.isEmpty)
    }

    @Test func theLineEndingsAreKept() {
        let windows = Self.note.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(added(windows, ["Eggs"], "House") == .written(windows + "- [ ] Eggs ➕ 2026-12-27\r\n"))
        #expect(added(windows, ["Soap"], "Corner shop") == .written(windows + "\r\n## Corner shop\r\n\r\n- [ ] Soap ➕ 2026-12-27\r\n"))
        let bread = "- [ ] Bread ➕ 2026-12-20\r\n"
        #expect(moved(windows, "Bread", "House") == .written(windows.replacingOccurrences(of: bread, with: "") + bread))
    }

    @Test func aSectionInAnOpenCodeBlockIsRefused() {
        let open = Self.note + "\n```text\nx\n"
        #expect(added(open, ["Eggs"], "Corner shop") == .inCode)
        #expect(moved(open, "Bread", "Corner shop") == .inCode)
        #expect(added(open, ["Eggs"], "House") == .written(open.replacingOccurrences(of: "Lamp\n", with: "Lamp\n- [ ] Eggs ➕ 2026-12-27\n")))
    }

    @Test func theUndoSaysWhatWasAddedAndPutsAMovedItemBack() throws {
        func said(_ what: EditUndo.What) -> String { EditUndo.label(what, before: [], after: []).said }
        #expect(said(.toBuy(note: "Shopping", items: 1, first: "Eggs", section: "Corner shop")) == "Added Eggs to Corner shop.")
        #expect(said(.toBuy(note: "Shopping", items: 7, first: "Eggs", section: nil)) == "Added 7 items to Shopping.")
        #expect(said(.movedToBuy(item: "Eggs", section: "Corner shop")) == "Moved Eggs to Corner shop.")
        guard case .written(let after) = moved(Self.note, "Bread", "House") else { Issue.record("not moved"); return }
        let undo = try #require(EditUndo.receipt(path: "S.md", old: Self.note, new: after, what: .movedToBuy(item: "Bread", section: "House")))
        #expect(try EditUndo.reverted(after, undo) == Self.note)
    }
}
