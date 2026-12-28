import Foundation

/// A tracker (`docs/specs/trackers.md` in daftar-linux): a log kept in a
/// note, one line for each day, whose line a `[trackers.<id>]` section of
/// the settings describes. The app asks for the value alone and writes the
/// line; the note is the only store.
///
/// ```toml
/// [trackers.weight]
/// note = "Diet/Weight.md"
/// heading = "Alex"
/// kind = "number"
/// unit = "Kg"
/// line = "- {date:D MMM YYYY}: {value} Kg"
/// days = ["wed"]
/// ```
public struct Tracker: Sendable, Equatable, Identifiable {
    /// The section every tracker is under, with its id after the dot.
    static let section = "trackers"

    /// The keys of a tracker. What each value must be is `read`'s to say:
    /// one that does not fit makes the section no tracker at all.
    static let keys: Set<String> = ["name", "note", "heading", "kind", "unit", "line", "options", "days", "order"]

    public enum Kind: String, Sendable {
        /// The day's line is there or not.
        case check
        case number
        case text
    }

    public var id: String
    public var name: String
    /// The note's path in the vault.
    public var note: String
    /// The heading the lines are under; nil for the whole note.
    public var heading: String?
    public var kind: Kind
    public var unit: String?
    /// The texts offered as chips.
    public var options: [String] = []
    /// The days of the week it is asked for, 0 for Monday; nil for every day.
    public var days: Set<Int>?
    public var order = 0
    let line: Template

    // MARK: The settings

