import Foundation

/// A note's lines for an edit that adds one of them, a tracker's or a
/// shopping list's: what the lines are, and where a new one goes. The
/// note keeps its line ending, and the lines it had.
struct NoteLines {
    /// The lines, each with the `\r` it has.
    private(set) var raw: [String]
    /// The first line under the front matter.
    let start: Int
    let headings: [Heading]
    /// The lines of fenced code, the fences among them.
    let fenced: Set<Int>
    private let crlf: Bool

    init(_ text: String) {
        raw = text.components(separatedBy: "\n")
        crlf = raw.count > 1 && raw[0].hasSuffix("\r")
        let clean = raw.map(Self.clean)
        start = FrontMatter.parse(clean).lineCount
        headings = Sections.headings(lines: raw)
        var fenced: Set<Int> = []
        var open: String?
        for index in min(start, clean.count)..<clean.count {
            let mark = NoteParser.fenceMark(clean[index]).map(String.init)
            if open != nil || mark != nil { fenced.insert(index) }
            guard let mark else { continue }
            if let marker = open {
                if mark.first == marker.first, mark.count >= marker.count { open = nil }
            } else {
                open = mark
            }
        }
        self.fenced = fenced
    }

    static func clean(_ line: String) -> String { line.hasSuffix("\r") ? String(line.dropLast()) : line }

    func line(_ index: Int) -> String { Self.clean(raw[index]) }

    var text: String { raw.joined(separator: "\n") }

    func isBlank(_ index: Int) -> Bool { raw[index].allSatisfy(\.isWhitespace) }

    /// The last line of [range] with something on it.
    func lastFilled(in range: Range<Int>) -> Int? { range.last { !isBlank($0) } }

    /// The last line of the list item on [index]: its indented lines are its
    /// own, and the rest of a code block that starts in them. For an item
    /// under another, [indent] is how far it is indented itself, and only
    /// what is further in is its own.
    func endOfItem(_ index: Int, before end: Int, indent: Int = 0) -> Int {
        var last = index
        for next in (index + 1)..<max(end, index + 1) where !isBlank(next) {
            guard raw[next].prefix(while: \.isWhitespace).count > indent || (last > index && (last...next).allSatisfy(fenced.contains)) else { break }
            last = next
        }
        return last
    }

    /// Whether [index] is a list item, outside fenced code.
    func isItem(_ index: Int) -> Bool {
        !fenced.contains(index) && raw[index].prefixMatch(of: Self.item) != nil
    }

    nonisolated(unsafe) private static let item = /[ \t]*(?:[-*+]|[0-9]+[.)])[ \t]/

    /// Puts [line] right after line [index].
    mutating func insert(_ line: String, after index: Int) { insert([line], at: index + 1) }

    /// Puts [lines] right after line [index].
    mutating func insert(_ lines: [String], after index: Int) { insert(lines, at: index + 1) }

    /// Takes the lines of [range] out, and one of two blank lines that come together there.
    mutating func remove(_ range: ClosedRange<Int>) {
        raw.removeSubrange(range)
        let at = range.lowerBound
        if at > 0, at < raw.count, isBlank(at - 1), isBlank(at) { raw.remove(at: at) }
    }

    /// Ends the text in one line break, whatever blank lines it ended in.
    mutating func endOnce() {
        while let last = raw.indices.last, isBlank(last) { raw.removeLast() }
        closeLastLine()
    }

    /// Gives the last line a line break when it has none.
    mutating func closeLastLine() {
        if raw.last?.isEmpty == false { insert([""], at: raw.count) }
    }

    /// Puts [line] at the end of [range], a section or the whole note,
    /// after one blank line and before one when more of the note follows.
    mutating func append(_ line: String, endOf range: Range<Int>) { append([line], endOf: range) }

    /// Puts [lines] at the end of [range], as one line is put.
    mutating func append(_ lines: [String], endOf range: Range<Int>) {
        let at = (lastFilled(in: range) ?? range.lowerBound - 1) + 1
        raw.removeSubrange(at..<range.upperBound)
        // The empty last element is the line ending of the line before it.
        insert((at > 0 ? [""] : []) + lines + (at < raw.count ? [""] : []), at: at)
        closeLastLine()
    }

    /// Puts [text] in the place of line [index].
    mutating func replace(_ index: Int, with text: String) {
        raw[index] = raw[index].hasSuffix("\r") ? text + "\r" : text
    }

    private mutating func insert(_ block: [String], at: Int) {
        guard crlf else { return raw.insert(contentsOf: block, at: at) }
        // The last line has no line ending: the one before a new last line gets it.
        if at == raw.count {
            if at > 0, !raw[at - 1].hasSuffix("\r") { raw[at - 1] += "\r" }
            raw += block.dropLast().map { $0 + "\r" } + block.suffix(1)
        } else {
            raw.insert(contentsOf: block.map { $0 + "\r" }, at: at)
        }
    }
}
