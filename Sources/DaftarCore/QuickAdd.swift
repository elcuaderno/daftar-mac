import Foundation

/// A new task typed as one line, `Call Sara tomorrow p2 @hatchup every week`,
/// read into its text and the fields its words name (`quick-add.md` in
/// daftar-linux's `docs/specs/`). Every word read is a `Piece` the app shows
/// as a chip before the task is saved, so nothing is read silently; a word
/// that reads as nothing stays in the text.
public enum QuickAdd {
    /// What a `Piece` sets.
    public enum Kind: Sendable, Equatable, Hashable { case scheduled, due, priority, recurring, area }

    /// The characters from [start] until [end] of the line, read as [kind]:
    /// [value] is what is written, or the id of an area. A piece with no
    /// characters is a repeat rule's first day, which no word named.
    public struct Piece: Sendable, Equatable, Hashable {
        public var kind: Kind
        public var start: Int
        public var end: Int
        public var value: String

        /// It came from words, which can be kept as text.
        public var hasWords: Bool { end > start }
    }

    /// An area an `@word` can name, with the note its tasks go in.
    public struct Target: Sendable, Equatable {
        public var id: String
        public var name: String
        public var path: String

        public init(id: String, name: String, path: String) {
            self.id = id
            self.name = name
            self.path = path
        }
    }

    /// The line read: the task's text with the pieces taken out, and the pieces in the line's order.
    public struct Read: Sendable, Equatable {
        public var text: String
        public var pieces: [Piece] = []

        public func value(_ kind: Kind) -> String? { pieces.first { $0.kind == kind }?.value }
    }

    /// The priorities `p1` to `p5` name, highest first, as the Tasks plugin writes them.
    public static let priorities = ["🔺", "⏫", "🔼", "🔽", "⏬"]

    /// Each area with the first of its task notes that is one of [files]. An
    /// area with none is left out: its `@word` has nowhere to go and stays text.
    public static func targets(_ areas: [Area], files: some Collection<String>, except: String? = nil) -> [Target] {
        let wanted = Set(areas.flatMap(\.tasks).map(Slugs.fold))
        var found: [String: String] = [:]
        for file in files where file != except {
            let folded = Slugs.fold(file)
            if wanted.contains(folded) { found[folded] = file }
        }
        return areas.compactMap { area in
            area.tasks.lazy.compactMap { found[Slugs.fold($0)] }.first.map { Target(id: area.id, name: area.name, path: $0) }
        }
    }

    /// Reads [line] on [today]. Only the first of each kind is read. The
    /// words in [kept] stay text, and so do a link, code, a field in brackets
    /// and all from the first signifier typed by hand (`📅 2027-01-05`).
    public static func read(_ line: String, today: Day, areas: [Target] = [], kept: [Range<Int>] = []) -> Read {
        let characters = Array(line)
        let closed = kept + protected(line)
        let words = split(characters)
        var pieces: [Piece] = []
        var at = 0
        while at < words.count {
            if let (piece, count) = pieceAt(words, at, today: today, areas: areas, taken: pieces),
                !closed.contains(where: { $0.overlaps(piece.start..<piece.end) }) {
                pieces.append(piece)
                at += count
            } else {
                at += 1
            }
        }
        // A rule needs a day to repeat from: the first it names, or today.
        if let rule = pieces.first(where: { $0.kind == .recurring }), !pieces.contains(where: { $0.kind == .scheduled || $0.kind == .due }) {
            let first = weekday(String(rule.value.dropFirst("every ".count))).map { onOrAfter(today, $0) } ?? today
            pieces.append(Piece(kind: .scheduled, start: rule.end, end: rule.end, value: first.description))
        }
        pieces.sort { ($0.start, $0.end) < ($1.start, $1.end) }
        var text: [Character] = []
        var from = 0
        for piece in pieces where piece.hasWords {
            text += characters[from..<piece.start]
            from = piece.end
        }
        text += characters[from...]
        return Read(text: String(text).split(whereSeparator: \.isWhitespace).joined(separator: " "), pieces: pieces)
    }