    /// The trackers [settings] set, by their `order`, then as the files
    /// write them. [root] is the vault, whose `note` must stay in it.
    public static func all(_ settings: ResolvedSettings, root: URL? = nil) -> [Tracker] {
        var ids: [String] = []
        for key in settings.orderedKeys {
            if let (id, _) = split(key), !ids.contains(id) { ids.append(id) }
        }
        return ids.compactMap { read(settings, id: $0, root: root) }.enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element)
    }

    /// The tracker's id and the key's name in [key], `trackers.<id>.<name>`.
    static func split(_ key: String) -> (id: String, name: String)? { NotificationRule.split(key, section: section) }

    private static func read(_ settings: ResolvedSettings, id: String, root: URL?) -> Tracker? {
        // False once a key is there with a value of another type, or of more than one line.
        var fits = true
        func value(_ name: String) -> ConfigFile.Value? { settings["\(section).\(id).\(name)"] }
        func oneLine(_ text: String) -> Bool { !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
        func text(_ name: String) -> String? {
            guard let value = value(name) else { return nil }
            guard case .string(let text) = value, oneLine(text) else {
                fits = false
                return nil
            }
            return text.trimmingCharacters(in: .whitespaces).nilIfEmpty
        }
        func list(_ name: String) -> [String]? {
            guard let value = value(name) else { return nil }
            guard case .strings(let list) = value, list.allSatisfy(oneLine) else {
                fits = false
                return nil
            }
            return list
        }
        guard let note = text("note"), Vault.holds(note, in: root), let kind = text("kind").flatMap(Kind.init),
            let line = text("line").flatMap({ Template($0, kind: kind) })
        else { return nil }
        var tracker = Tracker(id: id, name: text("name") ?? id, note: note, heading: text("heading"), kind: kind, unit: text("unit"), line: line)
        tracker.options = (list("options") ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let words = list("days") {
            guard let days = NotificationRule.weekdays(words) else { return nil }
            tracker.days = days
        }
        switch value("order") {
        case nil: break
        case .int(let order): tracker.order = order
        default: return nil
        }
        return fits ? tracker : nil
    }

    /// Whether it is asked for on [day].
    public func isAsked(on day: Day) -> Bool { days?.contains(day.weekdayFromMonday) ?? true }

    // MARK: The line

    /// `line`: one `{date:…}` and, after it, one `{value}` for a tracker
    /// that has a value, with the text before, between and after them.
    struct Template: Sendable, Equatable {
        /// For a row, the places of the date's cell and the value's.
        struct Row: Sendable, Equatable {
            var date: Int
            var value: Int?
        }

        var before: String
        /// The text between the date and the value; for a check, all after the date.
        var between: String
        var after = ""
        /// A moment.js format of the date.
        var format: String
        var row: Row?

        init?(_ text: String, kind: Kind) {
            let dates = text.components(separatedBy: "{date:")
            guard dates.count == 2, !dates[0].contains("{value}"), let close = dates[1].firstIndex(of: "}"), close > dates[1].startIndex else {
                return nil
            }
            before = dates[0]
            format = String(dates[1][..<close])
            let rest = dates[1][dates[1].index(after: close)...].components(separatedBy: "{value}")
            between = rest[0]
            if kind == .check {
                guard rest.count == 1 else { return nil }
            } else {
                guard rest.count == 2, !between.allSatisfy(\.isWhitespace) else { return nil }
                after = rest[1]
            }
            guard text.hasPrefix("|") else { return }
            // The date and the value must each be a whole cell.
            let cells = Tracker.cells(text).map { text[$0] }
            guard let date = cells.firstIndex(of: "{date:\(format)}") else { return nil }
            let value = cells.firstIndex(of: "{value}")
            guard kind == .check || value != nil else { return nil }
            row = Row(date: date, value: value)
        }

        func written(_ day: Day, _ value: String) -> String {
            before + MomentFormat.format(format, day) + between + value + after
        }
    }

    /// Where the cells of a table's row are, each trimmed; a `\|` is a cell's own.
    static func cells(_ line: String) -> [Range<String.Index>] {
        var bars: [String.Index] = []
        var escaped = false
        for index in line.indices {
            if line[index] == "|", !escaped { bars.append(index) }
            escaped = line[index] == "\\" && !escaped
        }
        // The last cell may have no `|` after it.
        if let last = bars.last, !line[line.index(after: last)...].allSatisfy(\.isWhitespace) { bars.append(line.endIndex) }
        return zip(bars, bars.dropFirst()).map { trimmed(line.index(after: $0)..<$1, of: line) }
    }

    /// [range] of [text] without the spaces at its ends.
    private static func trimmed(_ range: Range<String.Index>, of text: String) -> Range<String.Index> {
        var start = range.lowerBound, end = range.upperBound
        while start < end, text[start].isWhitespace { start = text.index(after: start) }
        while end > start, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        return start..<end
    }

    // MARK: Reading

    /// What is logged on a day.
    public struct Entry: Sendable, Equatable {
        public var day: Day
        /// Empty for a check; a number has its digits as written, with a `.`.
        public var value: String
        public var number: Double? { Double(value) }

        public init(day: Day, value: String) {
            self.day = day
            self.value = value
        }
    }

    /// The entries of the [count] days that end on [last], the oldest first,
    /// in [text], the note's (nil when it is not there).
    public func entries(in text: String?, last: Day, count: Int) -> [Entry] {
        guard let text else { return [] }
        let lines = NoteLines(text)
        guard let range = section(of: lines) else { return [] }
        var found: [Day: String] = [:]
        for match in matches(lines, in: range, days: (0..<max(count, 0)).map { last.adding(days: -$0) }) {
            // The last line of the day wins.
            guard let value = entry(in: match.value, of: lines.line(match.line)) else { continue }
            found[match.day] = kind == .number ? value.replacingOccurrences(of: ",", with: ".") : String(value)
        }
        return found.map { Entry(day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }
    }

    /// The entry of [day] in [text]; nil when nothing is logged.
    public func entry(in text: String?, on day: Day) -> Entry? { entries(in: text, last: day, count: 1).first }

    /// The part of a day's value at [place] in [text] that is its entry:
    /// the first number for a number; nil when it says nothing.
    private func entry(in place: Range<String.Index>, of text: String) -> Substring? {
        switch kind {
        case .check: text[place].prefix(0)
        case .text: place.isEmpty ? nil : text[place]
        case .number: text[place].firstMatch(of: Self.number)?.0
        }
    }

    nonisolated(unsafe) private static let number = /[0-9]+(?:[.,][0-9]+)?/

    /// The lines of its section: under its heading, or the whole note; nil when the heading is not there.
    private func section(of lines: NoteLines) -> Range<Int>? {
        guard let heading else { return min(lines.start, lines.raw.count)..<lines.raw.count }
        guard let at = lines.headings.firstIndex(where: { $0.text.trimmingCharacters(in: .whitespaces) == heading }) else { return nil }
        return (lines.headings[at].line + 1)..<Sections.end(of: at, in: lines.headings, lineCount: lines.raw.count)
    }

    /// The lines that are one of [days]', in the note's order, and where in
    /// the line the value is, which is empty when it has none.
    private func matches(_ lines: NoteLines, in range: Range<Int>, days: [Day]) -> [(day: Day, line: Int, value: Range<String.Index>)] {
        // The days by how they are written, so a line is read once and not once for each day.
        let written = Dictionary(grouping: days) { MomentFormat.format(line.format, $0) }
        let lengths = Set(written.keys.map(\.count))
        let before = String(line.before.drop(while: \.isWhitespace))
        var found: [(day: Day, line: Int, value: Range<String.Index>)] = []
        for index in range where !lines.fenced.contains(index) {
            let text = lines.line(index)
            if let cells = line.row {
                guard Self.isRow(text) else { continue }
                let row = Self.cells(text)
                guard row.indices.contains(cells.date), let days = written[String(text[row[cells.date]])] else { continue }
                let value = cells.value.flatMap { row.indices.contains($0) ? row[$0] : nil } ?? text.endIndex..<text.endIndex
                found += days.map { ($0, index, value) }
                continue
            }
            let whole = Self.trimmed(text.startIndex..<text.endIndex, of: text)
            guard text[whole].hasPrefix(before) else { continue }
            let date = text.index(whole.lowerBound, offsetBy: before.count)
            for length in lengths {
                guard let end = text.index(date, offsetBy: length, limitedBy: whole.upperBound), let days = written[String(text[date..<end])],
                    let value = value(after: end..<whole.upperBound, of: text)
                else { continue }
                found += days.map { ($0, index, value) }
            }
        }
        return found
    }

    private static func isRow(_ line: String) -> Bool { line.first { !$0.isWhitespace } == "|" }

    /// Where the value is in [rest], what follows the date in a line [text];
    /// nil when the line does not go on as the template does.
    private func value(after rest: Range<String.Index>, of text: String) -> Range<String.Index>? {
        let between = String(line.between.reversed().drop(while: \.isWhitespace).reversed())
        guard text[rest].hasPrefix(between) else { return nil }
        let value = text.index(rest.lowerBound, offsetBy: between.count)..<rest.upperBound
        if kind == .check {
            let next = text[value].first
            return next.map { $0.isLetter || $0.isNumber } == true ? nil : value
        }
        let place = Self.trimmed(value, of: text), after = line.after.trimmingCharacters(in: .whitespaces)
        guard !after.isEmpty, text[place].hasSuffix(after) else { return place }
        return Self.trimmed(place.lowerBound..<text.index(place.upperBound, offsetBy: -after.count), of: text)
    }

    // MARK: Writing

    /// Why a day was not logged, as the notice says it.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case noNote(String)
        case noHeading(String, note: String)
        case noTable(String)
        /// The line would be code, which nothing reads: a code block above it is not closed.
        case inCode(String)
        case notANumber(String)
        case notAText

        public var description: String {
            switch self {
            case .noNote(let note): "No note \(note)"
            case .noHeading(let heading, let note): "No heading \(heading) in \(note)"
            case .noTable(let place): "No table under \(place)"
            case .inCode(let note): "A code block in \(note) is not closed"
            case .notANumber(let text): "“\(text)” is not a number of 0 or more"
            case .notAText: "The value is empty, or does not fit on the line"
            }
        }
    }

    /// [typed] as the line takes it: trimmed, a number in the digits 0 to 9 with a `.`.
    public func checked(_ typed: String) throws -> String {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .check: return ""
        case .number:
            let number = String(text.map(Self.ascii))
            guard number.wholeMatch(of: Self.typed) != nil else { throw Refusal.notANumber(text) }
            return number
        case .text:
            guard !text.isEmpty, !text.contains(where: \.isNewline), !(line.row != nil && text.contains("|")) else { throw Refusal.notAText }
            return text
        }
    }

    nonisolated(unsafe) private static let typed = /[0-9]+(?:\.[0-9]+)?/

    /// A Persian or Arabic digit or decimal mark, or a comma, as the ASCII one.
    private static func ascii(_ character: Character) -> Character {
        if character == "," || character == "٫" { return "." }
        guard let value = character.unicodeScalars.first?.value, (0x0660...0x0669).contains(value) || (0x06F0...0x06F9).contains(value),
            let digit = character.wholeNumberValue
        else { return character }
        return Character(String(digit))
    }

    /// [text], the note's (nil when it is not there), with [typed] logged on
    /// [day]: in a line of its own, or in place of the value of the line the
    /// day has. The text as it is when the day says that already.
    public func logging(_ typed: String, on day: Day, in text: String?) throws -> String {
        let value = try checked(typed)
        guard let text else { throw Refusal.noNote(note) }
        var lines = NoteLines(text)
        guard let range = section(of: lines) else { throw Refusal.noHeading(heading ?? "", note: note) }
        let own = matches(lines, in: range, days: [day])
        // The line the day's entry is read from, else the last one with none.
        if let match = own.last(where: { entry(in: $0.value, of: lines.line($0.line)) != nil }) ?? own.last {
            guard kind != .check else { return text }
            lines.replace(match.line, with: replacing(match.value, of: lines.line(match.line), with: value, on: day))
            return lines.text
        }
        let new = line.written(day, value)
        if line.row != nil {
            guard let row = range.last(where: { !lines.fenced.contains($0) && Self.isRow(lines.raw[$0]) }) else {
                throw Refusal.noTable(heading ?? Vault.title(of: note))
            }
            lines.insert(new, after: row)
        } else if let item = range.last(where: lines.isItem) {
            lines.insert(new, after: lines.endOfItem(item, before: range.upperBound))
        } else {
            lines.append(new, endOf: range)
        }
        let logged = lines.text
        // A day that is not read back would be written again at the next log.
        guard entry(in: logged, on: day) != nil else { throw Refusal.inCode(note) }
        return logged
    }

    /// [text], a day's line, with [value] in place of the one at [place]:
    /// for a number the digits alone, so what is written beside them stays.
    private func replacing(_ place: Range<String.Index>, of text: String, with value: String, on day: Day) -> String {
        let entry = entry(in: place, of: text)
        let place = entry.map { $0.startIndex..<$0.endIndex } ?? place
        if !place.isEmpty { return text.replacingCharacters(in: place, with: value) }
        // A line of the day with no value: an empty cell gets it, any other line is written as the template has it.
        if let row = line.row {
            let start = String(text[..<place.lowerBound].reversed().drop(while: \.isWhitespace).reversed())
            // A row cut short of the value's cell gets the cells up to it.
            let missing = max(0, (row.value ?? 0) - Self.cells(text).count)
            guard place.lowerBound == text.endIndex else { return "\(start) \(value) \(text[place.lowerBound...])" }
            return start + (start.hasSuffix("|") ? "" : " |") + String(repeating: "  |", count: missing) + " \(value) |"
        }
        return text.prefix(while: \.isWhitespace) + line.written(day, value)
    }

    // MARK: What it says

    /// How many days the page reads: a number's line of 90 days, and a grid's five weeks in them.
    public static let pageDays = 90

    /// How many days back `words` may look: seven asked for, one day a week at the least.
    public static let wordsReach = 49

    /// `4 of the last 7 days`: how many of the last seven days up to
    /// [today] that it is asked for have one of [entries].
    public func words(_ entries: [Entry], today: Day) -> String {
        let logged = Set(entries.map(\.day))
        let asked = (0..<Self.wordsReach).lazy.map { today.adding(days: -$0) }.filter(isAsked).prefix(7)
        return "\(asked.filter(logged.contains).count) of the last 7 days" + (days == nil ? "" : " it is asked for")
    }

    /// A value with its unit: `80.8 Kg`.
    public func shown(_ value: String) -> String { unit.map { "\(value) \($0)" } ?? value }

    /// The change from the first of [entries] to the last, signed: `-1.7 Kg`; nil with fewer than two.
    public func change(_ entries: [Entry]) -> String? {
        let numbers = entries.compactMap(\.number)
        guard numbers.count > 1, let first = numbers.first, let last = numbers.last else { return nil }
        let hundredths = Int(((last - first) * 100).rounded())
        var digits = String(format: "%d.%02d", abs(hundredths) / 100, abs(hundredths) % 100)
        while digits.last == "0" { digits.removeLast() }
        if digits.last == "." { digits.removeLast() }
        return shown((hundredths > 0 ? "+" : hundredths < 0 ? "-" : "") + digits)
    }

    /// The five weeks that end with the week of [today], Monday first: the page's grid.
    public static func weeks(_ today: Day) -> [[Day]] {
        let monday = today.adding(days: -today.weekdayFromMonday - 7 * 4)
        return (0..<5).map { week in (0..<7).map { monday.adding(days: week * 7 + $0) } }
    }
}
