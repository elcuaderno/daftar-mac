import Foundation

/// The Tasks plugin's trailing emoji, pulled off a task line.
public enum TaskMetadata {
    public static let symbols: [String: String] = [
        "✅": "done", "➕": "created", "⏳": "scheduled", "❌": "cancelled", "📅": "due",
        "🔁": "recurring", "⛔": "blocked", "🛫": "start", "🆔": "id",
        "🔺": "priority", "⏫": "priority", "🔼": "priority", "🔽": "priority", "⏬": "priority",
        "🏁": "onCompletion",
    ]

    public struct Meta: Sendable, Equatable, Hashable {
        public var emoji: String
        public var value: String
    }

    nonisolated(unsafe) private static let value = /^[0-9A-Za-z_\/,:. -]{0,32}$/
    /// A `⛔` list may name many tasks, but only IDs (`docs/specs/work-items.md`,
    /// 3.3): separated by commas, with spaces around them and empty
    /// entries, so a sentence after a `⛔` stays the task's text. Split and
    /// not matched: a pattern for it takes exponential time on many commas.
    private static func isIDList(_ value: String) -> Bool {
        value.utf8.count <= longest && value.split(separator: ",").allSatisfy { entry in
            let id = entry.trimmingCharacters(in: .whitespaces)
            return id.isEmpty || TaskIds.isID(id)
        }
    }
    /// The longest `⛔` list, and the longest `🆔` that is an ID.
    private static let longest = 512
    nonisolated(unsafe) private static let dateValue = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/
    nonisolated(unsafe) private static let trailingTags = /(.*?)((?:\s*#[\p{L}\p{N}_\/-]+)+)/
    private static let dated: Set<String> = ["done", "created", "scheduled", "cancelled", "due", "start"]

    /// Whether [value] can follow [symbol]: nothing after a priority, only
    /// a date after a date, a rule or an id after the rest.
    private static func takes(_ symbol: String, _ value: String) -> Bool {
        if value.isEmpty { return true }
        let kind = symbols[symbol] ?? ""
        if kind == "priority" { return false }
        if dated.contains(kind) { return value.wholeMatch(of: Self.dateValue) != nil }
        if kind == "blocked" { return isIDList(value) }
        // A drawn ID grows with a long `prefix` and after many draws: one
        // past 32 characters must still read back as the task's ID.
        if kind == "id", value.utf8.count <= Self.longest, TaskIds.isID(value) { return true }
        return value.wholeMatch(of: Self.value) != nil
    }

    /// The sentence and its metadata, in the order written. From the right:
    /// the metadata is always a suffix, and an emoji with prose after it is
    /// part of the sentence, as is a second field of a kind already found.
    public static func split(_ line: String) -> (text: String, meta: [Meta]) {
        let read = fields(line)
        return (read.text, read.meta)
    }

    /// [split], and where each field starts in [line]: the UTF-8 offset of
    /// its symbol, for an edit that takes one field out and leaves the
    /// rest of the line as it is written.
    static func fields(_ line: String) -> (text: String, meta: [Meta], starts: [Int]) {
        var remaining = line
        var found: [Meta] = []
        var starts: [Int] = []
        // Tags after the signifiers (`📅 2026-10-20 ⏫ #kit`) stay part of
        // the text, as the Tasks plugin keeps them.
        var tags: [String] = []
        var kinds = Set<String>()
        // Each symbol is one scalar: only those in the line are looked for,
        // not all fifteen at each step.
        let scalars = Set(line.unicodeScalars)
        let present = symbols.keys.filter { scalars.contains($0.unicodeScalars.first!) }
        while true {
            var last: (String, Range<String.Index>)?
            for symbol in present {
                // Literal: a symbol with a variation selector after it (`⏳\u{FE0F}`) is one
                // character, which a search by characters does not find the symbol in.
                if let range = remaining.range(of: symbol, options: [.backwards, .literal]),
                    last == nil || range.lowerBound > last!.1.lowerBound
                {
                    last = (symbol, range)
                }
            }
            guard let (symbol, range) = last, !kinds.contains(symbols[symbol]!) else { break }
            var value = remaining[range.upperBound...].trimmingCharacters(in: .whitespaces)
            // The selector that asks for the emoji's coloured form says nothing: the plugin reads past it.
            if value.unicodeScalars.first == "\u{FE0F}" {
                value = String(String.UnicodeScalarView(value.unicodeScalars.dropFirst())).trimmingCharacters(in: .whitespaces)
            }
            if !takes(symbol, value) {
                guard let match = value.wholeMatch(of: trailingTags),
                    takes(symbol, String(match.1))
                else { break }
                tags.insert(String(match.2).trimmingCharacters(in: .whitespaces), at: 0)
                value = String(match.1)
            }
            found.append(Meta(emoji: symbol, value: value))
            starts.append(remaining.utf8.distance(from: remaining.startIndex, to: range.lowerBound))
            kinds.insert(symbols[symbol]!)
            remaining = String(remaining[..<range.lowerBound])
            while remaining.last?.isWhitespace ?? false { remaining.removeLast() }
        }
        // No space before the tags of a task that is only its tags: its text reads back the same.
        if !tags.isEmpty { remaining += (remaining.isEmpty ? "" : " ") + tags.joined(separator: " ") }
        return (remaining, found.reversed(), starts.reversed())
    }

    /// [line] without the fields of [emoji] that hold a date, and without
    /// the spaces before each: only the fields, the trailing ones `split`
    /// reads. The same emoji and date in the sentence is the sentence's.
    static func removing(_ emoji: Set<String>, from line: String) -> String {
        let read = fields(line)
        var bytes = Array(line.utf8)
        for (meta, start) in zip(read.meta, read.starts).reversed() where emoji.contains(meta.emoji) && !meta.value.isEmpty {
            var end = start + meta.emoji.utf8.count
            // The variation selector, then the spaces, then the date as it was read.
            if bytes[end...].starts(with: [0xEF, 0xB8, 0x8F]) { end += 3 }
            while end < bytes.count, bytes[end] == 0x20 || bytes[end] == 0x09 { end += 1 }
            guard bytes[end...].starts(with: meta.value.utf8) else { continue }
            end += meta.value.utf8.count
            var from = start
            while from > 0, bytes[from - 1] == 0x20 || bytes[from - 1] == 0x09 { from -= 1 }
            bytes.removeSubrange(from..<end)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// [line] with the date of its [emoji] field set to [date], every other
    /// byte as it is; nil when it has no such field with a date.
    static func setting(_ emoji: String, to date: String, in line: String) -> String? {
        let read = fields(line)
        guard let at = read.meta.firstIndex(where: { $0.emoji == emoji }), !read.meta[at].value.isEmpty else { return nil }
        let start = line.utf8.index(line.startIndex, offsetBy: read.starts[at])
        guard let value = line.range(of: read.meta[at].value, options: .literal, range: start..<line.endIndex) else { return nil }
        return line.replacingCharacters(in: value, with: date)
    }

    /// [line] with [priority] in the place of the one it has, before its
    /// first field when it has none; nil takes the one it has away, with
    /// the spaces before it.
    static func settingPriority(_ priority: String?, in line: String) -> String {
        let read = fields(line)
        guard let at = read.meta.firstIndex(where: { symbols[$0.emoji] == "priority" }) else {
            guard let priority else { return line }
            guard let first = read.starts.first else { return line + " " + priority }
            let place = line.utf8.index(line.startIndex, offsetBy: first)
            return line[..<place] + priority + " " + line[place...]
        }
        var start = line.utf8.index(line.startIndex, offsetBy: read.starts[at])
        let end = line.utf8.index(start, offsetBy: read.meta[at].emoji.utf8.count)
        if let priority { return line.replacingCharacters(in: start..<end, with: priority) }
        while start > line.startIndex, line[line.index(before: start)].isWhitespace { start = line.index(before: start) }
        return line.replacingCharacters(in: start..<end, with: "")
    }
}

/// A task's inline fields, Dataview's `[key:: value]` in its description,
/// after the text and before the Tasks plugin's signifiers, which the plugin
/// keeps as part of the description: `reason` (why it is in its status,
/// cancelled or waiting), `waiting` (who owes the next step) and `epic` (the
/// epic it is put in). The rules are Daftar's on Linux and Android
/// (`docs/specs/task-reasons-and-statuses.md`, `docs/specs/work-items.md`).
public struct InlineFields: Sendable, Hashable {
    public var reason: String?
    public var waiting: String?
    public var epic: String?

    public init(reason: String? = nil, waiting: String? = nil, epic: String? = nil) {
        self.reason = reason
        self.waiting = waiting
        self.epic = epic
    }

    /// The keys, in the order the fields are written.
    public static let keys = ["reason", "waiting", "epic"]

    /// The first field of each of [keys] in [description], in the text's
    /// order: its key, where it is, and its value, nil when empty. The key
    /// comes straight after the bracket, in any case, then `::`, and the
    /// value ends at the `]` that closes the field, so `[[links]]` in it
    /// stay whole. A later field with a key already found is text, and so
    /// is a field that never closes; [every] finds those later fields too,
    /// for a write that takes a key's fields out.
    static func find(_ description: String, keys: [String] = keys, every: Bool = false)
        -> [(key: String, range: Range<String.Index>, value: String?)] {
        guard description.hasMark("::") else { return [] }
        var found: [(key: String, range: Range<String.Index>, value: String?)] = []
        var from = description.startIndex
        while let open = description[from...].firstIndex(of: "[") {
            let after = description.index(after: open)
            from = after
            guard let (key, valueStart) = Self.key(in: description, at: after, keys: keys) else { continue }
            var depth = 1
            var at = valueStart
            while at < description.endIndex {
                let character = description[at]
                if character == "[" { depth += 1 }
                if character == "]" {
                    depth -= 1
                    if depth == 0 { break }
                }
                at = description.index(after: at)
            }
            guard at < description.endIndex else { continue }
            from = description.index(after: at)
            guard every || !found.contains(where: { $0.key == key }) else { continue }
            let value = description[valueStart..<at].trimmingCharacters(in: .whitespaces)
            found.append((key, open..<from, value.isEmpty ? nil : value))
        }
        return found
    }

    /// The key of [keys] at [at] in [text], in any case, and where its
    /// value starts: after the spaces and the `::` that follow it.
    private static func key(in text: String, at: String.Index, keys: [String]) -> (String, String.Index)? {
        for key in keys {
            var index = at
            var matched = true
            for letter in key {
                guard index < text.endIndex, text[index].lowercased() == String(letter) else {
                    matched = false
                    break
                }
                index = text.index(after: index)
            }
            guard matched else { continue }
            while index < text.endIndex, text[index] == " " || text[index] == "\t" { index = text.index(after: index) }
            guard text[index...].hasPrefix("::") else { continue }
            return (key, text.index(index, offsetBy: 2))
        }
        return nil
    }

    /// [description] as the apps show it, without its fields (the spaces
    /// around each folded into one), and the fields.
    public static func split(_ description: String) -> (text: String, fields: InlineFields) {
        let found = find(description)
        guard !found.isEmpty else { return (description, InlineFields()) }
        var fields = InlineFields()
        for field in found {
            switch field.key {
            case "reason": fields.reason = field.value
            case "waiting": fields.waiting = field.value
            default: fields.epic = field.value
            }
        }
        return (removing(found.map(\.range), from: description).trimmingCharacters(in: .whitespaces), fields)
    }

    /// [text] with [ranges] (in the text's order) taken out, the spaces
    /// around each folded into one.
    static func removing(_ ranges: [Range<String.Index>], from text: String) -> String {
        var out = ""
        var from = text.startIndex
        for range in ranges {
            out = joined(out, String(text[from..<range.lowerBound]))
            from = range.upperBound
        }
        return joined(out, String(text[from...]))
    }

    /// [text] with every field of [keys] taken out, a later one with the
    /// same key too, the spaces around each folded into one.
    static func stripped(_ keys: [String], from text: String) -> String {
        let found = find(text, keys: keys, every: true)
        return found.isEmpty ? text : removing(found.map(\.range), from: text).trimmingCharacters(in: .whitespaces)
    }

    /// A task's body with the fields of [keys] taken out, the signifiers as
    /// they were. The description is a prefix of the body, so the fields
    /// are found there and cut from the body at the same places. A later
    /// field with the same key goes too, or it would be read as the value.
    static func removed(_ keys: [String], from body: String) -> String {
        let description = TaskMetadata.split(body).text
        let found = find(description, keys: keys, every: true)
        guard !found.isEmpty else { return body }
        let bytes = Array(body.utf8)
        var out = ""
        var from = 0
        for field in found {
            let start = description.utf8.distance(from: description.startIndex, to: field.range.lowerBound)
            out = joined(out, String(decoding: bytes[from..<start], as: UTF8.self))
            from = description.utf8.distance(from: description.startIndex, to: field.range.upperBound)
        }
        return joined(out, String(decoding: bytes[from...], as: UTF8.self))
    }

    private static func joined(_ before: String, _ after: String) -> String {
        var before = Substring(before), after = Substring(after)
        while before.last?.isWhitespace ?? false { before.removeLast() }
        while after.first?.isWhitespace ?? false { after.removeFirst() }
        return before.isEmpty || after.isEmpty ? String(before) + String(after) : String(before) + " " + String(after)
    }

    /// [value] as it is written: trimmed, on one line, its square brackets
    /// turned round when they do not balance, so the field still closes
    /// where it should. Nil when blank: no field.
    public static func written(_ value: String?) -> String? {
        guard let value else { return nil }
        let line = String(value.map { $0.isNewline || $0 == "\t" ? " " : $0 }).trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        var depth = 0
        for character in line {
            if character == "[" { depth += 1 }
            if character == "]" { depth -= 1 }
            if depth < 0 { break }
        }
        return depth == 0 ? line : String(line.map { $0 == "[" ? "(" : $0 == "]" ? ")" : $0 })
    }

    /// The field `[key:: value]` for [value], written as [written] says; nil for a blank one.
    static func field(_ key: String, _ value: String?) -> String? {
        written(value).map { "[\(key):: \($0)]" }
    }

    /// The fields of these values, in the order they are written.
    var written: [String] {
        [Self.field("reason", reason), Self.field("waiting", waiting), Self.field("epic", epic)].compactMap { $0 }
    }
}

/// The `[reason:: …]` field alone: see `InlineFields`.
public enum TaskReason {
    /// [description] without its reason (the spaces around it folded into
    /// one), and the reason; the other fields stay in the text.
    public static func split(_ description: String) -> (text: String, reason: String?) {
        guard let found = InlineFields.find(description, keys: ["reason"]).first else { return (description, nil) }
        return (InlineFields.removing([found.range], from: description).trimmingCharacters(in: .whitespaces), found.value)
    }

    /// [value] as it is written: see `InlineFields.written`.
    public static func written(_ value: String?) -> String? { InlineFields.written(value) }
}

/// One task as it is written in the file, and the edits the app makes to it.
///
/// The rules are Daftar's on Android (`TaskLine.kt`): the done date goes on
/// the end, a repeating task leaves its next occurrence above the one just
/// done, and every edit is a function of the line as it is now.
public enum TaskLine {
    /// `- [ ] `, `* [x] `, `1. [/] `, and the same inside a quote or callout.
    /// A space or the line's end follows the box, as in Obsidian:
    /// `- [x](https://example.com)` is a link in a list, not a task.
    nonisolated(unsafe) private static let pattern = /^(\s*(?:>\s?)*\s*(?:[-*+]|[0-9]+[.)])\s+)\[([^\]\n])\](?=\s|$)\s*(.*)$/

    private static let done = "✅"
    private static let cancelledMark = "❌"
    private static let recur = "🔁"
    static let idMark = "🆔"
    static let blockedMark = "⛔"
    private static let moved = ["📅", "⏳", "🛫"]

    public static func isTask(_ raw: String) -> Bool {
        raw.wholeMatch(of: pattern) != nil
    }

    /// [raw] with the range [start]–[end] and one space put at the start of
    /// its text, where a timeline reads it (`docs/specs/day-planning.md`,
    /// 3.5): `- [ ] 14:00-15:00 Write the review 📅 2026-12-09`. Nil for a
    /// line that is no task.
    public static func timed(_ raw: String, start: Int, end: Int) -> String? {
        guard let match = raw.wholeMatch(of: pattern) else { return nil }
        let body = match.3.isEmpty ? "" : " " + match.3
        return raw[..<match.3.startIndex] + TaskTime.written(start: start, end: end) + body
    }

    /// [raw] without the time at the start of its text (3.7); nil for a line
    /// that is no task or whose text starts with no time.
    public static func untimed(_ raw: String) -> String? {
        guard let match = raw.wholeMatch(of: pattern), let rest = TaskTime.removed(from: String(match.3)) else { return nil }
        return raw[..<match.3.startIndex] + rest
    }

    /// [raw] with [change] made to its text and fields: the indent, the box
    /// and the block id after them stay as they are. Nil when it is no task.
    static func changingFields(_ raw: String, _ change: (String) -> String?) -> String? {
        guard let match = raw.wholeMatch(of: pattern) else { return nil }
        let end = match.3.firstMatch(of: blockId)?.range.lowerBound ?? match.3.endIndex
        return change(String(match.3[..<end])).map { raw[..<match.3.startIndex] + $0 + match.3[end...] }
    }

    static func parse(_ raw: String, line: Int, section: String) -> ParsedTask? {
        guard raw.hasMark("["), let match = raw.wholeMatch(of: pattern), let status = match.2.first else { return nil }
        let body = match.3.hasMark("^") ? String(match.3).replacing(blockId, with: "") : String(match.3)
        let split = TaskMetadata.split(body)
        let described = InlineFields.split(split.text)
        func date(_ emoji: String) -> String? {
            split.meta.first { $0.emoji == emoji }?.value.nilIfEmpty
        }
        // Indented under another item: the white space before the bullet, after a quote's or a callout's marks.
        var indent = match.1.prefix { $0 == " " || $0 == "\t" || $0 == ">" }
        if let quote = indent.lastIndex(of: ">") {
            indent = indent[indent.index(after: quote)...]
            if indent.first == " " { indent = indent.dropFirst() }
        }
        return ParsedTask(
            line: line, status: status, text: described.text, reason: described.fields.reason,
            waiting: described.fields.waiting, epic: described.fields.epic,
            id: split.meta.first { $0.emoji == idMark }?.value.nilIfEmpty.flatMap { TaskIds.isID($0) ? $0 : nil },
            dependsOn: split.meta.first { $0.emoji == blockedMark }.map { TaskIds.list($0.value) } ?? [], section: section,
            created: date("➕"), scheduled: date("⏳"), due: date("📅"), start: date("🛫"),
            done: date(done), cancelled: date(cancelledMark), recurring: date(recur),
            priority: split.meta.first { TaskMetadata.symbols[$0.emoji] == "priority" }?.emoji,
            nested: !indent.isEmpty, indent: indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) })
    }

