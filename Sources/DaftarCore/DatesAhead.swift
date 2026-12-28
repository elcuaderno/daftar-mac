import Foundation

/// A day marked in a note where it is written: `[expires:: 2030-02-10
/// Residence card]`, `[yearly:: 1990-05-04 Sara's birthday]`, or a property
/// of the front matter with one of those names.
public struct MarkedDate: Sendable, Equatable, Hashable {
    public enum Kind: String, Sendable, CaseIterable {
        /// A day that comes once.
        case expires
        /// A day that comes again each year.
        case yearly
    }

    public var kind: Kind
    public var day: Day
    /// The label written in the field, else the heading it is under, else
    /// empty. Never the line's own words: beside the day of a document
    /// stands its number, and a label is shown on a locked screen.
    public var label: String
    /// The label is the field's own, not the heading.
    public var named: Bool
    /// Zero-based line in the file; 0 for a property.
    public var line: Int

    static let keys = Kind.allCases.map(\.rawValue)

    /// Every field of [line], which is outside comments and fenced code,
    /// at line [index] under [heading], the one above the line: a heading
    /// that holds a field is the field's line. One in a code span is text.
    static func fields(in line: String, at index: Int, heading: String) -> [MarkedDate] {
        guard line.hasMark("::") else { return [] }
        let found = InlineFields.find(line, keys: keys, every: true)
        guard !found.isEmpty else { return [] }
        let code = InlineCode.spans(in: line)
        // The heading as it reads, without a field of its own.
        let under = TaskText.plain(InlineFields.stripped(keys, from: heading)).trimmingCharacters(in: .whitespaces)
        return found.compactMap { field in
            guard let kind = Kind(rawValue: field.key), let value = field.value, !code.contains(where: { $0.contains(field.range.lowerBound) }),
                let day = Day(String(value.prefix(10))), value.count == 10 || value.dropFirst(10).first!.isWhitespace
            else { return nil }
            let label = value.dropFirst(10).trimmingCharacters(in: .whitespaces)
            return MarkedDate(kind: kind, day: day, label: label.isEmpty ? under : label, named: !label.isEmpty, line: index)
        }
    }

    /// The days the front matter gives in its own two properties.
    static func properties(_ front: FrontMatter) -> [MarkedDate] {
        Kind.allCases.compactMap { kind in
            front.values(kind.rawValue).first.flatMap(Day.init).map { MarkedDate(kind: kind, day: $0, label: "", named: false, line: 0) }
        }
    }

    /// The label as it is shown for the field in the note at [path]: its
    /// own, else the heading and the note's title, said once when they are one text.
    func shown(in path: String) -> String {
        if named { return label }
        let title = Vault.title(of: path)
        return label.isEmpty || label == title ? title : "\(label) · \(title)"
    }
}

