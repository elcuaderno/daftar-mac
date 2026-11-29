import Foundation
import Testing

@testable import DaftarCore

/// ⌘B and its like, as a rule of the text and the selection. A note is
/// written with `▮` at the caret, or `▮` and `◂` around the selection.
@Suite struct InlineFormatTests {
    /// The text and the selection a marked note says.
    func parsed(_ note: String) -> (text: NSString, selection: NSRange) {
        var text = note as NSString
        let start = text.range(of: "▮").location
        text = text.replacingCharacters(in: NSRange(location: start, length: 1), with: "") as NSString
        let end = text.range(of: "◂").location
        guard end != NSNotFound else { return (text, NSRange(location: start, length: 0)) }
        text = text.replacingCharacters(in: NSRange(location: end, length: 1), with: "") as NSString
        return (text, NSRange(location: start, length: end - start))
    }

    func marked(_ text: NSString, _ selection: NSRange) -> String {
        var out = text
        if selection.length > 0 { out = out.replacingCharacters(in: NSRange(location: NSMaxRange(selection), length: 0), with: "◂") as NSString }
        return out.replacingCharacters(in: NSRange(location: selection.location, length: 0), with: "▮")
    }

    /// The note after the key of [marker].
    func key(_ marker: String, _ note: String) -> String {
        let (text, selection) = parsed(note)
        let edit = InlineFormat.toggle(marker: marker, in: text, selection: selection)
        return marked(text.replacingCharacters(in: edit.range, with: edit.text) as NSString, edit.selection)
    }

    func wrapped(_ marker: String, _ note: String) -> Bool {
        let (text, selection) = parsed(note)
        return InlineFormat.isWrapped(marker: marker, in: text, selection: selection)
    }

    @Test func aSelectionIsWrappedAndTheSameKeyTakesTheMarksOff() {
        #expect(key("**", "make ▮this◂ bold") == "make **▮this◂** bold")
        // The fault: the word selected inside its marks got a second pair.
        #expect(key("**", "make **▮this◂** bold") == "make ▮this◂ bold")
        // The marks inside the selection, as before.
        #expect(key("**", "make ▮**this**◂ bold") == "make ▮this◂ bold")
        for marker in ["*", "==", "~~", "`"] {
            let on = key(marker, "a ▮word◂ b")
            #expect(on == "a \(marker)▮word◂\(marker) b")
            #expect(key(marker, on) == "a ▮word◂ b")
        }
        // Part of a bold run: the whole run's marks go, the selection stays on its letters.
        #expect(key("**", "**two ▮wor◂ds** end") == "two ▮wor◂ds end")
        // The spaces at the selection's ends stay outside the marks.
        #expect(key("**", "make▮ this ◂bold") == "make **▮this◂** bold")
        #expect(key("==", "▮   ◂") == "==▮   ◂==")
    }

    @Test func italicIsNotTheStarOfBold() {
        // A word in bold gets italic too, and each key then takes off only its own mark.
        #expect(key("*", "a **▮word◂** b") == "a ***▮word◂*** b")
        #expect(key("*", "a ***▮word◂*** b") == "a **▮word◂** b")
        #expect(key("**", "a ***▮word◂*** b") == "a *▮word◂* b")
        #expect(key("**", "a *▮word◂* b") == "a ***▮word◂*** b")
        // Bold selected whole is not italic.
        #expect(key("*", "▮**word**◂") == "*▮**word**◂*")
        #expect(!wrapped("*", "a **▮word◂** b") && wrapped("**", "a **▮word◂** b"))
        #expect(wrapped("*", "a ***▮word◂*** b") && wrapped("**", "a ***▮word◂*** b"))
        // Italic inside bold: each is found by its own run.
        #expect(key("*", "**bold *▮it◂* more**") == "**bold ▮it◂ more**")
        #expect(key("**", "**bold *▮it◂* more**") == "bold *▮it◂* more")
    }

    @Test func aCaretInAWordTakesTheWord() {
        #expect(key("**", "make th▮is bold") == "make **th▮is** bold")
        #expect(key("**", "make **th▮is** bold") == "make th▮is bold")
        #expect(key("`", "run snake_ca▮se now") == "run `snake_ca▮se` now")
        // Persian, with the joiner inside the word, and a letter with a combining mark.
        #expect(key("**", "او می‌خوا▮هد رفت") == "او **می‌خوا▮هد** رفت")
        #expect(key("*", "cafe\u{301}▮s") == "*cafe\u{301}▮s*")
        // An emoji is no letter of a word, and the caret is never put inside one.
        #expect(key("==", "ab▮cd😀ef") == "==ab▮cd==😀ef")
        // At a word's start or end, and between spaces, the key opens an empty pair.
        #expect(key("**", "make ▮this") == "make **▮**this")
        #expect(key("**", "make this▮") == "make this**▮**")
        #expect(key("*", "a ▮ b") == "a *▮* b")
        #expect(key("**", "▮") == "**▮**")
    }