    /// The line after a click on its checkbox: an open task is completed, and
    /// a closed one is opened again without its done or cancelled date. More
    /// than one line when a repeating task leaves its next occurrence. The
    /// reason and who it waits for went with the old status, so no line
    /// keeps them; the epic stays.
    public static func toggled(_ raw: String, today: String, statuses: TaskStatuses = .current) -> [String]? {
        guard let match = raw.wholeMatch(of: pattern), let status = match.2.first else { return nil }
        let prefix = String(match.1)
        // The block id `^abc` stays the line's last word, on the line it named.
        var body = String(match.3)
        var id = ""
        if let found = body.firstMatch(of: blockId) {
            id = " " + found.1
            body = String(body[..<found.range.lowerBound])
        }
        body = InlineFields.removed(["reason", "waiting"], from: body)
        if statuses.isClosed(status) {
            // Only the done and cancelled fields go: "✅ 2026-01-01" in the sentence is the sentence's.
            return [prefix + "[ ] " + TaskMetadata.removing([done, cancelledMark], from: body) + id]
        }
        if var lines = completeRecurring(prefix: prefix, body: body, today: today) {
            lines[lines.count - 1] += id
            return lines
        }
        return [prefix + "[x] " + trimmedEnd(body) + " \(done) \(today)" + id]
    }

