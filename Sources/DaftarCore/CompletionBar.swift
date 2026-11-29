import Foundation

/// The editor's link and tag list: the rows for what is typed after `[[`
/// or a tag's `#`, and the chosen one. Like the slash bar it never takes
/// the keys: the text view gives it Up, Down, Return, Tab and Escape. The
/// rows come from `LinkCompletion`; this keeps where the typed text is,
/// and closes the list when the caret leaves it.
public struct CompletionBar: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case link, tag
    }

    public let kind: Kind
    /// Where the typed text starts: just after `[[`, or after the tag's `#`.
    public let start: Int
    /// The typed text, from `start` to the caret.
    public private(set) var range: NSRange
    public private(set) var rows: [LinkCompletion.Item] = []
    public private(set) var chosen = 0

    /// The list for the caret at [caret] of [text], or nil where it offers
    /// nothing: outside a link and a tag.
    public init?(_ text: NSString, caret: Int) {
        guard let (kind, range) = Self.place(in: text, caret: caret) else { return nil }
        self.kind = kind
        start = range.location
        self.range = range
    }

    /// What the caret at [caret] is in: a link's text after `[[`, else a
    /// tag after a `#` at the start of a word.
    public static func place(in text: NSString, caret: Int) -> (Kind, NSRange)? {
        if let link = LinkCompletion.query(in: text, at: caret) { return (.link, link.range) }
        if let tag = LinkCompletion.tagQuery(in: text, at: caret) { return (.tag, tag) }
        return nil
    }

    /// The list after the text or the caret changed, or nil when it closes:
    /// the caret left the typed text, or it is a link or a tag that starts
    /// somewhere else. The rows stay until `showing` gives new ones.
    public func following(_ text: NSString, caret: Int) -> CompletionBar? {
        guard let (kind, range) = Self.place(in: text, caret: caret), kind == self.kind, range.location == start else { return nil }
        var next = self
        next.range = range
        return next
    }

    /// The list with [rows]: the chosen row stays chosen when the rows are
    /// the same, and the first, the best, is chosen when they changed.
    public func showing(_ rows: [LinkCompletion.Item]) -> CompletionBar {
        var next = self
        next.rows = rows
        if rows.map(\.id) != self.rows.map(\.id) { next.chosen = 0 }
        return next
    }

    /// Down and Up choose the next row or the one before, and stop at the ends.
    public mutating func move(by rows: Int) {
        chosen = max(0, min(self.rows.count - 1, chosen + rows))
    }

    /// Chooses row [index], when there is one.
    public mutating func choose(_ index: Int) {
        if rows.indices.contains(index) { chosen = index }
    }

    /// The chosen row, or nil when there is none: Return and Tab are ordinary keys then.
    public var choice: LinkCompletion.Item? { rows.indices.contains(chosen) ? rows[chosen] : nil }
}
