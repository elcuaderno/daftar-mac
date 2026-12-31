import Foundation

/// A text pasted from another app as items to buy, one a line: a list
/// written to oneself in a chat, or copied from a note
/// (`docs/specs/shopping-list.md` in daftar-linux, section 2.1). What is not
/// certain is kept, since the person sees the items before anything is
/// written. A port of Android's `SharedItems.kt`.
public enum SharedItems {
    /// The items of [text], in its order. Read again, they are the same items.
    public static func of(_ text: String) -> [String] { lines(text).compactMap(item) }

    /// [text] cut at every line break a chat or an editor writes.
    static func lines(_ text: String) -> [String] {
        // By scalars: `\r\n` is one Character, and a mark after a break is one with it.
        text.unicodeScalars.split(omittingEmptySubsequences: false) { breaks.contains($0) }.map(String.init)
    }

    private static let breaks: Set<Unicode.Scalar> = ["\n", "\r", "\u{2028}", "\u{2029}"]

    /// Whether [text] has more than one line with something on it: a list, and not an item.
    public static func isList(_ text: String) -> Bool {
        lines(text).lazy.filter { !$0.allSatisfy(\.isWhitespace) }.prefix(2).count > 1
    }

    /// What [line] asks to buy, or nil when it is no item.
    private static func item(_ line: String) -> String? {
        var kept = String.UnicodeScalarView()
        for scalar in line.unicodeScalars where !isDirection(scalar) {
            kept.append(scalar == "\u{A0}" || scalar == "\u{202F}" ? " " : scalar)
        }
        var rest = trimmed(String(kept))
        while true {
            if senderAbove.matches(rest) || ticked.matches(rest) { return nil }
            let next = withoutEnd(withoutStart(rest))
            if next == rest { break }
            rest = next
        }
        return isLeftOut(rest) ? nil : rest
    }

    /// The marks that only set a direction, and the byte order mark.
    private static func isDirection(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF: true
        default: false
        }
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// [line] without the first quote mark, chat's prefix, list mark or empty box it starts with.
    private static func withoutStart(_ line: String) -> String {
        for start in starts {
            if let length = start.length(line) { return trimmed((line as NSString).substring(from: length)) }
        }
        return line
    }

    /// [line] without a chat's note that it was edited, and without a task's own marks.
    private static func withoutEnd(_ line: String) -> String {
        let said = line.hasSuffix(edited) ? trimmed(String(line.dropLast(edited.count))) : line
        // A mark with nothing in front of it is all the line says.
        let text = TaskMetadata.split(said).text
        return text.isEmpty ? said : text
    }

    private static func isLeftOut(_ line: String) -> Bool {
        line == noMedia || (line.hasPrefix("On ") && line.hasSuffix("wrote:")) || heading.matches(line)
            || !line.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.generalCategory == .decimalNumber }
    }

    private static let edited = "<This message was edited>"
    private static let noMedia = "<Media omitted>"

    /// A pattern tried at a line's start.
    private struct Pattern: Sendable {
        let regex: NSRegularExpression
        init(_ pattern: String) { regex = try! NSRegularExpression(pattern: pattern) }

        /// The UTF-16 length of what it finds at the start of [line].
        func length(_ line: String) -> Int? {
            regex.firstMatch(in: line, options: .anchored, range: NSRange(location: 0, length: line.utf16.count))?.range.length
        }

        func matches(_ line: String) -> Bool { length(line) != nil }
    }

    private static let digit = "[0-9۰-۹٠-٩]"
    private static let date =
        "(?:\(digit){4}(?:/\(digit){1,2}/|\\.\(digit){1,2}\\.|-\(digit){1,2}-)\(digit){1,2}"
        + "|\(digit){1,2}(?:/\(digit){1,2}/|\\.\(digit){1,2}\\.|-\(digit){1,2}-)(?:\(digit){4}|\(digit){2}))"
    private static let time = "\(digit){1,2}:\(digit){2}(?::\(digit){2})?(?: ?(?:[AaPp]\\.? ?[Mm]\\.?|[قب]\\.ظ\\.?))?"
    private static let between = "(?: *[,،] *| +)"
    private static let stamp = "(?:\(date)\(between)\(time)|\(time)\(between)\(date))"

    /// A date with no year, which is one only in square brackets with a time: `30/12` alone is as well a share.
    private static let shortDate = "\(digit){1,2}[/.-]\(digit){1,2}"
    private static let bracketed = "\\[ *(?:\(stamp)|\(shortDate)\(between)\(time)|\(time)\(between)\(shortDate)) *\\]"

    /// The sender after a stamp, up to the first colon, which ends the line or has a space after it.
    private static let sender = "(?:[^:\\s][^:]{0,59}:(?:\\s+|$))?"

    private static let starts = [
        Pattern(">+"),
        Pattern("\(bracketed)\\s*\(sender)"),
        Pattern("\(stamp) +[-–](?:\\s+|$)\(sender)"),
        Pattern("(?:[-*+•‣◦·–—]|\(digit){1,3}[.)])\\s+"),
        Pattern("(?:\\[ \\]|[☐▢]\u{FE0F}?)"),
    ]

    /// A box that is ticked: bought already.
    private static let ticked = Pattern("(?:\\[[xX]\\](?:\\s|$)|[☑✅✔])")

    /// `Sara, [30/12/2026 11:58]`, which some chats write over a message.
    private static let senderAbove = Pattern("[^:\\[\\]]{1,60}[,،] *\(bracketed)$")
    private static let heading = Pattern("#{1,6}(?:\\s|$)")
}
