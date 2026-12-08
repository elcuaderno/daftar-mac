import Foundation

/// The capture inbox: the scratchpad note (`Scratchpad.md` unless
/// `scratchpad.note` names another), where quick capture puts what comes to
/// mind, in dated `## YYYY-MM-DD` sections. Each item there is meant to move
/// to its home note. An item is a list item with the lines indented under
/// it, a paragraph, or a fenced block; a paragraph that ends in `:` takes
/// the list right under it along, as it introduces it. A port of
/// `daftar-core`'s `inbox.rs` (its reading part), for the Inbox row's count
/// (`docs/specs/redesign.md` in daftar-linux, section 3.2).
public enum Inbox {
    /// One item of the inbox.
    public struct Item: Sendable, Equatable {
        /// Its first line, from 0.
        public var line: Int
        /// Its lines as the note has them, without a `\r`.
        public var lines: [String]
        /// The text of the heading it is under, `2026-10-29` in a dated section.
        public var heading: String?
        /// Its lines on one line, trimmed, the first without its list mark.
        public var text: String

        /// Its words as the Inbox page shows them on one line: every line
        /// trimmed and without its list mark, `Call the bank about the card`.
        public var shown: String {
            lines.compactMap { line -> String? in
                var line = line
                if let mark = Inbox.listMark(line, indented: true) { line = String(line.dropFirst(mark)) }
                let text = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: " ")
                return text.isEmpty ? nil : text
            }
            .joined(separator: " ")
        }
    }

    /// The items of [text] as the Inbox page lists them
    /// (`docs/specs/redesign.md`, section 3.4): by the heading they are
    /// under, the last heading of the note first, and in the note's order
    /// under each.
    public static func grouped(_ text: String) -> [(heading: String?, items: [Item])] {
        var groups: [(heading: String?, items: [Item])] = []
        for item in items(text) {
            if let last = groups.indices.last, groups[last].heading == item.heading {
                groups[last].items.append(item)
            } else {
                groups.append((item.heading, [item]))
            }
        }
        return groups.reversed()
    }

    /// The inbox note when the settings name none.
    public static let note = "Scratchpad.md"

    /// The inbox's vault path from the `scratchpad.note` setting: the note
    /// it names, with `.md` added, or `Scratchpad.md`.
    public static func path(_ setting: String?) -> String {
        let named = (setting ?? "").trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if named.isEmpty { return note }
        return named.lowercased().hasSuffix(".md") ? named : named + ".md"
    }

    /// The items of [text], in order. Headings, rules, blank lines and the
    /// front matter are not items.
    public static func items(_ text: String) -> [Item] {
        // By the UTF-16 line break: `\r\n` is one Character, which a split on "\n" would not cut.
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        var items: [Item] = []
        var heading: String?
        var at = frontMatterEnd(lines)
        while at < lines.count {
            let line = lines[at]
            if isBlank(line) || isRule(line) {
                at += 1
                continue
            }
            if let text = headingText(line) {
                heading = text
                at += 1
                continue
            }
            let end = itemEnd(lines, at)
            let taken = Array(lines[at..<end])
            items.append(Item(line: at, lines: taken, heading: heading, text: shown(taken)))
            at = end
        }
        return items
    }

    // MARK: Lines

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    /// The line after the front matter, or 0 when there is none.
    private static func frontMatterEnd(_ lines: [String]) -> Int {
        guard lines.first.map(trimmedEnd) == "---" else { return 0 }
        guard let close = lines.dropFirst().firstIndex(where: { trimmedEnd($0) == "---" || trimmedEnd($0) == "..." }) else { return 0 }
        return close + 1
    }

    private static func trimmedEnd(_ line: String) -> String {
        String(line.reversed().drop(while: \.isWhitespace).reversed())
    }

    /// An ATX heading's text.
    static func headingText(_ line: String) -> String? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3 else { return nil }
        let marks = trimmed.prefix { $0 == "#" }.count
        let rest = trimmed.dropFirst(marks)
        guard (1...6).contains(marks), rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// A thematic break: three or more of one of `-`, `*`, `_`, with spaces between.
    private static func isRule(_ line: String) -> Bool {
        let indent = line.prefix { $0 == " " }.count
        guard indent <= 3 else { return false }
        let marks = line.dropFirst(indent).filter { $0 != " " && $0 != "\t" }
        guard let first = marks.first, "-*_".contains(first), marks.count >= 3 else { return false }
        return marks.allSatisfy { $0 == first }
    }

    /// The length of a list mark at the line's start (`- `, `* `, `+ `,
    /// `1. `, `2) `), the spaces after it included; nil when there is none.
    /// [indented] lets spaces stand before it.
    static func listMark(_ line: String, indented: Bool = false) -> Int? {
        let chars = Array(line)
        var at = 0
        if indented { while at < chars.count, chars[at] == " " || chars[at] == "\t" { at += 1 } }
        guard at < chars.count else { return nil }
        if "-*+".contains(chars[at]) {
            at += 1
        } else {
            let digits = chars[at...].prefix { $0.isASCII && $0.isNumber }.count
            guard digits > 0, at + digits < chars.count, chars[at + digits] == "." || chars[at + digits] == ")" else { return nil }
            at += digits + 1
        }
        if at == chars.count { return indented ? nil : at }
        guard chars[at] == " " || chars[at] == "\t" else { return nil }
        while at < chars.count, chars[at] == " " || chars[at] == "\t" { at += 1 }
        return at
    }

    private static func isListItem(_ line: String) -> Bool { listMark(line) != nil }

    private static func fence(_ line: String) -> String? {
        let trimmed = line.drop(while: \.isWhitespace)
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func isIndented(_ line: String) -> Bool {
        (line.first == " " || line.first == "\t") && !isBlank(line)
    }

    /// Where a block that is not a list item or a fence stops.
    private static func breaksParagraph(_ line: String) -> Bool {
        isBlank(line) || headingText(line) != nil || isRule(line) || fence(line) != nil || isListItem(line)
    }

    /// The line after the item that starts on [at].
    private static func itemEnd(_ lines: [String], _ at: Int) -> Int {
        let first = lines[at]
        if let mark = fence(first) {
            guard let close = lines[(at + 1)...].firstIndex(where: { $0.drop(while: \.isWhitespace).hasPrefix(mark) }) else { return lines.count }
            return close + 1
        }
        if isListItem(first) { return listItemEnd(lines, at) }
        var end = at + 1
        while end < lines.count, !breaksParagraph(lines[end]) { end += 1 }
        // "To do in the cluster:" with its list under it is one thing.
        if trimmedEnd(lines[end - 1]).hasSuffix(":") {
            var next = end
            if next < lines.count, isBlank(lines[next]) { next += 1 }
            if next < lines.count, isListItem(lines[next]) {
                end = next
                while end < lines.count, isListItem(lines[end]) { end = listItemEnd(lines, end) }
            }
        }
        return end
    }

    /// The line after the list item on [at] with the lines indented under
    /// it, blank lines among them, but not the blank lines after it.
    private static func listItemEnd(_ lines: [String], _ at: Int) -> Int {
        var end = at + 1, last = at
        while end < lines.count {
            let line = lines[end]
            if isIndented(line) {
                last = end
            } else if !isBlank(line) {
                break
            }
            end += 1
        }
        return last + 1
    }

    /// An item's lines on one line, the first without its list mark.
    private static func shown(_ lines: [String]) -> String {
        lines.enumerated().compactMap { offset, line -> String? in
            var line = line
            if offset == 0, let mark = listMark(line, indented: true) { line = String(line.dropFirst(mark)) }
            let text = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: " ")
            return text.isEmpty ? nil : text
        }
        .joined(separator: " ")
    }
}