    nonisolated(unsafe) private static let blockId = /\s+(\^[A-Za-z0-9-]+)\s*$/

    /// The next occurrence above the one just done, every date moved by the
    /// same number of days. Nil when the rule is not a plain interval, the
    /// task has no date to move, or a step runs off the Jalali calendar.
    static func completeRecurring(prefix: String, body: String, today: String) -> [String]? {
        let split = TaskMetadata.split(body)
        guard let rule = split.meta.first(where: { $0.emoji == recur })?.value,
            let recurrence = Recurrence(rule),
            let now = Day(today)
        else { return nil }
        let dates = Dictionary(split.meta.compactMap { meta in Day(meta.value).map { (meta.emoji, $0) } }) { a, _ in a }
        guard let leading = moved.lazy.compactMap({ dates[$0] }).first else { return nil }
        let from = recurrence.whenDone ? now : leading
        guard let nextDay = recurrence.next(after: from, notBefore: now) else { return nil }
        let shift = leading.days(to: nextDay)
        var next: [TaskMetadata.Meta] = []
        for meta in split.meta {
            if moved.contains(meta.emoji), let date = dates[meta.emoji] {
                guard let day = date.checkedAdding(days: shift) else { return nil }
                next.append(TaskMetadata.Meta(emoji: meta.emoji, value: day.description))
            } else {
                next.append(meta)
            }
        }
        // The next one names its own days; the one done keeps its text.
        let nextText = moveNamedDays(split.text, days: moved.compactMap { dates[$0] }, shift: shift)
        let rebuilt = ([trimmedEnd(nextText)] + next.map { trimmedEnd("\($0.emoji) \($0.value)") })
            .filter { !$0.isEmpty }.joined(separator: " ")
        // The ID and the dependencies stay with the work still to do, so a
        // link to the task points at it and the ID stays the vault's only one.
        var finished = trimmedEnd(body)
        if split.meta.contains(where: { $0.emoji == idMark || $0.emoji == blockedMark }) {
            finished = ([trimmedEnd(split.text)] + split.meta.filter { $0.emoji != idMark && $0.emoji != blockedMark }
                .map { trimmedEnd("\($0.emoji) \($0.value)") }).filter { !$0.isEmpty }.joined(separator: " ")
        }
        return [prefix + "[ ] " + rebuilt, prefix + "[x] " + finished + " \(done) \(today)"]
    }

