/// Where a pane has been, as a browser keeps it: one line of stops with a
/// place on it. Back and Forward move the place; a visit cuts what was
/// ahead and adds a stop. Two equal stops are never side by side, and only
/// the newest `limit` stops are kept.
///
/// An entry is whatever the pane can show (a note, a page, the home page);
/// `==` says which entries are the same stop.
public struct NavigationHistory<Entry: Equatable>: Equatable {
    /// The stops kept; the oldest goes first.
    public static var limit: Int { 100 }

    /// Every stop, oldest first.
    public private(set) var entries: [Entry]
    /// The place of the stop on screen among [entries]; 0 with none.
    public private(set) var index: Int

    /// A history that starts at [start], or with no stop at all.
    public init(_ start: Entry? = nil) {
        entries = start.map { [$0] } ?? []
        index = 0
    }

    public var isEmpty: Bool { entries.isEmpty }
    /// The stop on screen.
    public var current: Entry? { entries.indices.contains(index) ? entries[index] : nil }
    public var canGoBack: Bool { index > 0 && !entries.isEmpty }
    public var canGoForward: Bool { index + 1 < entries.count }
    /// The stops Back leads to, the nearest first.
    public var backList: [Entry] { entries.isEmpty ? [] : Array(entries[..<index].reversed()) }
    /// The stops Forward leads to, the nearest first.
    public var forwardList: [Entry] { canGoForward ? Array(entries[(index + 1)...]) : [] }

    /// [entry] is on screen now. What Forward led to is gone, as in a
    /// browser. A visit of the stop already on screen only keeps the newer
    /// value of it (the same note at another heading).
    public mutating func visit(_ entry: Entry) {
        if current == entry {
            entries[index] = entry
            return
        }
        if !entries.isEmpty { entries.removeSubrange((index + 1)...) }
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        index = entries.count - 1
    }

    /// One stop back; nil, and nothing changed, at the first stop.
    @discardableResult public mutating func back() -> Entry? { jump(toBack: 0) }

    /// One stop forward; nil, and nothing changed, at the last stop.
    @discardableResult public mutating func forward() -> Entry? { jump(toForward: 0) }

    /// To the stop at [place] of `backList`; nil for a place that is not there.
    @discardableResult public mutating func jump(toBack place: Int) -> Entry? {
        guard place >= 0, place < index, !entries.isEmpty else { return nil }
        index -= place + 1
        return entries[index]
    }

    /// To the stop at [place] of `forwardList`; nil for a place that is not there.
    @discardableResult public mutating func jump(toForward place: Int) -> Entry? {
        guard place >= 0, index + place + 1 < entries.count else { return nil }
        index += place + 1
        return entries[index]
    }

    /// The stop on screen is [entry] from now on: the note there went, and
    /// the home page is in its place. With no stop, it is the first one.
    public mutating func replace(_ entry: Entry) {
        if entries.isEmpty { entries = [entry] } else { entries[index] = entry }
        settle { $0 }
    }

    /// Every stop as [change] has it: a note that moved keeps its place in
    /// the history under its new name.
    public mutating func rename(_ change: (Entry) -> Entry) {
        settle(change)
    }

    /// The stops [gone] names leave the history. When the stop on screen is
    /// one of them, the nearest stop before it is the place, else the first after.
    public mutating func remove(where gone: (Entry) -> Bool) {
        settle { gone($0) ? nil : $0 }
    }

    /// The oldest stop is forgotten when there is a later one: a tab made on
    /// a note never showed the home page it started with.
    public mutating func forgetFirst() {
        guard entries.count > 1 else { return }
        entries.removeFirst()
        index = max(index - 1, 0)
    }

    /// The entries as [change] gives them (nil: gone), with equal neighbours
    /// made one, and the place still on the stop it was on.
    private mutating func settle(_ change: (Entry) -> Entry?) {
        var out: [Entry] = []
        var place: Int?
        // The stop on screen went with nothing before it: the next one kept is the place.
        var lost = false
        for (old, entry) in entries.enumerated() {
            guard let next = change(entry) else {
                if old == index {
                    if out.isEmpty { lost = true } else { place = out.count - 1 }
                }
                continue
            }
            if out.last == next {
                if old == index { out[out.count - 1] = next }
            } else {
                out.append(next)
            }
            if old == index || lost {
                place = out.count - 1
                lost = false
            }
        }
        entries = out
        index = place ?? 0
    }
}

extension NavigationHistory: Sendable where Entry: Sendable {}
