import Foundation

/// What the Today page draws, and in which order: the work first, then what
/// only informs. Pure, so the order and the chips under the date are one
/// rule with tests, not a view's `if`s. The short Today of the redesign
/// (`docs/specs/redesign.md` in daftar-linux, section 7) is the default;
/// `[today] layout = "full"` keeps every section, as macOS 0.32.2 drew it.
public enum TodayLayout {
    /// `[today] layout`.
    public enum Layout: String, Sendable, Equatable {
        case short, full

        /// The value of `today.layout`: `full` is full, anything else short.
        public init(setting: String?) { self = setting == "full" ? .full : .short }
    }

    /// A part of the page, in no order of its own: `sections` gives the order.
    public enum Section: String, Sendable, Hashable, CaseIterable {
        case timeline
        /// The one card drawn in place of Do today (or, full, of Overdue,
        /// Due today and In progress) when it is empty.
        case calm
        /// The short layout's one list: the overdue, the day's own and the ones under way.
        case doToday
        /// The short layout's card of what slipped and what waits.
        case slippedWaiting
        /// The short layout's row of links at the bottom: the weekly review and the holidays ahead.
        case links
        case overdue, today, inProgress
        case meetings
        case slipped, waiting, upcoming
        case jobs, review, holidays
        /// The trackers asked for today (`docs/specs/trackers.md`).
        case trackers
        /// What expires soon and what comes each year (`docs/specs/dates-ahead.md`).
        case dates
        /// The note to read tonight (`docs/specs/tonights-read.md`, 4.1).
        case tonight
    }

    /// The sections that are lists of tasks: the ones the page's keys go through.
    public static let taskSections: Set<Section> = [.doToday, .slippedWaiting, .overdue, .today, .inProgress, .slipped, .waiting, .upcoming]

    /// The numbers the page is laid out from.
    public struct Counts: Sendable, Equatable {
        /// Whether the day has a timeline: a week note for it, or a task with a time.
        public var timeline = false
        public var meetings = 0
        /// The meetings with a link to join that have not ended.
        public var joinable = 0
        /// The day's free time as the week note says it, `3h 30m`.
        public var free: String?
        public var overdue = 0
        public var today = 0
        public var inProgress = 0
        public var slipped = 0
        public var waiting = 0
        public var upcoming = 0
        public var doneThisWeek = 0
        /// The holidays and feasts ahead that the page lists.
        public var holidays = 0
        /// The drill's cards that are due.
        public var cards = 0
        /// The vault has a folder of week notes (`CalendarWeek.folder`). With
        /// none, a list of meetings would only say there is no week note.
        public var calendar = true
        /// The vault has applications, and the focus shows the job search
        /// (`showsJobs`): the job search's part is drawn.
        public var jobs = true
        /// The trackers asked for today, and the dates near enough to name.
        public var trackers = 0
        public var dates = 0
        /// The minutes tonight's read takes; nil when the page names no note.
        public var tonight: Int?

        public init() {}

        /// The counts of [groups], with nothing of the calendar.
        public init(_ groups: TaskLists.Groups) {
            overdue = groups.overdue.count
            today = groups.today.count
            inProgress = groups.inProgress.count
            slipped = groups.slipped.count
            waiting = groups.waiting.count
            upcoming = groups.upcoming.count
            doneThisWeek = groups.doneThisWeek
        }

        /// Nothing has a deadline now and nothing is under way.
        public var isCalm: Bool { overdue == 0 && today == 0 && inProgress == 0 }
    }

    /// The parts of the page, top to bottom, for [layout].
    ///
    /// Short (section 7.1): now (the timeline with the meetings in it, or
    /// the meetings alone in a vault with week notes and no timeline), Do
    /// today or the calm card, the job search, Slipped and waiting when
    /// either has a task, and the links. The trackers of the day follow Do
    /// today; tonight's read and the dates near stand over the links, each
    /// when there is one.
    ///
    /// Full: the day's shape first, then what must be done now; the list of
    /// meetings only when the timeline does not already say it, or when one
    /// can be joined from it (and never in a vault with no week notes at
    /// all); then the plans that slipped and what is ahead; what only
    /// informs last. The weekly review is always named: it draws nothing
    /// when it has nothing.
    public static func sections(_ counts: Counts, layout: Layout = .short) -> [Section] {
        var out: [Section] = []
        switch layout {
        case .short:
            if counts.timeline {
                out.append(.timeline)
            } else if counts.calendar {
                out.append(.meetings)
            }
            out.append(counts.isCalm ? .calm : .doToday)
            if counts.trackers > 0 { out.append(.trackers) }
            if counts.jobs { out.append(.jobs) }
            if counts.slipped + counts.waiting > 0 { out.append(.slippedWaiting) }
            if counts.tonight != nil { out.append(.tonight) }
            if counts.dates > 0 { out.append(.dates) }
            out.append(.links)
        case .full:
            if counts.timeline { out.append(.timeline) }
            if counts.isCalm {
                out.append(.calm)
            } else {
                if counts.overdue > 0 { out.append(.overdue) }
                if counts.today > 0 { out.append(.today) }
                if counts.inProgress > 0 { out.append(.inProgress) }
            }
            if counts.trackers > 0 { out.append(.trackers) }
            if counts.calendar, !counts.timeline || counts.joinable > 0 { out.append(.meetings) }
            if counts.slipped > 0 { out.append(.slipped) }
            if counts.waiting > 0 { out.append(.waiting) }
            if counts.upcoming > 0 { out.append(.upcoming) }
            if counts.jobs { out.append(.jobs) }
            if counts.tonight != nil { out.append(.tonight) }
            if counts.dates > 0 { out.append(.dates) }
            out.append(.review)
            if counts.holidays > 0 { out.append(.holidays) }
        }
        return out
    }