    /// A task that names a planned day in its text, `Rent of 16 Dec 2026`
    /// or `مورخ ۱۶ آذر ۱۴۰۵`, names the next occurrence's
    /// (`jalali-recurrence.md` §2 in daftar-linux): each of [days], said in
    /// any of [dayForms], moves by [shift] and keeps its form, in one pass,
    /// so a day moved is not moved again. A form counts only as a whole
    /// word: `116 Dec 2026` stays.
    static func moveNamedDays(_ text: String, days: [Day], shift: Int) -> String {
        let moves = days.flatMap { day in
            day.checkedAdding(days: shift).map { Array(zip(dayForms(day), dayForms($0))) } ?? []
        }
        // By scalar, not by Character: a half space or a vowel mark joins the
        // letter before it into one Character, and a half space ends a word.
        func word(_ c: Unicode.Scalar?) -> Bool { c.map { $0.properties.isAlphabetic || $0.properties.numericType != nil } ?? false }
        var out = String.UnicodeScalarView()
        var rest = text.unicodeScalars[...]
        while let first = rest.first {
            let before = out.last
            if let (old, new) = moves.first(where: {
                let old = $0.0.unicodeScalars
                return rest.starts(with: old) && !word(before) && !word(rest.dropFirst(old.count).first)
            }) {
                out.append(contentsOf: new.unicodeScalars)
                rest = rest.dropFirst(old.unicodeScalars.count)
            } else {
                out.append(first)
                rest = rest.dropFirst()
            }
        }
        return String(out)
    }