/// Dates ahead (`docs/specs/dates-ahead.md` in daftar-linux): what expires
/// and what comes each year, gathered from every note into one list.
public struct DatesAhead: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public var path: String
        /// Zero-based line in the file.
        public var line: Int
        /// The day itself; a yearly one's next time.
        public var day: Day
        public var kind: MarkedDate.Kind
        public var label: String
        /// The years since a yearly day's own year; nil the first time and for a day that comes once.
        public var years: Int?
        public var id: String { "\(path):\(line):\(kind.rawValue):\(day):\(label)" }

        /// The label, with the years when there are some: `Sara's birthday · 36 years`.
        public var title: String { years.map { "\(label) · \(Spoken.count($0, "year"))" } ?? label }
    }

    /// One month of the page.
    public struct Month: Sendable, Equatable, Identifiable {
        /// `January 2027`.
        public var title: String
        public var entries: [Entry]
        public var id: String { title }
    }

    /// How many months ahead the page looks by default, and at most.
    public static let months = 12
    static let monthsRange = 1...120
    /// How near an expiry is named on Today.
    static let nearDays = 30

    /// The days gone by, the latest first.
    public var expired: [Entry] = []
    /// The days to come, the soonest first.
    public var ahead: [Entry] = []

    public var isEmpty: Bool { expired.isEmpty && ahead.isEmpty }

    /// `ahead.months` of [settings].
    public static func months(_ settings: ResolvedSettings) -> Int {
        settings.int("ahead.months").flatMap { monthsRange.contains($0) ? $0 : nil } ?? months
    }

    /// The days of [notes], each a path and its fields, up to [months] ahead of [today].
    public init(_ notes: some Sequence<(path: String, dates: [MarkedDate])>, today: Day, months: Int = Self.months) {
        let last = today.adding(months: months)
        for entry in Self.entries(notes, today: today) {
            if entry.day < today { expired.append(entry) } else if entry.day <= last { ahead.append(entry) }
        }
        ahead.sort(by: Self.sooner)
        expired.sort { $0.day != $1.day ? $0.day > $1.day : Self.sooner($0, $1) }
    }

    private static func sooner(_ a: Entry, _ b: Entry) -> Bool { (a.day, a.label, a.path, a.line) < (b.day, b.label, b.path, b.line) }

    private static func entries(_ notes: some Sequence<(path: String, dates: [MarkedDate])>, today: Day) -> [Entry] {
        notes.flatMap { path, dates in
            dates.map { field in
                let next = field.kind == .yearly ? next(field.day, from: today) : (day: field.day, years: nil)
                return Entry(path: path, line: field.line, day: next.day, kind: field.kind, label: field.shown(in: path), years: next.years)
            }
        }
    }

    /// When a yearly [day] comes next, [today] counting, and the years since
    /// it; its first time is its own year. 29 February is the 28th in a year without one.
    static func next(_ day: Day, from today: Day) -> (day: Day, years: Int?) {
        func time(_ year: Int) -> Day { Day.of(year: year, month: day.month, day: day.day) ?? Day(year: year, month: day.month, day: 28) }
        let first = max(day.year, today.year)
        let year = time(first) >= today ? first : first + 1
        return (time(year), year == day.year ? nil : year - day.year)
    }

    /// The days to come, by month.
    public var byMonth: [Month] {
        var months: [Month] = []
        for entry in ahead {
            let title = "\(Upcoming.months[entry.day.month - 1]) \(entry.day.year)"
            if months.last?.title == title {
                months[months.count - 1].entries.append(entry)
            } else {
                months.append(Month(title: title, entries: [entry]))
            }
        }
        return months
    }

    /// `today`, `tomorrow`, `in 59 days`, and from 60 days the whole months,
    /// `in 2 months`; a day gone by is `5 days ago`.
    public static func howFar(_ day: Day, today: Day) -> String {
        let days = today.days(to: day)
        guard days >= 60 else { return days < 0 ? Spoken.count(-days, "day") + " ago" : inDays(days) }
        var months = (day.year - today.year) * 12 + day.month - today.month
        if today.adding(months: months) > day { months -= 1 }
        return "in " + Spoken.count(months, "month")
    }

    /// `today`, `tomorrow` or `in N days`, however far.
    static func inDays(_ days: Int) -> String { days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days" }

    /// The entries Today names: what expires within 30 days, and what comes
    /// each year today or tomorrow.
    public func near(today: Day) -> [Entry] {
        ahead.filter { today.days(to: $0.day) <= ($0.kind == .expires ? Self.nearDays : 1) }
    }

    /// Today's line for [entry]: `Residence card, Alex expires in 25 days`.
    public static func line(_ entry: Entry, today: Day) -> String {
        let far = inDays(today.days(to: entry.day))
        return entry.kind == .expires ? "\(entry.label) expires \(far)" : "\(entry.title), \(far)"
    }

    /// What a rule with `ahead = [days]` says on [today]: the first three
    /// dates exactly that many days away, `Residence card in 14 days`; nil when there is none.
    public static func alert(_ notes: some Sequence<(path: String, dates: [MarkedDate])>, days: [Int], today: Day) -> String? {
        let found = entries(notes, today: today).filter { days.contains(today.days(to: $0.day)) }.sorted(by: sooner)
        return found.isEmpty ? nil : found.prefix(3).map { "\($0.label) \(inDays(today.days(to: $0.day)))" }.joined(separator: ", ")
    }
}

extension VaultIndex {
    /// The notes that mark a day, each with its path, but those [hidden].
    public func dates(hidden: (String) -> Bool = { _ in false }) -> [(path: String, dates: [MarkedDate])] {
        notes.values.compactMap { $0.parsed.dates.isEmpty || hidden($0.path) ? nil : ($0.path, $0.parsed.dates) }
    }
}