    /// One chip under the date.
    public struct Chip: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable {
            case meetings, free, due, nothingDue, overdue, slipped, inProgress, done, cards, waiting, tonight
        }

        public var kind: Kind
        public var text: String
        /// The card a click on the chip goes to; nil for a chip that only says.
        public var target: Section?
        public var id: String { kind.rawValue }
    }

    /// The chips under the summary of the short layout (section 7.4),
    /// each left out at 0: what is under way and not overdue or due
    /// ([inProgress]), what slipped, what waits, the cards due, and the
    /// minutes of tonight's read; today's holidays follow them, drawn by the page.
    public static func chips(inProgress: Int, slipped: Int, waiting: Int, cards: Int, tonight: Int? = nil) -> [Chip] {
        var out: [Chip] = []
        if inProgress > 0 { out.append(Chip(kind: .inProgress, text: "\(inProgress) in progress", target: .doToday)) }
        if slipped > 0 { out.append(Chip(kind: .slipped, text: "\(slipped) slipped", target: .slippedWaiting)) }
        if waiting > 0 { out.append(Chip(kind: .waiting, text: "\(waiting) waiting", target: .slippedWaiting)) }
        if cards > 0 { out.append(Chip(kind: .cards, text: Spoken.count(cards, "card") + " due")) }
        if let tonight { out.append(tonightChip(tonight)) }
        return out
    }

    /// The chip that goes to tonight's read, which takes [minutes].
    private static func tonightChip(_ minutes: Int) -> Chip {
        Chip(kind: .tonight, text: "Tonight's read · \(minutes) min", target: .tonight)
    }

    /// The chips under the date of the full layout. A count of none is left
    /// out, but for what is due: with nothing due and nothing overdue the chip says so.
    public static func chips(_ counts: Counts) -> [Chip] {
        var out: [Chip] = []
        if counts.meetings > 0 { out.append(Chip(kind: .meetings, text: Spoken.count(counts.meetings, "meeting"), target: counts.timeline ? .timeline : .meetings)) }
        if let free = counts.free, !free.isEmpty { out.append(Chip(kind: .free, text: "free \(free)")) }
        if counts.today > 0 {
            out.append(Chip(kind: .due, text: "\(counts.today) due", target: .today))
        } else if counts.overdue == 0 {
            out.append(Chip(kind: .nothingDue, text: "Nothing due"))
        }
        if counts.overdue > 0 { out.append(Chip(kind: .overdue, text: "\(counts.overdue) overdue", target: .overdue)) }
        if counts.slipped > 0 { out.append(Chip(kind: .slipped, text: "\(counts.slipped) slipped", target: .slipped)) }
        if counts.inProgress > 0 { out.append(Chip(kind: .inProgress, text: "\(counts.inProgress) in progress", target: .inProgress)) }
        if counts.doneThisWeek > 0 { out.append(Chip(kind: .done, text: "\(counts.doneThisWeek) done this week")) }
        if counts.cards > 0 { out.append(Chip(kind: .cards, text: Spoken.count(counts.cards, "card") + " due")) }
        if let tonight = counts.tonight { out.append(tonightChip(tonight)) }
        return out
    }

    /// What the page's summary line says already (section 7.4): the
    /// meetings, the overdue, the due and the free time.
    public static let saidBySummary: Set<Chip.Kind> = [.meetings, .free, .due, .overdue]

    /// The full layout's chips under the summary: [chips] less what the
    /// summary says, so no count is on the page twice.
    public static func chipsBesideSummary(_ counts: Counts) -> [Chip] {
        chips(counts).filter { !saidBySummary.contains($0.kind) }
    }

    /// The one line of the calm card: what comes next, else what was done,
    /// else that the week is clear.
    public static func next(_ groups: TaskLists.Groups, today: Day) -> String {
        if let first = groups.upcoming.first, let day = first.task.day.flatMap(Day.init) {
            return "Next: \(TaskText.plain(first.task.text)), \(RelativeDay.label(day, today: today))"
        }
        if groups.doneThisWeek > 0 { return "\(groups.doneThisWeek) done this week" }
        return "No task has a day in the next week."
    }

    // MARK: The short layout's parts

    /// What Slipped and waiting shows of a group before `Show all N`.
    public static let slippedShown = 5
    /// What Do today shows before `Show all N`, as Linux's `SHOWN`: a page of
    /// thousands of late tasks costs what it shows, not what it holds.
    public static let doTodayShown = 50

    /// The first [shown] of [all] (a group of Slipped and waiting, or Do
    /// today with `doTodayShown`), and how many it keeps back: none when [whole].
    public static func firstRows<Item>(_ all: [Item], whole: Bool, shown: Int = slippedShown) -> (shown: [Item], hidden: Int) {
        if whole || all.count <= shown { return (all, 0) }
        return (Array(all.prefix(shown)), all.count - shown)
    }

    /// The weekly review's link: `Weekly review · 21 to 27 Nov`, `28 Nov to 4 Dec` across months.
    public static func reviewLink(from: Day, to: Day) -> String {
        let months = RelativeDay.months
        let span = from.month == to.month && from.year == to.year
            ? "\(from.day) to \(to.day) \(months[to.month - 1])"
            : "\(from.day) \(months[from.month - 1]) to \(to.day) \(months[to.month - 1])"
        return "Weekly review · \(span)"
    }

    /// The days after today the holidays link looks.
    public static let holidayDays = 45

    /// The holidays link: the first of [ahead] (the holidays and feasts after
    /// today, in date order, by their titles) as `Next holiday: Constitution
    /// Day, Sun 6 Dec`, with `+N` for the others; nil when there are none.
    public static func holidayLink(_ ahead: [(day: Day, title: String)]) -> String? {
        guard let first = ahead.first else { return nil }
        let day = "\(RelativeDay.weekdays[first.day.weekdayFromMonday]) \(first.day.day) \(RelativeDay.months[first.day.month - 1])"
        return "Next holiday: \(first.title), \(day)" + (ahead.count > 1 ? " +\(ahead.count - 1)" : "")
    }

    /// Today's part of the job search (section 7.1, part 4).
    public enum JobPart: Sendable, Equatable {
        /// The next booked event, and how many more are booked.
        case next(JobApplication, more: Int)
        /// The vault has applications, and none is booked.
        case nothingBooked
    }

    /// The job search's part from [now] on; nil when the vault has no application.
    public static func jobPart(_ jobs: JobSearch, now: LocalTime) -> JobPart? {
        guard !jobs.applications.isEmpty else { return nil }
        let ahead = jobs.upcoming(now: now)
        guard let first = ahead.first else { return .nothingBooked }
        return .next(first, more: ahead.count - 1)
    }

    /// Whether the job search's part is shown under [focus]: with none, or
    /// with the area that takes the job search ([jobsArea]).
    public static func showsJobs(focus: AreaScope?, jobsArea: String?) -> Bool {
        switch focus {
        case nil: true
        case .area(let id)?: id == jobsArea
        case .none?: false
        }
    }

    /// The holidays the card shows before it is asked for all of them.
    public static let holidaysShown = 3

    /// The first of [all] the card shows, and how many it keeps back: none when [whole].
    public static func holidays<Item>(_ all: [Item], whole: Bool) -> (shown: [Item], hidden: Int) {
        if whole || all.count <= holidaysShown { return (all, 0) }
        return (Array(all.prefix(holidaysShown)), all.count - holidaysShown)
    }
}

/// Boxes put in rows that wrap: each row holds what fits the width, and an
/// item wider than the width has a row of its own. The math of a wrapping
/// row of chips, with no view in it.
public enum Flow {
    public struct Size: Sendable, Equatable {
        public var width: Double
        public var height: Double
        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    public struct Placement: Sendable, Equatable {
        /// Each item's top left corner, in the order given.
        public var origins: [Size]
        /// The widest row, and the height of all rows with the spacing between them.
        public var size: Size
        /// How many rows there are.
        public var rows: Int
    }

    public static func place(_ sizes: [Size], width: Double, spacing: Double = 8, lineSpacing: Double = 8) -> Placement {
        var origins: [Size] = []
        var x = 0.0, y = 0.0, rowHeight = 0.0, widest = 0.0, rows = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                y += rowHeight + lineSpacing
                x = 0
                rowHeight = 0
            }
            if x == 0 { rows += 1 }
            origins.append(Size(width: x, height: y))
            widest = max(widest, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return Placement(origins: origins, size: Size(width: widest, height: sizes.isEmpty ? 0 : y + rowHeight), rows: rows)
    }
}