    private static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    /// The ways a task's text names [day]: `16 Dec 2026`, `16 December
    /// 2026` (each also with the day as `06`), `2026-12-16`, and its Jalali
    /// chip, `۱۶ آذر ۱۴۰۵`. Each form of a day lines up with the same form
    /// of another.
    static func dayForms(_ day: Day) -> [String] {
        let long = monthNames[day.month - 1]
        let short = String(long.prefix(3))
        let padded = day.day < 10 ? "0\(day.day)" : "\(day.day)"
        return [
            "\(day.day) \(short) \(day.year)", "\(padded) \(short) \(day.year)",
            "\(day.day) \(long) \(day.year)", "\(padded) \(long) \(day.year)",
            day.description, Jalali.date(day),
        ]
    }

    private static func trimmedEnd(_ text: String) -> String {
        var text = text
        while text.last?.isWhitespace ?? false { text.removeLast() }
        return text
    }

    /// The line a task is on now: the recorded line when it still holds the
    /// same task, else the first line that does.
    public static func locate(_ lines: [String], line: Int, text: String) -> Int? {
        if line < lines.count, let task = parse(lines[line], line: line, section: ""), task.text == text {
            return line
        }
        return lines.indices.first { parse(lines[$0], line: $0, section: "")?.text == text }
    }
}

extension ParsedTask {
    /// It repeats by the Jalali calendar, so its planned days are shown as
    /// Jalali days (`docs/specs/jalali-dates-on-tasks.md` in daftar-linux).
    public var repeatsByJalali: Bool {
        guard let rule = recurring.flatMap(Recurrence.init) else { return false }
        return rule.unit == .jalaliMonth || rule.unit == .jalaliYear
    }
}

/// How often a task comes back: the plain intervals, and months and years
/// of the Jalali calendar (`docs/specs/jalali-recurrence.md` in daftar-linux).
/// A rule with weekdays or ordinals is refused rather than guessed at,
/// because a wrong guess writes a wrong date into the vault.
public struct Recurrence: Sendable, Equatable {
    public enum Unit: Sendable {
        case day, week, month, year
        /// `every jalali month`: the same day of the Jalali month.
        case jalaliMonth
        /// `every jalali year`.
        case jalaliYear
    }
    public var amount: Int
    public var unit: Unit
    public var whenDone: Bool

    /// The most a rule's number may be, in every app: a larger one is
    /// refused, so the task is ticked with no next occurrence.
    public static let maxAmount = 10_000
    /// The most chained steps of a month or a year: 333 years of months.
    static let maxSteps = 4000

    nonisolated(unsafe) private static let rule = /every(?:\s+([0-9]+))?\s+(?:(jalali)\s+(month|year)|(day|week|month|year))s?/

    public init?(_ rule: String) {
        var text = rule.trimmingCharacters(in: .whitespaces).lowercased()
        whenDone = text.hasSuffix("when done")
        if whenDone { text = String(text.dropLast("when done".count)).trimmingCharacters(in: .whitespaces) }
        guard let match = text.wholeMatch(of: Self.rule) else { return nil }
        if let digits = match.1 {
            guard let number = Int(digits) else { return nil }
            amount = number
        } else {
            amount = 1
        }
        guard amount > 0, amount <= Self.maxAmount else { return nil }
        if let jalali = match.3 {
            unit = jalali == "month" ? .jalaliMonth : .jalaliYear
        } else {
            unit = switch match.4 ?? "" {
            case "day": .day
            case "week": .week
            case "month": .month
            default: .year
            }
        }
    }

    /// Stepped until it lands after [notBefore], so a daily task ticked ten
    /// days late does not come back already overdue: days and weeks in one
    /// jump, months and years a step at a time, as each clamps from the day
    /// the last one reached. Nil when a step runs off the calendar, or
    /// months and years would take more than `maxSteps`.
    func next(after from: Day, notBefore: Day) -> Day? {
        let days: Int? = switch unit {
        case .day: amount
        case .week: 7 * amount
        default: nil
        }
        if let days {
            let behind = from.days(to: notBefore)
            let steps = behind < 0 ? 1 : behind / days + 1
            let (total, overflow) = steps.multipliedReportingOverflow(by: days)
            return overflow ? nil : from.checkedAdding(days: total)
        }
        guard var date = step(from) else { return nil }
        var guardSteps = 0
        while date <= notBefore {
            if guardSteps == Self.maxSteps { return nil }
            guard let stepped = step(date) else { return nil }
            date = stepped
            guardSteps += 1
        }
        return date
    }

