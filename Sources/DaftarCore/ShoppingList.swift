import Foundation

/// The shopping list (`docs/specs/shopping-list.md` in daftar-linux): one
/// note, named by `shopping.note`, shown as what is to buy and what was
/// bought before. Its items are tasks with no day.
public enum ShoppingList {
    /// The items to buy under one heading, which is empty when the note has
    /// only one with something to buy.
    public struct Section: Sendable, Equatable {
        public var title: String
        public var items: [ParsedTask]
    }

    /// The most of Bought before that are shown.
    static let mostBefore = 20

    /// `shopping.note` of [settings], with its `.md`; nil for none.
    public static func note(_ settings: ResolvedSettings) -> String? {
        guard let name = settings.string("shopping.note")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        return Vault.isNote(name) ? name : name + ".md"
    }

    /// The open ones of [tasks], a note's in its order, under their headings,
    /// and the closed ones [kept] names: ticked while the page is open.
    public static func toBuy(_ tasks: [ParsedTask], statuses: TaskStatuses = .current, kept: (ParsedTask) -> Bool = { _ in false }) -> [Section] {
        var sections: [Section] = []
        for task in tasks where task.isOpen(in: statuses) || kept(task) {
            if sections.last?.title == task.section {
                sections[sections.count - 1].items.append(task)
            } else {
                sections.append(Section(title: task.section, items: [task]))
            }
        }
        if sections.count == 1 { sections[0].title = "" }
        return sections
    }

    /// The texts of the done ones of [tasks] that are not to buy now: the
    /// most often bought first, then the last bought, then the text.
    public static func boughtBefore(_ tasks: [ParsedTask], statuses: TaskStatuses = .current) -> [String] {
        let wanted = Set(tasks.filter { $0.isOpen(in: statuses) }.map { key($0.text) })
        var found: [String: (text: String, times: Int, last: String)] = [:]
        for task in tasks where statuses.type(task.status) == .done && !task.text.isEmpty {
            let key = key(task.text), day = task.done ?? ""
            guard !wanted.contains(key) else { continue }
            // It is called what it was called the last time.
            let known = found[key]
            found[key] = (known.map { $0.last > day ? $0.text : task.text } ?? task.text, (known?.times ?? 0) + 1, max(known?.last ?? "", day))
        }
        return found.values
            .sorted { a, b in
                if a.times != b.times { return a.times > b.times }
                if a.last != b.last { return a.last > b.last }
                return a.text < b.text
            }
            .prefix(mostBefore).map(\.text)
    }

    /// What two texts are compared by: without case, and with the Arabic
    /// letters of a keyboard as the Persian ones.
    public static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "ي", with: "ی").replacingOccurrences(of: "ك", with: "ک")
    }

    /// What adding an item did.
    public enum Added: Sendable, Equatable {
        /// The note's new text.
        case written(String)
        /// It is to buy already, as this text.
        case there(String)
        /// It would be code, which is no task: a code block above it is not closed.
        case inCode
        /// Nothing was typed.
        case empty
    }

    /// [note] (nil when it is not there) with [text] to buy: after the last
    /// task of the first heading that has tasks, else at the note's end.
    public static func adding(_ text: String, to note: String?, today: Day, statuses: TaskStatuses = .current) -> Added {
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var fields = TaskFields.new(today: today)
        fields.text = text
        guard let line = TaskLine.written(fields) else { return .empty }
        let note = note ?? "", tasks = NoteParser.parse(note).tasks
        if let there = tasks.first(where: { $0.isOpen(in: statuses) && key($0.text) == key(text) }) { return .there(there.text) }
        var lines = NoteLines(note)
        if let first = tasks.first {
            let end = lines.headings.first { $0.line > first.line }?.line ?? lines.raw.count
            let last = tasks.last { $0.line < end } ?? first
            lines.insert(line, after: lines.endOfItem(last.line, before: end))
        } else {
            lines.append(line, endOf: lines.start..<lines.raw.count)
        }
        let added = lines.text
        return NoteParser.parse(added).tasks.count > tasks.count ? .written(added) : .inCode
    }
}
