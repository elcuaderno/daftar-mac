import Foundation

/// The rows of the sidebar's search as one list from top to bottom, which
/// is what the arrow keys walk and Return opens: the notes found by name,
/// then the hits in the text, then the notes near in meaning. A note is
/// one row: the first list that has it keeps it.
public enum SearchRows {
    public enum Kind: Sendable, Hashable {
        /// Found by its name, as Quick Open finds it.
        case name
        /// Found by its text: opening it marks the word in the note.
        case text
        /// Found by meaning: it opens at the section that is near.
        case meaning
    }

    public struct Row: Sendable, Hashable {
        public var kind: Kind
        public var path: String
        /// The zero-based line a hit by meaning opens at.
        public var line: Int?

        public init(kind: Kind, path: String, line: Int? = nil) {
            self.kind = kind
            self.path = path
            self.line = line
        }
    }

    /// [names], then [text] without the notes above, then [meaning]
    /// without the notes above, each in its own order.
    public static func flatten(names: [String], text: [String], meaning: [Meaning.Hit] = []) -> [Row] {
        var seen = Set<String>()
        var rows: [Row] = []
        for path in names where seen.insert(path).inserted { rows.append(Row(kind: .name, path: path)) }
        for path in text where seen.insert(path).inserted { rows.append(Row(kind: .text, path: path)) }
        for hit in meaning where seen.insert(hit.path).inserted { rows.append(Row(kind: .meaning, path: hit.path, line: hit.zeroBasedLine)) }
        return rows
    }

    /// [index] kept inside a list of [count] rows; 0 for an empty one. The
    /// lists fill at their own pace, so the row chosen may be gone.
    public static func clamped(_ index: Int, count: Int) -> Int { max(0, min(index, count - 1)) }

    /// The row [step] rows from [index]: it stops at the first and at the last row.
    public static func moved(_ index: Int, by step: Int, count: Int) -> Int { clamped(index + step, count: count) }
}