    private func step(_ day: Day) -> Day? {
        switch unit {
        case .day: return day.checkedAdding(days: amount)
        case .week: return day.checkedAdding(days: 7 * amount)
        case .month: return day.checkedAdding(months: amount)
        case .year: return day.checkedAdding(months: 12 * amount)
        case .jalaliMonth: return Jalali.adding(months: amount, to: day)
        case .jalaliYear: return Jalali.adding(months: 12 * amount, to: day)
        }
    }
}

/// A calendar day with no time and no zone, as the vault writes it:
/// `2026-10-25`.
public struct Day: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    /// Made once: a calendar made for each day read was most of the time
    /// a tasks query over a large vault took.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    nonisolated(unsafe) private static let pattern = /([0-9]{4})-([0-9]{2})-([0-9]{2})/

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(_ text: String) {
        // The usual `2026-10-25`, read from its ten bytes: the pattern took
        // a third of the Today page's work in a vault of 53,000 tasks.
        // Before 1583 the calendar is asked, below.
        if text.utf8.count == 10, let parts = Self.plain(text), parts.y >= 1583 {
            guard (1...12).contains(parts.m), (1...31).contains(parts.d) else { return nil }
            let leap = parts.y % 4 == 0 && (parts.y % 100 != 0 || parts.y % 400 == 0)
            let length = parts.m == 2 ? (leap ? 29 : 28) : [4, 6, 9, 11].contains(parts.m) ? 30 : 31
            guard parts.d <= length else { return nil }
            self.init(year: parts.y, month: parts.m, day: parts.d)
            return
        }
        guard let match = text.trimmingCharacters(in: .whitespaces).wholeMatch(of: Self.pattern),
            let y = Int(match.1), let m = Int(match.2), let d = Int(match.3),
            (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        self.init(year: y, month: m, day: d)
        // From 1583 on, Foundation's calendar is the plain Gregorian one, and
        // the length of the month says whether the day is real; before, it
        // is Julian, and the calendar is asked. It was most of what reading
        // a task's date took.
        if y >= 1583 {
            let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
            let length = m == 2 ? (leap ? 29 : 28) : [4, 6, 9, 11].contains(m) ? 30 : 31
            guard d <= length else { return nil }
            return
        }
        guard description == "\(match.1)-\(match.2)-\(match.3)", Day(date: date) == self else { return nil }
    }

    /// `dddd-dd-dd` as numbers, or nil for any other ten bytes.
    private static func plain(_ text: String) -> (y: Int, m: Int, d: Int)? {
        var text = text
        return text.withUTF8 { bytes -> (y: Int, m: Int, d: Int)? in
            guard bytes.count == 10, bytes[4] == 0x2D, bytes[7] == 0x2D else { return nil }
            var digits = [Int](repeating: 0, count: 8)
            var at = 0
            for (offset, byte) in bytes.enumerated() where offset != 4 && offset != 7 {
                guard byte >= 0x30, byte <= 0x39 else { return nil }
                digits[at] = Int(byte - 0x30)
                at += 1
            }
            return (digits[0] * 1000 + digits[1] * 100 + digits[2] * 10 + digits[3], digits[4] * 10 + digits[5], digits[6] * 10 + digits[7])
        }
    }

    /// The day [date] falls on in [zone].
    public init(date: Date, in zone: TimeZone = TimeZone(identifier: "UTC")!) {
        var calendar = Self.utc
        if zone != calendar.timeZone { calendar.timeZone = zone }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    public static func today(in zone: TimeZone = .current) -> Day { Day(date: Date(), in: zone) }

    /// Midnight UTC, for arithmetic only.
    var date: Date { Self.utc.date(from: DateComponents(year: year, month: month, day: day))! }

    public func adding(days: Int) -> Day { Day(date: Self.utc.date(byAdding: .day, value: days, to: date)!) }
    public func adding(months: Int) -> Day { Day(date: Self.utc.date(byAdding: .month, value: months, to: date)!) }

    /// [adding(days:)], or nil when the calendar cannot reach the day.
    public func checkedAdding(days: Int) -> Day? { checked(Self.utc.date(byAdding: .day, value: days, to: date)) }
    /// [adding(months:)], or nil when the calendar cannot reach the day.
    public func checkedAdding(months: Int) -> Day? { checked(Self.utc.date(byAdding: .month, value: months, to: date)) }

    /// The day of [date] when it falls between the year 1 and 999,999, so a
    /// far step gives nil instead of a trap in `Day(date:)`.
    private func checked(_ date: Date?) -> Day? {
        guard let date, date.timeIntervalSinceReferenceDate.isFinite else { return nil }
        let parts = Self.utc.dateComponents([.era, .year, .month, .day], from: date)
        guard parts.era == 1, let year = parts.year, let month = parts.month, let day = parts.day, year <= 999_999 else { return nil }
        return Day(year: year, month: month, day: day)
    }

    public func days(to other: Day) -> Int { Self.utc.dateComponents([.day], from: date, to: other.date).day! }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// A task's parts, as the edit form shows them.
public struct TaskFields: Sendable, Equatable {
    public var status: Character = " "
    public var text = ""
    /// The `[reason:: …]` field's value; nil for none.
    public var reason: String?
    /// The `[waiting:: …]` field's value: who owes the next step.
    public var waiting: String?
    /// The `[epic:: …]` field's value, as written.
    public var epic: String?
    /// The priority's emoji, 🔺 ⏫ 🔼 🔽 or ⏬; nil for none.
    public var priority: String?
    public var recurring: String?
    public var created: String?
    public var start: String?
    public var scheduled: String?
    public var due: String?
    public var cancelled: String?
    public var done: String?
    /// Signifiers the form does not show (🏁, ⛔, 🆔), kept as they are.
    public var other: [TaskMetadata.Meta] = []

    public init() {}

    /// Its `🆔`, when that is an ID.
    public var id: String? {
        other.first { $0.emoji == TaskLine.idMark }.map(\.value).flatMap { TaskIds.isID($0) ? $0 : nil }
    }

    /// The IDs of its `⛔`; set, the `⛔` is written with them, or goes
    /// when there are none.
    public var dependsOn: [String] {
        get { other.first { $0.emoji == TaskLine.blockedMark }.map { TaskIds.list($0.value) } ?? [] }
        set {
            let value = newValue.joined(separator: ",")
            if let at = other.firstIndex(where: { $0.emoji == TaskLine.blockedMark }) {
                if newValue.isEmpty { other.remove(at: at) } else { other[at].value = value }
            } else if !newValue.isEmpty {
                other.append(TaskMetadata.Meta(emoji: TaskLine.blockedMark, value: value))
            }
        }
    }

    /// Gives it the ID [id], when it has no `🆔`.
    public mutating func addID(_ id: String) {
        guard !other.contains(where: { $0.emoji == TaskLine.idMark }) else { return }
        other.append(TaskMetadata.Meta(emoji: TaskLine.idMark, value: id))
    }

    /// A new task's form on [today]: `➕` today, and `⏳` [scheduled] days
    /// later when that is more than 0 (`tasks.default_scheduled`,
    /// `docs/specs/more-vault-settings.md`, section 2).
    public static func new(today: Day, scheduled days: Int = 0) -> TaskFields {
        var fields = TaskFields()
        fields.created = today.description
        if days > 0 { fields.scheduled = today.adding(days: days).description }
        return fields
    }
}

extension TaskLine {
    nonisolated(unsafe) private static let line = /^(\s*(?:>\s?)*\s*(?:[-*+]|[0-9]+[.)])\s+)\[([^\]\n])\](?=\s|$)\s*(.*?)(\s+\^[A-Za-z0-9-]+)?\s*$/

    /// The task on [raw], in parts; nil when the line is not a task.
    public static func fields(_ raw: String) -> TaskFields? {
        guard let match = raw.wholeMatch(of: line), let status = match.2.first else { return nil }
        let split = TaskMetadata.split(String(match.3))
        var fields = TaskFields()
        fields.status = status
        let described = InlineFields.split(split.text)
        fields.text = described.text
        fields.reason = described.fields.reason
        fields.waiting = described.fields.waiting
        fields.epic = described.fields.epic
        for meta in split.meta {
            let value = meta.value.isEmpty ? nil : meta.value
            switch meta.emoji {
            case "➕": fields.created = value
            case "🛫": fields.start = value
            case "⏳": fields.scheduled = value
            case "📅": fields.due = value
            case "❌": fields.cancelled = value
            case "✅": fields.done = value
            case "🔁": fields.recurring = value
            case "🔺", "⏫", "🔼", "🔽", "⏬": fields.priority = meta.emoji
            default: fields.other.append(meta)
            }
        }
        return fields
    }

    /// [raw] with its task written from [fields]: the same indent, bullet
    /// and block id, the signifiers in the Tasks plugin's order. A field
    /// in the text with a waiting, reason or epic key (a second
    /// `[waiting:: …]`, text when read) leaves the text: with its key
    /// written it would come first and be read back in place of the value
    /// written, and with its key cleared it would be read as the value.
    public static func edited(_ raw: String, _ fields: TaskFields) -> String? {
        guard let match = raw.wholeMatch(of: line) else { return nil }
        var parts = [InlineFields.stripped(InlineFields.keys, from: fields.text.trimmingCharacters(in: .whitespaces))]
        parts += InlineFields(reason: fields.reason, waiting: fields.waiting, epic: fields.epic).written
        if let priority = fields.priority { parts.append(priority) }
        if let rule = fields.recurring?.trimmingCharacters(in: .whitespaces), !rule.isEmpty { parts.append("🔁 " + rule) }
        let afterRule = ["🏁", "⛔", "🆔"]
        for emoji in afterRule {
            for meta in fields.other where meta.emoji == emoji { parts.append("\(meta.emoji) \(meta.value)") }
        }
        for (emoji, value) in [("➕", fields.created), ("🛫", fields.start), ("⏳", fields.scheduled), ("📅", fields.due), ("❌", fields.cancelled), ("✅", fields.done)] {
            if let value, !value.isEmpty { parts.append("\(emoji) \(value)") }
        }
        for meta in fields.other where !afterRule.contains(meta.emoji) { parts.append("\(meta.emoji) \(meta.value)") }
        return String(match.1) + "[\(fields.status)] " + parts.filter { !$0.isEmpty }.joined(separator: " ") + (match.4.map(String.init) ?? "")
    }
}

