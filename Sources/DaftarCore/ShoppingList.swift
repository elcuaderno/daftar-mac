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

    /// What two texts are compared by, as the note reads them: without case
    /// and marks of emphasis, with the Arabic letters of a keyboard as the
    /// Persian ones, a zero-width non-joiner as a space and runs of white
    /// space as one, and without the one part in round brackets a text ends
    /// with, unless it is nothing else.
    public static func key(_ text: String) -> String {
        let folded = spaced(String(String.UnicodeScalarView(TaskText.plain(text).unicodeScalars.map { $0 == "\u{200C}" ? " " : $0 }))).lowercased()
            .replacingOccurrences(of: "ي", with: "ی").replacingOccurrences(of: "ك", with: "ک")
        let bare = folded.replacing(brackets, with: "")
        return bare.isEmpty ? folded : bare
    }

    nonisolated(unsafe) private static let brackets = /[ ]*\([^()]*\)$/

    /// [key] of an item that is not in the note yet, read as the note would read it.
    private static func keyOf(_ item: String) -> String { key(TaskLine.fields("- [ ] " + spaced(item))?.text ?? "") }

    static func spaced(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    // MARK: Sections

    /// A heading's text as the outline shows it, on one line.
    public static func name(ofHeading text: String) -> String { spaced(TaskText.plain(text)) }

    /// The sections of [note] an item may go in: its headings, each text
    /// once, in the note's order, without a first-level heading that has no
    /// task of its own, which is the note's title.
    public static func sections(_ note: String) -> [String] {
        let headings = Sections.headings(in: note)
        let held = Set(NoteParser.parse(note).tasks.compactMap { over($0, headings)?.line })
        var names: [String] = []
        for heading in headings where heading.level > 1 || held.contains(heading.line) {
            let name = name(ofHeading: heading.text)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// The section chosen at first: that of the item to buy created last,
    /// the last of them in the note when days are equal, one with no created
    /// day before any other. Nil with nothing to buy, and when that item is
    /// above every heading.
    public static func offered(_ note: String, statuses: TaskStatuses = .current) -> String? {
        let open = NoteParser.parse(note).tasks.filter { $0.isOpen(in: statuses) }
        guard let first = open.first else { return nil }
        let last = open.dropFirst().reduce(first) { ($1.created ?? "") >= ($0.created ?? "") ? $1 : $0 }
        guard let heading = over(last, Sections.headings(in: note)) else { return nil }
        let name = name(ofHeading: heading.text)
        return name.isEmpty ? nil : name
    }

    /// The heading [task] is under.
    private static func over(_ task: ParsedTask, _ headings: [Heading]) -> Heading? { headings.last { $0.line < task.line } }

    /// A section a person chose: how its heading is [written] when it is made, and the [name] it is found by.
    private struct Shop {
        var written: String
        var name: String
    }

    /// [section] as one of [headings], or as the heading to make: one line,
    /// without the `#`s a person typed in front. Nil when it says nothing.
    private static func shop(_ section: String?, _ headings: [Heading]) -> Shop? {
        guard let said = section.map(spaced) else { return nil }
        /// The name a heading made of [written] is read back with.
        func read(_ written: String) -> Shop? {
            // Not called `name`: Xcode 26's compiler reads the function in the closure as the constant.
            let title = NoteParser.heading("## " + written).map { name(ofHeading: $0.text) } ?? ""
            return title.isEmpty ? nil : Shop(written: written, name: title)
        }
        if let chosen = read(said), headings.contains(where: { name(ofHeading: $0.text) == chosen.name }) { return chosen }
        return read(spaced(String(said.drop { $0 == "#" })))
    }

    /// [section] as its heading is read, or nil when it says nothing: what a new one typed by a person is called.
    public static func section(typed section: String) -> String? { shop(section, [])?.name }

    // MARK: Adding

    /// What adding some items to a section finds.
    public struct Look: Sendable, Equatable {
        public struct Found: Sendable, Equatable {
            /// The item as it was given, and as the note has it.
            public var item: String
            public var text: String
            /// Its heading's text, empty above every heading.
            public var section: String

            public init(item: String, text: String, section: String) {
                (self.item, self.text, self.section) = (item, text, section)
            }
        }

        /// Not to buy yet.
        public var new: [String] = []
        /// To buy in the section already, or anywhere when none is chosen.
        public var here: [Found] = []
        /// To buy under another heading.
        public var elsewhere: [Found] = []
    }

    /// What [adding] would find of [items] in [note], with [section] chosen or none.
    public static func look(_ items: [String], in note: String, section: String?, statuses: TaskStatuses = .current) -> Look {
        let headings = Sections.headings(in: note), shop = shop(section, headings)
        let open = NoteParser.parse(note).tasks.filter { $0.isOpen(in: statuses) }.map { (key: key($0.text), task: $0) }
        var look = Look()
        for (key, item) in said(items) {
            let found = open.filter { $0.key == key }.map {
                Look.Found(item: item, text: $0.task.text, section: over($0.task, headings).map { name(ofHeading: $0.text) } ?? "")
            }
            if let first = found.first {
                if let there = shop.map({ shop in found.first { $0.section == shop.name } }) ?? first {
                    look.here.append(there)
                } else {
                    look.elsewhere.append(first)
                }
            } else {
                look.new.append(item)
            }
        }
        return look
    }

    /// [items] by the key each is compared by, each once, on one line each: blank ones left out.
    private static func said(_ items: [String]) -> [(key: String, item: String)] {
        var seen = Set<String>()
        return items.map { (keyOf($0), spaced($0)) }.filter { !$0.0.isEmpty && seen.insert($0.0).inserted }
    }

    /// What adding items did.
    public enum Added: Sendable, Equatable {
        /// The note's new text.
        case written(String)
        /// Every one is to buy already, the first as this text.
        case there(String)
        /// It would be code, which is no task: a code block above it is not closed.
        case inCode
        /// Nothing was typed.
        case empty
    }

    /// [note] (nil when it is not there) with [items] to buy, each with its
    /// created day [today] and no other day, in the order given: after the
    /// last task, with its lines, of [section], or with none chosen of the
    /// first heading that has tasks, else at the note's end. One that is to
    /// buy already is passed over, or with [move] brought to the section
    /// from another heading.
    public static func adding(_ items: [String], to note: String?, section: String? = nil, move: Bool = false, today: Day,
                              statuses: TaskStatuses = .current) -> Added {
        let note = note ?? "", items = said(items)
        guard !items.isEmpty else { return .empty }
        let shop = shop(section, Sections.headings(in: note))
        let open = NoteParser.parse(note).tasks.filter { $0.isOpen(in: statuses) }
        let wanted = Set(open.map { key($0.text) })
        var text = note, new: [String] = []
        func write() -> Bool {
            guard !new.isEmpty else { return true }
            let count = NoteParser.parse(text).tasks.count
            text = inserting(new, in: text, shop: shop, statuses: statuses)
            defer { new = [] }
            return NoteParser.parse(text).tasks.count == count + new.count
        }
        for (key, item) in items {
            if !wanted.contains(key) {
                var fields = TaskFields.new(today: today)
                fields.text = item
                if let line = TaskLine.written(fields) { new.append(line) }
            } else if move, let shop {
                // What was given before it goes before it.
                guard write(), let brought = bringing(key, in: text, to: shop, statuses: statuses) else { return .inCode }
                text = brought
            }
        }
        guard write() else { return .inCode }
        if text != note { return .written(text) }
        return .there(open.first { key($0.text) == items[0].key }?.text ?? items[0].item)
    }

    // MARK: Moving

    /// What moving an item did.
    public enum Moved: Sendable, Equatable {
        case written(String)
        /// It is in that section.
        case there
        /// It is not in the note any more, or not to buy.
        case gone
        case inCode
    }

    /// [note] with the open item on [line], reading [item], at the end of
    /// [section] with its indented lines, every byte of its text and its days
    /// as they were; one that was under another item loses its own
    /// indentation, and its lines as much. The heading it leaves stays.
    public static func moving(_ item: String, line: Int, in note: String, to section: String, statuses: TaskStatuses = .current) -> Moved {
        let lines = NoteLines(note)
        let named = NoteParser.parse(note).tasks.filter { $0.isOpen(in: statuses) && canLift($0, lines) && $0.text == item }
        guard let task = named.first(where: { $0.line == line }) ?? named.first else { return .gone }
        guard let shop = shop(section, lines.headings) else { return .there }
        if over(task, lines.headings).map({ name(ofHeading: $0.text) }) == shop.name { return .there }
        return lifting(task, in: note, to: shop, statuses: statuses).map(Moved.written) ?? .inCode
    }

    /// [text] with what is to buy as [key] in [shop]: as it is when it is
    /// there, or stands where it cannot be taken from. Nil when it would be code.
    private static func bringing(_ key: String, in text: String, to shop: Shop, statuses: TaskStatuses) -> String? {
        let lines = NoteLines(text)
        let named = NoteParser.parse(text).tasks.filter { $0.isOpen(in: statuses) && Self.key($0.text) == key }
        if named.contains(where: { over($0, lines.headings).map { name(ofHeading: $0.text) } == shop.name }) { return text }
        guard let task = named.first(where: { canLift($0, lines) }) else { return text }
        return lifting(task, in: text, to: shop, statuses: statuses)
    }

    /// Whether [task] is a line of its own: one in a quote is part of the quote.
    private static func canLift(_ task: ParsedTask, _ lines: NoteLines) -> Bool {
        lines.line(task.line).first { !$0.isWhitespace } != ">"
    }

    /// [text] with [task] and its lines taken out and written again in [shop]; nil when they would be code.
    private static func lifting(_ task: ParsedTask, in text: String, to shop: Shop, statuses: TaskStatuses) -> String? {
        var lines = NoteLines(text)
        let indent = lines.line(task.line).prefix(while: \.isWhitespace).count
        let next = lines.headings.first { $0.line > task.line }?.line ?? lines.raw.count
        let own = task.line...lines.endOfItem(task.line, before: next, indent: indent)
        let block = own.map { at in
            let line = lines.line(at)
            return String(line.dropFirst(min(indent, line.prefix(while: \.isWhitespace).count)))
        }
        lines.remove(own)
        var moved = NoteLines(inserting(block, in: lines.text, shop: shop, statuses: statuses))
        moved.endOnce()
        let written = moved.text
        return NoteParser.parse(written).tasks.count == NoteParser.parse(text).tasks.count ? written : nil
    }

    /// [text] with the lines [block] after the last task, with its lines, of
    /// [shop]'s section: the first of its name with something to buy, else
    /// the last of them. With no task in it they go after its last line, a
    /// blank line on each side, and with no such heading under one made at
    /// the note's end. With no [shop] the section is that of the note's
    /// first task, and the note's end when it has none.
    private static func inserting(_ block: [String], in text: String, shop: Shop?, statuses: TaskStatuses) -> String {
        var lines = NoteLines(text)
        let tasks = NoteParser.parse(text).tasks, headings = lines.headings, whole = lines.start..<lines.raw.count
        /// The section's own lines, and the heading's.
        var place: Range<Int>?
        if let shop {
            let named = headings.filter { name(ofHeading: $0.text) == shop.name }
            let open = Set(tasks.filter { $0.isOpen(in: statuses) }.compactMap { over($0, headings)?.line })
            guard let heading = named.first(where: { open.contains($0.line) }) ?? named.last else {
                lines.append(["## " + shop.written, ""] + block, endOf: whole)
                return lines.text
            }
            place = heading.line..<(headings.first { $0.line > heading.line }?.line ?? whole.upperBound)
        } else if let first = tasks.first {
            place = (over(first, headings)?.line ?? 0)..<(headings.first { $0.line > first.line }?.line ?? whole.upperBound)
        }
        if let place, let last = tasks.last(where: { place.contains($0.line) }) {
            lines.insert(block, after: lines.endOfItem(last.line, before: place.upperBound))
            lines.closeLastLine()
        } else {
            lines.append(block, endOf: place ?? whole)
        }
        return lines.text
    }
}
