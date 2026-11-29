import Foundation

/// ⌘B and its like: what a formatting key does to the selection. A key is a
/// toggle, so the marks go when the selection has them (inside it, or around
/// it anywhere on its line), a caret inside a word formats the word, and a
/// second press of the key that opened an empty pair takes the pair away
/// again. Pure functions of the text and the selection, in UTF-16 units, so
/// the editor only applies the edit.
public enum InlineFormat {
    /// One edit: [text] goes in place of [range], and [selection] is
    /// selected in the text after it. An edit that changes nothing (a caret
    /// stepping over a closing mark) has an empty range and no text.
    public struct Edit: Equatable, Sendable {
        public var range: NSRange
        public var text: String
        public var selection: NSRange

        /// Whether the text changes, or only the selection.
        public var changesText: Bool { range.length > 0 || !text.isEmpty }
    }

    /// The circles that colour a highlight, straight after its `==`; the
    /// squares read the same. A highlight taken off goes with its circle.
    public static let circles = ["🔴", "🟠", "🟡", "🟢", "🔵", "🟣", "🟥", "🟧", "🟨", "🟩", "🟦", "🟪"]

    /// A run of the marker's character on a line: `**` is one run of two.
    private struct Run {
        var start: Int
        var length: Int
        var end: Int { start + length }
    }