extension TaskLine {
    /// A new task's line from [fields], as `- [ ] text` and its signifiers in
    /// the Tasks plugin's order; nil when there is no text. A task is one
    /// line: line breaks in the text become spaces.
    public static func written(_ fields: TaskFields) -> String? {
        var fields = fields
        fields.text = fields.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !fields.text.isEmpty else { return nil }
        let status = fields.status == "\n" || fields.status == "]" ? " " : fields.status
        return edited("- [\(status)]", fields)
    }
}

extension TaskLine {
    /// The lines [raw] becomes when its status is set to [status], from a
    /// status menu or a board column. To a done status from an open one it
    /// is the tick, recurrence and all; else the ✅ and ❌ dates follow the
    /// new status's type. The old reason and who it waits for go, unless
    /// [reason] and [waiting] give new ones (an empty one gives none); the
    /// epic stays. To the same status only the fields given change. Nil
    /// when nothing changes.
    public static func settingStatus(_ raw: String, to status: Character, reason: String? = nil, waiting: String? = nil, today: Day,
                                     statuses: TaskStatuses = .current) -> [String]? {
        guard var fields = TaskLine.fields(raw) else { return nil }
        if status == fields.status {
            var changed = fields
            if let reason { changed.reason = InlineFields.written(reason) }
            if let waiting { changed.waiting = InlineFields.written(waiting) }
            guard changed != fields else { return nil }
            return edited(raw, changed).map { [$0] }
        }
        let reason = InlineFields.written(reason), waiting = InlineFields.written(waiting)
        let was = statuses.type(fields.status), now = statuses.type(status)
        if now == .done, !was.isFinished {
            guard var lines = toggled(raw, today: today.description, statuses: statuses) else { return nil }
            // The completed copy is the last line; it takes the status chosen.
            let last = lines.count - 1
            if status != "x" || reason != nil || waiting != nil, var done = TaskLine.fields(lines[last]) {
                done.status = status
                done.reason = reason
                done.waiting = waiting
                lines[last] = edited(lines[last], done) ?? lines[last]
            }
            return lines
        }
        fields.status = status
        // A later reason or waiting field in the text goes with the first.
        fields.text = InlineFields.stripped(["reason", "waiting"], from: fields.text)
        fields.done = now == .done ? (was == .done ? fields.done : today.description) : nil
        fields.cancelled = now == .cancelled ? (was == .cancelled ? fields.cancelled : today.description) : nil
        fields.reason = reason
        fields.waiting = waiting
        return edited(raw, fields).map { [$0] }
    }

