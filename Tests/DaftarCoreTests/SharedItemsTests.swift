import Testing

@testable import DaftarCore

/// `docs/specs/shopping-list.md` §2.1 in daftar-linux, by the names of its own tests: a pasted text as items to buy.
@Suite struct SharedItemsTests {
    private let chat = "[11:58, 30/12/2026] Sara Example: Eggs\nSoap (jabón)\n[11:59, 30/12/2026] Sara Example: Milk: 2 bottles"

    /// One message of one item, as the chats write them.
    private let messages = [
        "[30/12/2026, 11:58:03] Sara: Eggs", "30/12/2026, 11:58 - Sara: Eggs", "12/30/26, 11:58\u{202F}PM - Sara: Eggs",
        "[۱۱:۵۸، ۱۴۰۵/۱۰/۰۹] سارا: Eggs", "[30/12, 11:58] Sara: Eggs", "[12/30, 11:58 AM] Sara: Eggs", "[۱۱:۵۸، ۱۰/۰۹] سارا: Eggs",
        "Sara, [30/12/2026 11:58]\nEggs",
    ]

    private let marked =
        "- Eggs\n* Milk\n• Rice\n1. Bread\n2) Soap\n- [ ] Lamp ➕ 2026-12-20 ⏳ 2026-12-30\n- [x] Tea ✅ 2026-12-01\n☐ Rope\n☑ Paint\n## Food\n---\n> Tape"

    private let asTheyAre = [
        "[big] onions: 2", "[2 kg] rice", "Milk: 2 bottles", "11:58 train ticket", "30/12 party cups", "12:30 - 2 lemons", "1.5 L juice",
        "2 kg rice", "7up", "3 eggs", "-5 bags", "salt, pepper", "half-fat milk", "Soap (jabón)",
    ]

    @Test func aChatIsItsItems() {
        #expect(SharedItems.of(chat) == ["Eggs", "Soap (jabón)", "Milk: 2 bottles"])
        for message in messages { #expect(SharedItems.of(message) == ["Eggs"], "\(message)") }
    }

    @Test func theOtherShapesOfAStamp() {
        for message in [
            "[2026-12-30, 9:05 a.m.] Sara: Eggs", "30.12.26 9:05 p. m. – Sara: Eggs", "[۱۴۰۵/۱۰/۰۹، ۱۱:۵۸ ق.ظ] سارا: Eggs",
            "\u{200E}[30/12/2026, 11:58] ~\u{A0}Sara:\u{200E} Eggs <This message was edited>", "> [30/12/2026, 11:58] Sara: - [ ] Eggs",
            "[30/12/2026, 11:58] Eggs", "[30/12/2026, 11:58] Sara:\nEggs",
        ] { #expect(SharedItems.of(message) == ["Eggs"], "\(message)") }
        // The name ends at a colon with a space after it, and is no longer than a name.
        #expect(SharedItems.of("[30/12/2026, 11:58] ratio 1:2 glue") == ["ratio 1:2 glue"])
        let long = String(repeating: "a", count: 61) + ": b"
        #expect(SharedItems.of("[30/12/2026, 11:58] " + long) == [long])
    }

    @Test func listMarksAreTakenOff() {
        #expect(SharedItems.of(marked) == ["Eggs", "Milk", "Rice", "Bread", "Soap", "Lamp", "Rope", "Tape"])
        #expect(SharedItems.of("☑\u{FE0F} Tea\n✅ Rice\n✔ Milk\n[X] Lamp\n- [ ]\n-").isEmpty)
    }

    @Test func whatOnlyLooksLikeAPrefixStays() {
        #expect(SharedItems.of(asTheyAre.joined(separator: "\n")) == asTheyAre)
        // A date with no year is a stamp only in square brackets and with a time.
        let short = ["30/12, 11:58 - Sara: Eggs", "[30/12] party cups", "[1/2] lemon", "[11:58] train ticket"]
        #expect(SharedItems.of(short.joined(separator: "\n")) == short)
        #expect(SharedItems.of("🔁 batteries") == ["🔁 batteries"])
    }

    @Test func sharedItemsAreReadOnce() {
        let twice = "Eggs ⏳ 2026-12-30 ⏳ 2026-12-31 <This message was edited>"
        for text in messages + asTheyAre + [chat, marked, twice] {
            let items = SharedItems.of(text)
            #expect(SharedItems.of(items.joined(separator: "\n")) == items, "\(text)")
        }
        #expect(SharedItems.of(twice) == ["Eggs"])
    }

    @Test func aLineEndsAtAnyBreak() {
        for end in ["\n", "\r\n", "\r", "\u{2028}", "\u{2029}", "\n\n"] {
            #expect(SharedItems.of("Eggs\(end)half\u{A0}fat milk\(end)") == ["Eggs", "half fat milk"], "\(end.debugDescription)")
        }
        #expect(SharedItems.of("نیم\u{200C}کره") == ["نیم\u{200C}کره"])
    }

    @Test func whatAChatOrAMailAddsIsLeftOut() {
        let text = "[30/12/2026, 11:58] Sara: <Media omitted>\nOn Wed, 30 Dec 2026 at 11:58, Sara Example wrote:\n> Eggs\n<Media omitted> <This message was edited>\n🛒"
        #expect(SharedItems.of(text) == ["Eggs"])
    }

    @Test func aListHasMoreThanOneLine() {
        #expect(SharedItems.isList("Eggs\r\nMilk") && !SharedItems.isList("Eggs\n") && !SharedItems.isList("salt, pepper"))
    }
}