    /// A pair of marks around some text: where the opening mark's own
    /// characters are, and the closing mark's.
    private struct Pair {
        var open: NSRange
        var close: NSRange
        /// The text between the marks.
        var inner: NSRange { NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)) }
    }

    /// Whether a run of [length] of the marker's character holds [marker]:
    /// `*` is in a run of one or of three (`***` is bold and italic), never
    /// in the two of `**`; `**` is in a run of two or more.
    private static func holds(_ marker: String, runOf length: Int) -> Bool {
        let width = (marker as NSString).length
        if marker == "*" { return length == 1 || length == 3 }
        return length >= width
    }

    /// Whether a run is a pair with nothing in it, as the key writes it with
    /// no selection: `****` for bold, `**` for italic, `******` for both.
    private static func isEmptyPair(_ marker: String, runOf length: Int) -> Bool {
        let width = (marker as NSString).length
        return length == 2 * width || ((marker == "*" || marker == "**") && length == 6)
    }

    private static func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0xA0 }

    /// The line [location] is on, without its line break.
    private static func line(of text: NSString, at location: Int) -> NSRange {
        let range = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
        var contents = 0
        text.getLineStart(nil, end: nil, contentsEnd: &contents, for: range)
        return NSRange(location: range.location, length: contents - range.location)
    }

    /// The runs of [unit] in [line].
    private static func runs(of unit: unichar, in text: NSString, line: NSRange) -> [Run] {
        var out: [Run] = []
        var at = line.location
        let end = NSMaxRange(line)
        while at < end {
            guard text.character(at: at) == unit else {
                at += 1
                continue
            }
            var stop = at
            while stop < end, text.character(at: stop) == unit { stop += 1 }
            out.append(Run(start: at, length: stop - at))
            at = stop
        }
        return out
    }

    /// The run of the marker's character that holds the unit at [location], or nil.
    private static func run(at location: Int, of unit: unichar, in text: NSString) -> Run? {
        guard location >= 0, location < text.length, text.character(at: location) == unit else { return nil }
        var start = location, end = location
        while start > 0, text.character(at: start - 1) == unit { start -= 1 }
        while end < text.length, text.character(at: end) == unit { end += 1 }
        return Run(start: start, length: end - start)
    }

    /// The pairs of [marker] on [line], the first mark with the second and
    /// so on. A mark opens only before a letter and closes only after one,
    /// so the `*` of a list item or of `2 * 3` is no mark, and nothing in a
    /// code span is one (but for the code's own mark).
    private static func pairs(of marker: String, in text: NSString, line: NSRange) -> [Pair] {
        let width = (marker as NSString).length
        let unit = (marker as NSString).character(at: 0)
        let code: [NSRange] = marker == "`" ? [] : pairs(of: "`", in: text, line: line).map { NSUnionRange($0.open, $0.close) }
        var out: [Pair] = []
        var open: Run?
        for run in runs(of: unit, in: text, line: line) where holds(marker, runOf: run.length) && !isEmptyPair(marker, runOf: run.length) {
            if code.contains(where: { NSLocationInRange(run.start, $0) }) { continue }
            let opens = run.end < NSMaxRange(line) && !isSpace(text.character(at: run.end))
            let closes = run.start > line.location && !isSpace(text.character(at: run.start - 1))
            if let first = open {
                guard closes else { continue }
                // The mark's own characters are the ones beside the text.
                out.append(Pair(open: NSRange(location: first.end - width, length: width), close: NSRange(location: run.start, length: width)))
                open = nil
            } else if opens {
                open = run
            }
        }
        return out
    }

    /// The pair of [marker] whose text holds all of [selection], when the selection is on one line.
    private static func pair(around selection: NSRange, marker: String, in text: NSString) -> Pair? {
        guard selection.location <= text.length, NSMaxRange(selection) <= text.length else { return nil }
        let line = line(of: text, at: selection.location)
        guard NSMaxRange(selection) <= NSMaxRange(line) else { return nil }
        return pairs(of: marker, in: text, line: line).first { $0.inner.location <= selection.location && NSMaxRange(selection) <= NSMaxRange($0.inner) }
    }

    /// Whether the selection itself starts and ends with [marker]: `**word**` selected whole.
    private static func holdsMarks(_ selection: NSRange, marker: String, in text: NSString) -> Bool {
        let width = (marker as NSString).length
        let unit = (marker as NSString).character(at: 0)
        guard selection.length >= 2 * width, NSMaxRange(selection) <= text.length else { return false }
        let selected = text.substring(with: selection)
        guard selected.hasPrefix(marker), selected.hasSuffix(marker) else { return false }
        guard let first = run(at: selection.location, of: unit, in: text), let last = run(at: NSMaxRange(selection) - 1, of: unit, in: text) else { return false }
        // One run alone is an empty pair, which holds no text to free.
        return first.start != last.start && holds(marker, runOf: first.length) && holds(marker, runOf: last.length)
    }

    /// How long the circle at the start of a highlight's text is, in UTF-16 units; 0 with none.
    private static func circle(at location: Int, in text: NSString, marker: String) -> Int {
        guard marker == "==" else { return 0 }
        for circle in circles {
            let length = (circle as NSString).length
            if location + length <= text.length, text.substring(with: NSRange(location: location, length: length)) == circle { return length }
        }
        return 0
    }

    /// A letter of a word: a letter, a digit, a combining mark, `_`, and the
    /// joiners inside a Persian word (`می‌خواهم` is one word).
    private static func isWord(_ piece: String) -> Bool {
        !piece.isEmpty
            && piece.unicodeScalars.allSatisfy { scalar in
                if scalar == "_" || scalar.value == 0x200C || scalar.value == 0x200D { return true }
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .nonspacingMark, .spacingMark, .enclosingMark:
                    return true
                default: return false
                }
            }
    }

    /// The word a caret is inside of: letters on both sides of it. A caret
    /// at a word's start or end is not in it, so the key there opens an
    /// empty pair to type in.
    static func word(at caret: Int, in text: NSString) -> NSRange? {
        guard caret > 0, caret < text.length else { return nil }
        let before = text.rangeOfComposedCharacterSequence(at: caret - 1)
        let after = text.rangeOfComposedCharacterSequence(at: caret)
        // A caret inside a letter's own units is in no place a person can put it.
        guard NSMaxRange(before) == caret, after.location == caret else { return nil }
        guard isWord(text.substring(with: before)), isWord(text.substring(with: after)) else { return nil }
        var start = before.location
        while start > 0 {
            let piece = text.rangeOfComposedCharacterSequence(at: start - 1)
            guard isWord(text.substring(with: piece)) else { break }
            start = piece.location
        }
        var end = NSMaxRange(after)
        while end < text.length {
            let piece = text.rangeOfComposedCharacterSequence(at: end)
            guard isWord(text.substring(with: piece)) else { break }
            end = NSMaxRange(piece)
        }
        return NSRange(location: start, length: end - start)
    }

    /// Whether the key would take [marker] off: the selection holds the
    /// marks, or the marks are around it on its line. The format bar shows
    /// its button pressed in then.
    public static func isWrapped(marker: String, in text: NSString, selection: NSRange) -> Bool {
        guard !marker.isEmpty, selection.location != NSNotFound, NSMaxRange(selection) <= text.length else { return false }
        if selection.length > 0, holdsMarks(selection, marker: marker, in: text) { return true }
        return pair(around: selection, marker: marker, in: text) != nil
    }

    /// The edit that takes [pair] off, with [selection] still on the same letters.
    private static func removing(_ pair: Pair, marker: String, in text: NSString, selection: NSRange) -> Edit {
        let lead = pair.open.length + circle(at: NSMaxRange(pair.open), in: text, marker: marker)
        let inner = NSRange(location: pair.open.location + lead, length: pair.close.location - pair.open.location - lead)
        func moved(_ place: Int) -> Int { max(inner.location, min(place, NSMaxRange(inner))) - lead }
        let start = moved(selection.location), end = moved(NSMaxRange(selection))
        return Edit(
            range: NSRange(location: pair.open.location, length: NSMaxRange(pair.close) - pair.open.location), text: text.substring(with: inner),
            selection: NSRange(location: start, length: end - start))
    }

    /// What the key of [marker] (`**`, `*`, `==`, `~~`, `` ` ``) does with [selection]:
    ///
    /// 1. A selection that holds both marks loses them.
    /// 2. A selection, or a caret, with the marks around it on its line loses
    ///    them and stays on the same letters. A caret just before the closing
    ///    mark steps over it instead: that is how typing leaves the bold it opened.
    /// 3. A caret between an empty pair of the mark takes the pair away.
    /// 4. A caret inside a word wraps the word, and stays at its letter.
    /// 5. Any other selection is wrapped, the spaces at its ends left outside
    ///    the marks; a caret gets an empty pair around it.
    public static func toggle(marker: String, in text: NSString, selection: NSRange) -> Edit {
        let width = (marker as NSString).length
        guard width > 0, selection.location != NSNotFound, NSMaxRange(selection) <= text.length else { return Edit(range: NSRange(location: 0, length: 0), text: "", selection: selection) }
        let unit = (marker as NSString).character(at: 0)
        if selection.length > 0 {
            if holdsMarks(selection, marker: marker, in: text) {
                let lead = width + circle(at: selection.location + width, in: text, marker: marker)
                let inner = NSRange(location: selection.location + lead, length: max(0, selection.length - lead - width))
                return Edit(range: selection, text: text.substring(with: inner), selection: NSRange(location: selection.location, length: inner.length))
            }
            if let pair = pair(around: selection, marker: marker, in: text) { return removing(pair, marker: marker, in: text, selection: selection) }
            // The spaces at the ends stay outside: `** word **` is not bold to Markdown.
            var inner = selection
            while inner.length > 0, isSpace(text.character(at: inner.location)) { inner = NSRange(location: inner.location + 1, length: inner.length - 1) }
            while inner.length > 0, isSpace(text.character(at: NSMaxRange(inner) - 1)) { inner.length -= 1 }
            if inner.length == 0 { inner = selection }
            return Edit(range: inner, text: marker + text.substring(with: inner) + marker, selection: NSRange(location: inner.location + width, length: inner.length))
        }
        let caret = selection.location
        // An empty pair with the caret in its middle, as this key left it.
        if let run = run(at: caret, of: unit, in: text) ?? run(at: caret - 1, of: unit, in: text), isEmptyPair(marker, runOf: run.length), caret == run.start + run.length / 2 {
            // The two of `**` around bold text are bold's own mark, not an empty italic.
            let opensBold = marker == "*" && run.length == 2
                && pairs(of: "**", in: text, line: line(of: text, at: caret)).contains { $0.open.location == run.start || $0.close.location == run.start }
            if !opensBold {
                return Edit(range: NSRange(location: caret - width, length: 2 * width), text: "", selection: NSRange(location: caret - width, length: 0))
            }
        }
        if let pair = pair(around: selection, marker: marker, in: text) {
            if caret == pair.close.location, pair.inner.length > 0 {
                return Edit(range: NSRange(location: caret, length: 0), text: "", selection: NSRange(location: NSMaxRange(pair.close), length: 0))
            }
            return removing(pair, marker: marker, in: text, selection: selection)
        }
        if let word = word(at: caret, in: text) {
            return Edit(range: word, text: marker + text.substring(with: word) + marker, selection: NSRange(location: caret + width, length: 0))
        }
        return Edit(range: selection, text: marker + marker, selection: NSRange(location: caret + width, length: 0))
    }

    /// The highlight's colour for a selection: [circle] is one of [circles],
    /// or nil for the default colour, which writes none. A selection that is
    /// highlighted already changes its colour; any other is wrapped as
    /// `==🔴text==`.
    public static func highlight(circle: String?, in text: NSString, selection: NSRange) -> Edit {
        let marker = "=="
        guard selection.location != NSNotFound, NSMaxRange(selection) <= text.length else { return Edit(range: NSRange(location: 0, length: 0), text: "", selection: selection) }
        let new = circle ?? ""
        let added = (new as NSString).length
        if selection.length > 0, holdsMarks(selection, marker: marker, in: text) {
            let old = Self.circle(at: selection.location + 2, in: text, marker: marker)
            let rest = text.substring(with: NSRange(location: selection.location + 2 + old, length: selection.length - 2 - old))
            return Edit(range: selection, text: marker + new + rest, selection: NSRange(location: selection.location, length: selection.length - old + added))
        }
        if let pair = pair(around: selection, marker: marker, in: text) {
            let old = Self.circle(at: NSMaxRange(pair.open), in: text, marker: marker)
            let range = NSRange(location: NSMaxRange(pair.open), length: old)
            // The selection keeps its letters: what was on the old circle goes after the new one.
            func moved(_ place: Int) -> Int { place >= NSMaxRange(range) ? place - old + added : range.location + added }
            let start = moved(selection.location), end = moved(NSMaxRange(selection))
            return Edit(range: range, text: new, selection: NSRange(location: start, length: end - start))
        }
        let wrapped = toggle(marker: marker, in: text, selection: selection)
        guard added > 0 else { return wrapped }
        let body = wrapped.text as NSString
        // A caret in the empty pair `====` the key left: the toggle would take
        // the pair away, which a colour must not do. The circle goes in at the caret.
        guard body.hasPrefix(marker) else {
            return Edit(range: NSRange(location: selection.location, length: 0), text: new, selection: NSRange(location: selection.location + added, length: 0))
        }
        // The wrap's text opens with `==`: the circle goes straight after it.
        return Edit(
            range: wrapped.range, text: body.replacingCharacters(in: NSRange(location: 2, length: 0), with: new),
            selection: NSRange(location: wrapped.selection.location + added, length: wrapped.selection.length))
    }
}
