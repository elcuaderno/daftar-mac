import Foundation

/// A notification the person defines: at a time of the day, a note that has
/// no heading for today rings (`docs/specs/notification-rules.md` in
/// daftar-linux). A rule is a `[notifications.rules.<id>]` section of the
/// settings, so a vault's `.daftar.toml` can carry it to every device:
///
/// ```toml
/// [notifications.rules.diary]
/// note = "Diet/Diary.md"
/// heading = "D MMM YYYY · dddd"
/// at = "21:00"
/// ```
///
/// Two more kinds ring on other conditions (`docs/specs/more-vault-settings.md`,
/// section 5): `query`, a Tasks query that has open tasks, and `quiet_days`,
/// a note that has not changed for that many days. A fourth, `tonight = true`
/// (`docs/specs/tonights-read.md`), rings with the note to read tonight; a
/// fifth, `tracker`, when nothing is logged (`docs/specs/trackers.md`); and
/// a sixth, `ahead`, some days before a date (`docs/specs/dates-ahead.md`).
/// `days` keeps any rule to some days of the week.
public struct NotificationRule: Sendable, Equatable {
    /// The section every rule is under, with its id after the dot.
    static let section = "notifications.rules"

    /// The keys of a rule, and what a vault's value of each must be.
    static let kinds: [String: ResolvedSettings.Kind] = [
        "note": .path, "heading": .text, "at": .clock, "title": .text, "message": .text,
        "days": .strings, "query": .strings, "quiet_days": .int(1...3650), "tonight": .bool,
        "tracker": .name, "ahead": .strings,
    ]

    /// What makes a rule ring.
    public enum Kind: Sendable, Equatable {
        /// The note has no heading for the day.
        case heading
        /// The query, Tasks lines, has one or more open tasks.
        case query([String])
        /// The note has not changed for this many days.
        case quiet(Int)
        /// There is a note to read tonight.
        case tonight
        /// Nothing is logged for the tracker of this id, on a day it is asked for.
        case tracker(String)
        /// A date marked in a note is one of these numbers of days away.
        case ahead([Int])
    }

    /// The names of the days in `days`, Monday first.
    static let dayNames = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    public var id: String
    /// The note's path in the vault; empty for a rule of a kind that names none.
    public var note: String
    /// A moment.js format of the day's heading.
    public var heading: String
    /// The time of the check on the wall clock, in minutes after midnight.
    public var at: Int
    public var title: String?
    public var message: String?
    public var kind: Kind = .heading
    /// The days of the week it rings on, 0 for Monday; nil for every day.
    public var days: Set<Int>?

    public init(id: String, note: String, heading: String, at: Int, title: String? = nil, message: String? = nil, kind: Kind = .heading, days: Set<Int>? = nil) {
        self.id = id
        self.note = note
        self.heading = heading
        self.at = at
        self.title = title
        self.message = message
        self.kind = kind
        self.days = days
    }

    /// The rules [settings] set, the vault's first, each in the order its
    /// file writes them. A rule that lacks a key it needs, or has one that
    /// does not fit, is left out; [root] is the vault, whose `note` must stay in it.
    public static func all(_ settings: ResolvedSettings, root: URL? = nil) -> [NotificationRule] {
        var ids: [String] = []
        for key in settings.orderedKeys {
            if let (id, _) = split(key), !ids.contains(id) { ids.append(id) }
        }
        return ids.compactMap { read(settings, id: $0, root: root) }
    }