    // MARK: Words

    private struct Word {
        var text: String
        var start: Int
        var end: Int
    }

    private static func split(_ characters: [Character]) -> [Word] {
        var words: [Word] = []
        var start: Int?
        for at in 0...characters.count {
            if at < characters.count, !characters[at].isWhitespace {
                start = start ?? at
            } else if let from = start {
                words.append(Word(text: String(characters[from..<at]).lowercased(), start: from, end: at))
                start = nil
            }
        }
        return words
    }

    nonisolated(unsafe) private static let closed = /`[^`]*`|\[\[[^\]]*\]\]|\[(?:\\.|[^\[\]\\])*\](?:\([^)]*\))?/

    private static func protected(_ line: String) -> [Range<Int>] {
        func offset(_ index: String.Index) -> Int { line.distance(from: line.startIndex, to: index) }
        var ranges = line.matches(of: closed).map { offset($0.range.lowerBound)..<offset($0.range.upperBound) }
        // Compared by scalars: an emoji may carry a variation selector.
        if let mark = line.firstIndex(where: { TaskMetadata.symbols[String($0.unicodeScalars.prefix(1))] != nil }) {
            ranges.append(offset(mark)..<line.count)
        }
        return ranges
    }

    /// The piece that starts at word [at] and how many words it takes; nil when none does or its kind is taken.
    private static func pieceAt(_ words: [Word], _ at: Int, today: Day, areas: [Target], taken: [Piece]) -> (Piece, Int)? {
        func free(_ kind: Kind) -> Bool { !taken.contains { $0.kind == kind } }
        func made(_ kind: Kind, _ value: String, _ count: Int) -> (Piece, Int) {
            (Piece(kind: kind, start: words[at].start, end: words[at + count - 1].end, value: value), count)
        }
        let word = words[at].text
        if free(.priority), word.count == 2, word.first == "p", let level = number(word.dropFirst()), (1...5).contains(level) {
            return made(.priority, priorities[level - 1], 1)
        }
        if free(.area), word.first == "@", word.count > 1 {
            let name = squash(word)
            if !name.isEmpty, let area = areas.first(where: { squash($0.id) == name || squash($0.name) == name }) {
                return made(.area, area.id, 1)
            }
        }
        if free(.recurring), let (rule, count) = ruleAt(words, at) { return made(.recurring, rule, count) }
        if free(.due), word == "due" || word == "by", let (day, count) = dayAt(words, at + 1, today: today) {
            return made(.due, day.description, count + 1)
        }
        if free(.scheduled) {
            let on = word == "on" ? 1 : 0
            if let (day, count) = dayAt(words, at + on, today: today) { return made(.scheduled, day.description, count + on) }
        }
        return nil
    }

    /// The day the words from [at] name, and how many they are.
    private static func dayAt(_ words: [Word], _ at: Int, today: Day) -> (Day, Int)? {
        func word(_ offset: Int) -> String? { words.indices.contains(at + offset) ? words[at + offset].text : nil }
        guard let first = word(0) else { return nil }
        switch first {
        case "today", "tonight": return (today, 1)
        case "tomorrow", "tmr", "tmrw": return (today.adding(days: 1), 1)
        default: break
        }
        if first.utf8.count == 10, let day = Day(first) { return (day, 1) }
        if let named = weekday(first) { return (onOrAfter(today, named), 1) }
        guard let second = word(1) else { return nil }
        if first == "next" {
            if second == "week" { return (DayPhrase.next(0, after: today), 2) }
            return weekday(second).map { (onOrAfter(today, $0).adding(days: 7), 2) }
        }
        if first == "in", let third = word(2), let span = unit(third), let count = second == "a" || second == "an" ? 1 : number(second), count > 0 {
            let day = switch span {
            case "day": today.checkedAdding(days: count)
            case "week": today.checkedAdding(days: count * 7)
            case "month": today.checkedAdding(months: count)
            default: today.checkedAdding(months: count * 12)
            }
            return day.map { ($0, 3) }
        }
        let date = month(first).flatMap { named in number(second).map { (named, $0) } } ?? month(second).flatMap { named in number(first).map { (named, $0) } }
        guard let date, (1...31).contains(date.1), let day = Day(String(format: "%04d-%02d-%02d", today.year, date.0, date.1))
        else { return nil }
        // A day of this year that has passed is next year's.
        return (day < today ? day.checkedAdding(months: 12) : day).map { ($0, 2) }
    }

    /// The repeat rule the words from [at] name, and how many they are.
    private static func ruleAt(_ words: [Word], _ at: Int) -> (String, Int)? {
        let adverbs = ["daily": "day", "weekly": "week", "monthly": "month", "yearly": "year"]
        if let unit = adverbs[words[at].text] { return ("every \(unit)", 1) }
        guard words[at].text == "every", at + 1 < words.count else { return nil }
        let next = words[at + 1].text
        if next == "weekday" { return ("every weekday", 2) }
        if units.contains(next) { return ("every \(next)", 2) }
        if let day = weekday(next) { return ("every \(DayPhrase.weekdays[day])", 2) }
        guard let count = number(next), count > 1, at + 2 < words.count, let span = unit(words[at + 2].text) else { return nil }
        return ("every \(count) \(span)s", 3)
    }

    private static let units = ["day", "week", "month", "year"]

    private static func unit(_ word: String) -> String? { units.first { word == $0 || word == $0 + "s" } }

    private static func number(_ word: some StringProtocol) -> Int? {
        word.count <= 4 && word.allSatisfy { $0.isASCII && $0.isNumber } ? Int(word) : nil
    }

    /// 0 for "mon" or "monday", up to 6 for Sunday.
    private static func weekday(_ word: String) -> Int? {
        switch word {
        case "tues": 1
        case "thur", "thurs": 3
        default: DayPhrase.weekday(word)
        }
    }

    private static func month(_ word: String) -> Int? { word == "sept" ? 9 : DayPhrase.month(word) }

    private static func onOrAfter(_ today: Day, _ weekday: Int) -> Day {
        today.adding(days: (weekday - today.weekdayFromMonday + 7) % 7)
    }

    private static func squash(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
}

extension QuickAdd {
    /// The chips turned off: their words, by where they start, kept as text
    /// while the line still has them there.
    public struct Kept: Sendable, Equatable {
        private var words: [Int: String] = [:]

        public init() {}

        public mutating func keep(_ piece: Piece, in line: String) {
            words[piece.start] = String(line.dropFirst(piece.start).prefix(piece.end - piece.start))
        }

        public func ranges(in line: String) -> [Range<Int>] {
            words.filter { line.dropFirst($0.key).hasPrefix($0.value) }.map { $0.key..<($0.key + $0.value.count) }
        }
    }

    /// Quick capture's task, `- [ ] …`, and the note it goes in: nil for the
    /// capture note. A line with nothing to read is the task it always was.
    /// One read gets its ➕; one for an area's note gets New Task's own ⏳
    /// too, [scheduled] days ahead, while the capture note's is only sorted later.
    public static func captured(_ typed: String, kept: Kept = Kept(), today: Day, areas: [Target], scheduled: Int) -> (line: String, path: String?)? {
        guard let plain = QuickCapture.line(typed, task: true) else { return nil }
        let found = read(typed, today: today, areas: areas, kept: kept.ranges(in: typed))
        guard !isTask(typed), !found.pieces.isEmpty, !found.text.isEmpty else { return (plain, nil) }
        let path = found.value(.area).flatMap { id in areas.first { $0.id == id }?.path }
        var fields = TaskFields.new(today: today, scheduled: path == nil ? 0 : scheduled)
        fields.text = typed
        var form = Form(fields: fields, path: path ?? "", headingLine: nil, kept: kept)
        var place = (path: path ?? "", headingLine: Int?.none)
        form.settle(&fields, path: &place.path, headingLine: &place.headingLine, today: today, areas: areas)
        return form.task(fields, today: today, areas: areas).flatMap(TaskLine.written).map { ($0, path) }
    }

    /// Whether [typed] is a whole task line already, which capture takes as it is.
    public static func isTask(_ typed: String) -> Bool {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("- [") || text.hasPrefix("[ ] ")
    }

    /// New Task's form as the line fills it. A field shows what the line
    /// says, or what it started with, until the person sets it by hand: from
    /// then on the hand wins. A field the line set and the person cleared
    /// gives its words back to the text.
    public struct Form: Sendable, Equatable {
        private let start: TaskFields
        private let startPath: String
        private let startHeading: Int?
        /// What the line last put in each field: another value there is the person's.
        private var given: TaskFields
        private var givenPath: String
        public private(set) var kept: Kept

        private static let keys: [(kind: Kind, field: WritableKeyPath<TaskFields, String?> & Sendable)] = [
            (.due, \.due), (.priority, \.priority), (.recurring, \.recurring), (.scheduled, \.scheduled),
        ]

        public static func field(_ kind: Kind) -> (WritableKeyPath<TaskFields, String?> & Sendable)? { keys.first { $0.kind == kind }?.field }

        public init(fields: TaskFields = TaskFields(), path: String = "", headingLine: Int? = nil, kept: Kept = Kept()) {
            start = fields
            given = fields
            startPath = path
            givenPath = path
            startHeading = headingLine
            self.kept = kept
        }

        public func read(_ line: String, today: Day, areas: [Target]) -> Read {
            QuickAdd.read(line, today: today, areas: areas, kept: kept.ranges(in: line))
        }

        public mutating func keep(_ piece: Piece, in line: String) { kept.keep(piece, in: line) }

        /// Brings the form in step with its line, [fields]' text as typed.
        /// Called again with nothing changed, it changes nothing.
        public mutating func settle(_ fields: inout TaskFields, path: inout String, headingLine: inout Int?, today: Day, areas: [Target]) {
            for piece in read(fields.text, today: today, areas: areas).pieces where piece.hasWords {
                if let key = Self.field(piece.kind), fields[keyPath: key] == nil, given[keyPath: key] == piece.value { keep(piece, in: fields.text) }
            }
            let found = read(fields.text, today: today, areas: areas)
            // Scheduled is last: the form's own day is left off when it would fall after the task's due day.
            for (kind, key) in Self.keys {
                var value = found.value(kind) ?? start[keyPath: key]
                if kind == .scheduled, found.value(kind) == nil, let own = value.flatMap({ Day($0) }), let due = fields.due.flatMap({ Day($0) }), own > due { value = nil }
                if fields[keyPath: key] == given[keyPath: key] { fields[keyPath: key] = value }
                given[keyPath: key] = value
            }
            let next = found.value(.area).flatMap { id in areas.first { $0.id == id }?.path } ?? startPath
            if path == givenPath, path != next {
                path = next
                // A heading belongs to its note.
                headingLine = next == startPath ? startHeading : nil
            }
            givenPath = next
        }

        /// The task to write: [fields] with the read words out of its text; nil with no text left.
        public func task(_ fields: TaskFields, today: Day, areas: [Target]) -> TaskFields? {
            var fields = fields
            fields.text = read(fields.text, today: today, areas: areas).text
            return fields.text.isEmpty ? nil : fields
        }

        /// The form for one more task: an empty line, with the note and the
        /// created and scheduled days picked by hand kept, and all else as it started.
        public mutating func next(_ fields: inout TaskFields, path: inout String, headingLine: inout Int?, today: Day, areas: [Target]) {
            kept = Kept()
            fields.text = ""
            fields.due = given.due
            settle(&fields, path: &path, headingLine: &headingLine, today: today, areas: areas)
            var fresh = start
            fresh.text = ""
            fresh.created = fields.created
            fresh.scheduled = fields.scheduled
            fields = fresh
        }
    }
}
