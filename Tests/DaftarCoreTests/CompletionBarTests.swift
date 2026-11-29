import Foundation
import Testing

@testable import DaftarCore

@Suite struct CompletionBarTests {
    func item(_ label: String) -> LinkCompletion.Item { LinkCompletion.Item(label: label, insert: label) }

    @Test func itOpensInALinkOrATagAndNowhereElse() throws {
        let link = try #require(CompletionBar("See [[Kub]]" as NSString, caret: 9))
        #expect(link.kind == .link && link.start == 6 && link.range == NSRange(location: 6, length: 3))
        let tag = try #require(CompletionBar("Some #proj" as NSString, caret: 10))
        #expect(tag.kind == .tag && tag.range == NSRange(location: 6, length: 4))
        #expect(CompletionBar("plain words" as NSString, caret: 5) == nil)
        // A heading's `#` is no tag, and a closed link no link.
        #expect(CompletionBar("# Title" as NSString, caret: 1) == nil)
        #expect(CompletionBar("[[Done]] after" as NSString, caret: 12) == nil)
    }

    @Test func itFollowsTheTypingAndClosesWhenTheCaretLeaves() throws {
        let bar = try #require(CompletionBar("[[Ku]]" as NSString, caret: 4))
        let typed = try #require(bar.following("[[Kub]]" as NSString, caret: 5))
        #expect(typed.range == NSRange(location: 2, length: 3))
        // `#` in a link is still the same link, now asking for headings.
        #expect(bar.following("[[Kub#]]" as NSString, caret: 6)?.range.length == 4)
        // Back over the `[[`, out past `]]`, or a `|`: closed.
        #expect(bar.following("[[Ku]]" as NSString, caret: 1) == nil)
        #expect(bar.following("[[Ku]] x" as NSString, caret: 8) == nil)
        #expect(bar.following("[[Ku|]]" as NSString, caret: 5) == nil)
        // A link that starts elsewhere is another list.
        #expect(bar.following("x [[Ku]]" as NSString, caret: 6) == nil)
        // A tag never becomes a link.
        let tag = try #require(CompletionBar("#pro" as NSString, caret: 4))
        #expect(tag.following("#pro [[" as NSString, caret: 7) == nil)
    }

    @Test func theChosenRowMovesAndStaysWhileTheRowsDoNot() throws {
        var bar = try #require(CompletionBar("[[a]]" as NSString, caret: 3)).showing([item("a"), item("ab"), item("abc")])
        #expect(bar.choice?.label == "a")
        bar.move(by: 1)
        bar.move(by: 5)
        #expect(bar.chosen == 2)
        bar.move(by: -9)
        #expect(bar.chosen == 0)
        bar.choose(1)
        bar.choose(7)
        #expect(bar.choice?.label == "ab")
        // The same rows asked again keep the choice; other rows choose the best, the first.
        #expect(bar.showing([item("a"), item("ab"), item("abc")]).chosen == 1)
        #expect(bar.showing([item("ab"), item("abc")]).chosen == 0)
        #expect(bar.showing([]).choice == nil)
    }

    @Test func aNewNoteRowIsOfferedOnlyForANameNoNoteHas() {
        let notes = [LinkCompletion.Note(name: "Kubernetes", folder: "Learning"), LinkCompletion.Note(name: "Work/Plan", folder: "Work")]
        let rows = LinkCompletion.notes(notes, matching: "Kub", offerNew: true)
        #expect(rows.first?.detail == "Learning")
        #expect(rows.last == LinkCompletion.Item(label: "Link to new note \u{201C}Kub\u{201D}", insert: "Kub", kind: .newNote, title: "New note \u{201C}Kub\u{201D}", detail: "Create"))
        #expect(LinkCompletion.notes(notes, matching: "kubernetes", offerNew: true).allSatisfy { $0.kind != .newNote })
        #expect(LinkCompletion.notes(notes, matching: "plan", offerNew: true).allSatisfy { $0.kind != .newNote })
        #expect(LinkCompletion.notes(notes, matching: "", offerNew: true).allSatisfy { $0.kind != .newNote })
        // Neovim's menu asks without it.
        #expect(LinkCompletion.notes(notes, matching: "Kub").allSatisfy { $0.kind != .newNote })
        // A note at the vault's top shows its folder as "/".
        #expect(LinkCompletion.notes([LinkCompletion.Note(name: "Top", folder: "")], matching: "").first?.detail == "/")
    }

    @Test func eachRowKindHasItsDetail() {
        let heading = LinkCompletion.headings([Heading(level: 3, text: "Pods", line: 4)], matching: "", note: "K")
        #expect(heading.first?.kind == .heading && heading.first?.detail == "H3")
        let tags = LinkCompletion.tags(["home": 4], matching: "")
        #expect(tags.first?.title == "#home" && tags.first?.detail == "4" && tags.first?.label == "#home  4")
    }
}