    /// [raw] with the ID [id] (`🆔`), among the signifiers after the rule;
    /// nil when it is no task or has a `🆔` already.
    public static func withID(_ raw: String, _ id: String) -> String? {
        guard var fields = fields(raw), !fields.other.contains(where: { $0.emoji == idMark }) else { return nil }
        fields.other.append(TaskMetadata.Meta(emoji: idMark, value: id))
        return edited(raw, fields)
    }

    /// [raw] waiting on the task [id] too: [id] added to the end of its `⛔`
    /// list, or a new `⛔`. Nil when it is no task, or waits on it already.
    public static func withDependency(_ raw: String, _ id: String) -> String? {
        guard var fields = fields(raw) else { return nil }
        if let at = fields.other.firstIndex(where: { $0.emoji == blockedMark }) {
            guard !TaskIds.list(fields.other[at].value).contains(id) else { return nil }
            let value = fields.other[at].value.trimmingCharacters(in: .whitespaces)
            fields.other[at].value = value.isEmpty ? id : value + "," + id
        } else {
            fields.other.append(TaskMetadata.Meta(emoji: blockedMark, value: id))
        }
        return edited(raw, fields)
    }

    /// [raw] no longer waiting on the task [id]: the `⛔` goes when its list
    /// is left empty. Nil when it is no task, or does not wait on it.
    public static func withoutDependency(_ raw: String, _ id: String) -> String? {
        guard var fields = fields(raw), let at = fields.other.firstIndex(where: { $0.emoji == blockedMark }) else { return nil }
        let list = TaskIds.list(fields.other[at].value)
        guard list.contains(id) else { return nil }
        let kept = list.filter { $0 != id }
        if kept.isEmpty { fields.other.remove(at: at) } else { fields.other[at].value = kept.joined(separator: ",") }
        return edited(raw, fields)
    }
}

/// A task's ID, `🆔`, and the IDs of its `⛔`: letters, digits, `-` and
/// `_`. A new one is drawn at random (`docs/specs/work-items.md`, 3.2).
public enum TaskIds {
    /// The characters a new ID is drawn from: no `0 1 i l o`.
    public static let alphabet = Array("23456789abcdefghjkmnpqrstuvwxyz")

    public static func isID(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    /// The IDs of a `⛔` value: separated by commas, the spaces around them
    /// left out, an empty one skipped.
    public static func list(_ value: String) -> [String] {
        value.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The longest prefix a new ID takes: the ID, `-` and its characters
    /// stay within the 32 a signifier's value is read up to by every app,
    /// with room for the longer draws of a crowded prefix.
    public static let prefixMax = 24

    /// The prefix of a new ID in a note with [properties]: its `prefix`, in
    /// small letters, with only `a–z` and `0–9` kept, cut to `prefixMax`
    /// characters; nil when nothing is left.
    public static func prefix(_ properties: [(key: String, values: [String])]) -> String? {
        guard let first = properties.first(where: { $0.key.trimmingCharacters(in: .whitespaces).lowercased() == "prefix" })?.values.first
        else { return nil }
        let kept = first.lowercased().unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        let prefix = String(String.UnicodeScalarView(kept.prefix(prefixMax)))
        return prefix.isEmpty ? nil : prefix
    }

    /// A new ID: `<prefix>-` and 4 characters, or 6 with no prefix, drawn
    /// again while [taken] says a task has it. [random] gives a number under
    /// the one it is passed; after a thousand draws taken, each draw is a
    /// character longer.
    public static func draw(prefix: String?, taken: (String) -> Bool, random: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        var draws = 0
        while true {
            let length = (prefix == nil ? 6 : 4) + draws / 1000
            let drawn = String((0..<length).map { _ in alphabet[((random(alphabet.count) % alphabet.count) + alphabet.count) % alphabet.count] })
            let id = prefix.map { "\($0)-\(drawn)" } ?? drawn
            if !taken(id) { return id }
            draws += 1
        }
    }
}