    private static func read(_ settings: ResolvedSettings, id: String, root: URL?) -> NotificationRule? {
        func key(_ name: String) -> String? { settings.string("\(section).\(id).\(name)") }
        func oneLine(_ text: String) -> Bool { !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
        func said(_ name: String) -> String? { key(name).flatMap { !$0.trimmingCharacters(in: .whitespaces).isEmpty && oneLine($0) ? $0 : nil } }
        let name = { (key: String) in "\(section).\(id).\(key)" }
        guard let at = key("at").flatMap(minutes) else { return nil }
        // Exactly one of what makes it ring.
        let present = ["heading", "query", "quiet_days", "tonight", "tracker", "ahead"].filter { settings[name($0)] != nil }
        guard present.count == 1 else { return nil }
        var days: Set<Int>?
        if settings[name("days")] != nil {
            guard let named = settings.strings(name("days")).flatMap(weekdays) else { return nil }
            days = named
        }
        let note = said("note")?.trimmingCharacters(in: .whitespaces)
        let title = said("title"), message = said("message")
        switch present[0] {
        case "query":
            guard let lines = settings.strings(name("query")), !lines.isEmpty, lines.allSatisfy(oneLine) else { return nil }
            return NotificationRule(id: id, note: "", heading: "", at: at, title: title, message: message, kind: .query(lines), days: days)
        case "tonight":
            guard settings.bool(name("tonight")) == true else { return nil }
            return NotificationRule(id: id, note: "", heading: "", at: at, title: title, message: message, kind: .tonight, days: days)
        case "tracker":
            guard let tracker = said("tracker")?.trimmingCharacters(in: .whitespaces) else { return nil }
            return NotificationRule(id: id, note: "", heading: "", at: at, title: title, message: message, kind: .tracker(tracker), days: days)
        case "ahead":
            let words = settings.strings(name("ahead")) ?? [], ahead = words.compactMap(daysAhead)
            guard !ahead.isEmpty, ahead.count == words.count else { return nil }
            return NotificationRule(id: id, note: "", heading: "", at: at, title: title, message: message, kind: .ahead(ahead), days: days)
        case "quiet_days":
            guard let note, Vault.holds(note, in: root), let count = settings.int(name("quiet_days")), (1...3650).contains(count) else { return nil }
            return NotificationRule(id: id, note: note, heading: "", at: at, title: title, message: message, kind: .quiet(count), days: days)
        default:
            guard let note, Vault.holds(note, in: root), let heading = said("heading") else { return nil }
            return NotificationRule(id: id, note: note, heading: heading, at: at, title: title, message: message, days: days)
        }
    }

    /// The days [words] name, 0 for Monday; nil when there is none, or one is no day.
    static func weekdays(_ words: [String]) -> Set<Int>? {
        let found = words.compactMap { dayNames.firstIndex(of: $0.lowercased()) }
        return found.isEmpty || found.count != words.count ? nil : Set(found)
    }

    /// One text of `ahead`: a whole number of days, 0 to 3650.
    private static func daysAhead(_ word: String) -> Int? {
        let word = word.trimmingCharacters(in: .whitespaces)
        guard word.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let days = Int(word), days <= 3650 else { return nil }
        return days
    }

    /// The id and the key's name in [key], `<section>.<id>.<name>`: a rule's,
    /// or a tracker's; nil for any other key and for an id with a character
    /// other than a letter, a digit, `_` or `-`.
    static func split(_ key: String, section: String = Self.section) -> (id: String, name: String)? {
        guard key.hasPrefix(section + ".") else { return nil }
        let rest = key.dropFirst(section.count + 1)
        guard let dot = rest.lastIndex(of: ".") else { return nil }
        let id = rest[..<dot]
        guard !id.isEmpty, id.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-") })
        else { return nil }
        return (String(id), String(rest[rest.index(after: dot)...]))
    }

    /// `HH:MM` in minutes after midnight, or nil.
    static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isASCII) }),
            let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute)
        else { return nil }
        return hour * 60 + minute
    }

    /// The heading [day] should have: the format with the time at 00:00.
    public func expected(_ day: Day) -> String {
        MomentFormat.format(heading, day)
    }

    /// Whether [text], the note's, has no heading for [day]: none whose
    /// text, trimmed, starts with the expected one. A note that is not
    /// there is nil, and has none.
    public func isMissing(text: String?, day: Day) -> Bool {
        guard let text else { return true }
        let expected = expected(day)
        return !NoteParser.parse(text).headings.contains { $0.text.trimmingCharacters(in: .whitespaces).hasPrefix(expected) }
    }

    /// The alert's title: the rule's with no Markdown marks, else the kind's own (a query's "Tasks"), else the note's name.
    public var alertTitle: String {
        if let title { return TaskText.plain(title) }
        if case .query = kind { return "Tasks" }
        if kind == .tonight { return "Tonight's read" }
        if case .ahead = kind { return "Dates ahead" }
        let name = note.split(separator: "/").last.map(String.init) ?? note
        return name.hasSuffix(".md") ? String(name.dropLast(3)) : name
    }

    /// The alert's body on [day]: the rule's message, else what is missing.
    public func body(_ day: Day) -> String {
        message.map(TaskText.plain) ?? "No heading for today yet: \(expected(day))"
    }

    /// A query rule's body: `N tasks: ` and the first three tasks' text, as
    /// the digest writes them ([texts], plain already), joined with `, `.
    public func body(tasks texts: [String]) -> String {
        message.map(TaskText.plain) ?? "\(texts.count) tasks: " + texts.prefix(3).joined(separator: ", ")
    }

    /// A quiet rule's body: how many days the note has not changed, or, with
    /// nil, that the note is not there.
    public func body(quietFor days: Int?) -> String {
        message.map(TaskText.plain) ?? days.map { "No change for \($0) days" } ?? "No such note: \(note)"
    }

    /// A tonight rule's body: the title of the note to read and its minutes.
    public func body(tonight note: TonightsNote) -> String {
        message.map(TaskText.plain) ?? "\(note.title) · \(note.minutes) min"
    }

    /// Whether it says something else, or rings again, with no change of the vault: the plan is made again each day.
    public var turnsDaily: Bool {
        switch kind {
        case .tonight, .tracker, .ahead: true
        case .heading, .query, .quiet: false
        }
    }

    /// A tracker rule's alert for [tracker] on [day], when nothing is logged
    /// in [text], its note's; nil when it does not ring.
    public func alert(tracker: Tracker, text: String?, day: Day) -> (title: String, body: String)? {
        guard tracker.isAsked(on: day), tracker.entry(in: text, on: day) == nil else { return nil }
        return (title == nil ? tracker.name : alertTitle, message.map(TaskText.plain) ?? "Nothing logged today.")
    }

    /// An ahead rule's body on [day]: the first three of [dates] (the notes
    /// that mark a day) that are as many days away as it says; nil when none is.
    public func body(ahead dates: [(path: String, dates: [MarkedDate])], day: Day) -> String? {
        guard case .ahead(let days) = kind, let found = DatesAhead.alert(dates, days: days, today: day) else { return nil }
        return message.map(TaskText.plain) ?? found
    }

    /// Whether the rule rings on [day]'s day of the week.
    public func ringsOn(_ day: Day) -> Bool { days?.contains(day.weekdayFromMonday) ?? true }

    /// The open tasks of [index] a query rule's query finds on [today], in the
    /// query's order; none for a rule of another kind.
    public func tasks(in index: VaultIndex, today: Day) -> [VaultTask] {
        guard case .query(let lines) = kind else { return [] }
        let query = TasksQuery.parse(lines.joined(separator: "\n"))
        let statuses = index.statuses
        return query.run(index.tasksInOrder, today: today) { QueryTask($0, statuses: statuses) }
            .filter { !statuses.isClosed($0.task.status) }
    }

    /// For a quiet rule, the whole days from the note's last change
    /// ([changed], nil for a note that is not there) to [day]; nil when that
    /// is fewer than its `quiet_days`, so it does not ring. A note that is not
    /// there rings, which also tells of a wrong path.
    public func quietDays(lastChange changed: Date?, day: Day, calendar: Calendar = .current) -> Int? {
        guard case .quiet(let least) = kind else { return nil }
        guard let changed else { return least }
        let from = Day(date: changed, in: calendar.timeZone)
        let count = Day.utc.dateComponents([.day], from: from.date, to: day.date).day ?? 0
        return count >= least ? count : nil
    }

    /// The alert's identifier, the same every day, so a day's alert replaces the day before's.
    public var alertId: String { "rule.\(id)" }

    /// When the alert next rings after [now] in [calendar], and the day it
    /// is about: today at `at` while that is ahead and the note lacks
    /// today's heading, else tomorrow at `at`; nil when that day's heading
    /// is there already. [text] reads the note.
    public func next(now: Date, calendar: Calendar = .current, text: String?) -> (at: Date, day: Day)? {
        next(now: now, calendar: calendar) { isMissing(text: text, day: $0) }
    }

    /// When the alert next rings after [now], on a day of its `days`, and
    /// the day it is about: today at `at` while that is ahead and [due] says
    /// it rings that day, else tomorrow at `at` the same way.
    public func next(now: Date, calendar: Calendar = .current, due: (Day) -> Bool) -> (at: Date, day: Day)? {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        for date in [now, tomorrow].compactMap({ calendar.date(bySettingHour: at / 60, minute: at % 60, second: 0, of: $0) }) where date > now {
            let day = Day(date: date, in: calendar.timeZone)
            // A day whose heading is there needs no alert; tomorrow's is asked only when today's is past or written.
            if ringsOn(day), due(day) { return (date, day) }
        }
        return nil
    }
}