    @Test func aSecondPressLeavesWhatTheFirstOpened() {
        // The empty pair goes.
        for marker in ["**", "*", "==", "~~", "`"] {
            #expect(key(marker, "a \(marker)▮\(marker) b") == "a ▮ b", "\(marker)")
        }
        #expect(key("**", "**▮**") == "▮")
        // Bold opened, then italic: italic joins it, and each key takes its own away.
        #expect(key("*", "**▮**") == "***▮***")
        #expect(key("*", "***▮***") == "**▮**")
        #expect(key("**", "***▮***") == "*▮*")
        // The two stars of bold are not an empty italic pair.
        #expect(key("*", "*▮*bold** x") == "**▮**bold** x")
        // Typed text, then the key again: the caret steps over the closing mark and nothing is written.
        #expect(key("**", "say **bold▮** now") == "say **bold**▮ now")
        #expect(key("==", "==🔴hot▮==") == "==🔴hot==▮")
        let (text, selection) = parsed("say **bold▮** now")
        let step = InlineFormat.toggle(marker: "**", in: text, selection: selection)
        #expect(!step.changesText && step.range.length == 0)
        // A caret elsewhere in the run takes the marks off.
        #expect(key("**", "say **▮bold** now") == "say ▮bold now")
        #expect(key("**", "say **two ▮words** now") == "say two ▮words now")
    }

    @Test func aHighlightGoesWithItsCircle() {
        #expect(key("==", "a ==🔴▮hot◂== b") == "a ▮hot◂ b")
        #expect(key("==", "a ▮==🟢kept==◂ b") == "a ▮kept◂ b")
        #expect(key("==", "a ==🟣con▮tested== b") == "a con▮tested b")
        // The selection began on the circle: it begins at the text.
        #expect(key("==", "a ==▮🔵no◂t== b") == "a ▮no◂t b")
        func colour(_ circle: String?, _ note: String) -> String {
            let (text, selection) = parsed(note)
            let edit = InlineFormat.highlight(circle: circle, in: text, selection: selection)
            return marked(text.replacingCharacters(in: edit.range, with: edit.text) as NSString, edit.selection)
        }
        // A colour wraps as the vault writes it: the circle straight after `==`, no space.
        #expect(colour("🔴", "a ▮trap◂ b") == "a ==🔴▮trap◂== b")
        #expect(colour(nil, "a ▮key◂ b") == "a ==▮key◂== b")
        // A highlight that is there changes its colour and keeps its text.
        #expect(colour("🟢", "a ==🔴▮trap◂== b") == "a ==🟢▮trap◂== b")
        #expect(colour("🔵", "a ==▮plain◂== b") == "a ==🔵▮plain◂== b")
        #expect(colour(nil, "a ==🟠▮old◂== b") == "a ==▮old◂== b")
        #expect(colour("🟣", "a ▮==🔴all==◂ b") == "a ▮==🟣all==◂ b")
        #expect(colour("🟠", "a ==🔴tr▮ap== b") == "a ==🟠tr▮ap== b")
        // A caret in the empty pair the key left takes the colour there, and the pair stays.
        #expect(colour("🔴", "a ==▮==") == "a ==🔴▮==")
        #expect(colour("🔴", "a ==▮== b") == "a ==🔴▮== b")
    }

    @Test func whatIsNoMarkIsLeftAlone() {
        // A list's star and a product's are not italic's.
        #expect(!wrapped("*", "* item ▮word◂ and * more"))
        #expect(key("*", "2 * 3 ▮word◂ 4 * 5") == "2 * 3 *▮word◂* 4 * 5")
        // A mark in a code span is code.
        #expect(!wrapped("**", "`a ** b` ▮word◂ `c ** d`"))
        #expect(wrapped("`", "`a ▮**◂ b`"))
        // The marks of another line are not around this one.
        #expect(!wrapped("**", "**one\n▮two◂\nthree**"))
        // A selection over lines is wrapped as before.
        #expect(key("**", "▮one\ntwo◂") == "**▮one\ntwo◂**")
        // The active state of the bar: a caret counts too.
        #expect(wrapped("==", "==🔴ho▮t==") && wrapped("~~", "~~▮gone◂~~") && !wrapped("~~", "▮gone◂"))
    }

    /// Any text, any selection: the edit is inside the text, the selection
    /// after it is too, and what the key adds or takes is only its marks.
    @Test func anyTextAndSelectionGiveAnEditInsideTheText() {
        var seed: UInt64 = 0x5EED_F0A7
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(max(1, bound)))
        }
        let pieces = ["*", "**", "==", "~~", "`", " ", "\n", "word", "می‌خواهم", "🔴", "😀", "e\u{301}", "_", "a", "-", "* "]
        for _ in 0..<4000 {
            let note = (0..<next(12)).map { _ in pieces[next(pieces.count)] }.joined() as NSString
            // A caret stands between letters, never inside an emoji's two units.
            func whole(_ place: Int) -> Int { place < note.length ? note.rangeOfComposedCharacterSequence(at: place).location : place }
            let start = whole(next(note.length + 1))
            let selection = NSRange(location: start, length: whole(start + next(note.length - start + 1)) - start)
            for marker in ["**", "*", "==", "~~", "`"] {
                let edit = InlineFormat.toggle(marker: marker, in: note, selection: selection)
                #expect(NSMaxRange(edit.range) <= note.length)
                let after = note.replacingCharacters(in: edit.range, with: edit.text) as NSString
                #expect(edit.selection.location >= 0 && NSMaxRange(edit.selection) <= after.length)
                // By scalar: a random caret may stand inside a letter and its combining mark.
                func bare(_ text: NSString) -> [Unicode.Scalar] { (text as String).unicodeScalars.filter { !"*=~`🔴🟠🟡🟢🔵🟣".unicodeScalars.contains($0) } }
                #expect(bare(after) == bare(note), "\(marker) on \(note) at \(selection)")
                _ = InlineFormat.isWrapped(marker: marker, in: note, selection: selection)
            }
            let colour = InlineFormat.highlight(circle: "🟢", in: note, selection: selection)
            let after = note.replacingCharacters(in: colour.range, with: colour.text) as NSString
            #expect(NSMaxRange(colour.selection) <= after.length)
        }
    }
}
