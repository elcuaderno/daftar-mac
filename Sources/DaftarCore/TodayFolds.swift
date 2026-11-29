import Foundation

/// What the person opened or shut on the Today page against the rule: the
/// projects of a long group and a row's sub-tasks, and the rows whose whole
/// sentence was asked for. The folds are kept for the vault as app state;
/// the whole sentences only while the app runs. Nothing here is in a note.
public struct TodayFolds: Equatable, Sendable {
    /// The ids (`id(card:section:)`, `id(card:row:)`) that are the other way than the rule has them.
    public private(set) var flipped: Set<String> = []
    /// The tasks whose sentence is shown whole, by task id: not written.
    public private(set) var whole: Set<String> = []

    public init() {}

    /// More tasks than this and a group has headings; more than `shut` and they start folded.
    public static let headed = 6
    public static let shut = 20
    /// A row with no more sub-tasks than this shows them; with more they are one line until asked for.
    public static let subTasks = 3

    /// A project of a card. The same project is folded apart in each card it is in.
    public static func id(card: String, section: String) -> String { card + "\u{2}" + section }

    /// The sub-tasks of a row of a card.
    public static func id(card: String, row: String) -> String { card + "\u{2}sub\u{1}" + row }

    /// Whether a group of [count] tasks in [sections] projects has a heading for each.
    public static func isHeaded(count: Int, sections: Int) -> Bool { sections > 1 && count > headed }

    /// Whether a group's projects start folded: a group that [folds], with more than `shut` tasks.
    public static func startsShut(count: Int, folds: Bool) -> Bool { folds && count > shut }

    /// Whether [section] of [card] shows its rows. A group with no headings
    /// shows everything; one with headings shows a project unless the
    /// group starts folded, and a flip turns that around.
    public func isOpen(card: String, section: String, count: Int, sections: Int, folds: Bool = true) -> Bool {
        guard Self.isHeaded(count: count, sections: sections) else { return true }
        return Self.startsShut(count: count, folds: folds) == flipped.contains(Self.id(card: card, section: section))
    }

    /// Whether the [children] sub-tasks of [row] in [card] are shown.
    public func showsSubTasks(card: String, row: String, children: Int) -> Bool {
        (children <= Self.subTasks) != flipped.contains(Self.id(card: card, row: row))
    }

    public mutating func flip(_ id: String) {
        if flipped.contains(id) { flipped.remove(id) } else { flipped.insert(id) }
    }

    public func showsWhole(_ task: String) -> Bool { whole.contains(task) }

    public mutating func flipWhole(_ task: String) {
        if whole.contains(task) { whole.remove(task) } else { whole.insert(task) }
    }

    /// Without the ids that are not in [listed], the ids the page has now:
    /// a project whose tasks are all done leaves nothing in the file.
    public func pruned(to listed: Set<String>) -> TodayFolds {
        var out = self
        out.flipped.formIntersection(listed)
        return out
    }

    /// Every id the page could flip for [cards], each a card's title and its sections.
    public static func ids(_ cards: [(card: String, sections: [TaskLists.Section])]) -> Set<String> {
        var out = Set<String>()
        for (card, sections) in cards {
            for section in sections {
                out.insert(id(card: card, section: section.id))
                for row in section.rows where !row.children.isEmpty { out.insert(id(card: card, row: row.id)) }
            }
        }
        return out
    }

    private struct File: Codable {
        var flipped: [String]
    }

    /// The file's bytes: the flipped ids in order, so the same folds are the same file.
    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(File(flipped: flipped.sorted()))) ?? Data("{\"flipped\":[]}".utf8)
    }

    /// What a file holds; one that does not read is no folds, never an error.
    public init(data: Data) {
        if let file = try? JSONDecoder().decode(File.self, from: data) { flipped = Set(file.flipped) }
    }
}
