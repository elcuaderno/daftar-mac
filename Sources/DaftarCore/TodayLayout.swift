import Foundation

/// What the Today page draws, and in which order: the work first, then what
/// only informs. Pure, so the order and the chips under the date are one
/// rule with tests, not a view's `if`s.
public enum TodayLayout {
    /// A part of the page, in no order of its own: `sections` gives the order.
    public enum Section: String, Sendable, Hashable, CaseIterable {
        case timeline
        /// The one card drawn in place of Overdue, Due today and In progress when all three are empty.
        case calm
        case overdue, today, inProgress
        case meetings
        case slipped, waiting, upcoming
        case jobs, review, holidays
    }

    /// The sections that are lists of tasks: the ones the page's keys go through.
    public static let taskSections: Set<Section> = [.overdue, .today, .inProgress, .slipped, .waiting, .upcoming]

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

    /// The parts of the page, top to bottom. The day's shape first, then
    /// what must be done now; the list of meetings only when the timeline
    /// does not already say it, or when one can be joined from it (and
    /// never in a vault with no week notes at all); then
    /// the plans that slipped and what is ahead; what only informs last.
    /// The job search and the weekly review are always named: each draws
    /// nothing when it has nothing.
    public static func sections(_ counts: Counts) -> [Section] {
        var out: [Section] = []
        if counts.timeline { out.append(.timeline) }
        if counts.isCalm {
            out.append(.calm)
        } else {
            if counts.overdue > 0 { out.append(.overdue) }
            if counts.today > 0 { out.append(.today) }
            if counts.inProgress > 0 { out.append(.inProgress) }
        }
        if counts.calendar, !counts.timeline || counts.joinable > 0 { out.append(.meetings) }
        if counts.slipped > 0 { out.append(.slipped) }
        if counts.waiting > 0 { out.append(.waiting) }
        if counts.upcoming > 0 { out.append(.upcoming) }
        out += [.jobs, .review]
        if counts.holidays > 0 { out.append(.holidays) }
        return out
    }

    /// One chip under the date.
    public struct Chip: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable {
            case meetings, free, due, nothingDue, overdue, slipped, inProgress, done, cards
        }

        public var kind: Kind
        public var text: String
        /// The card a click on the chip goes to; nil for a chip that only says.
        public var target: Section?
        public var id: String { kind.rawValue }
    }

    /// The chips under the date. A count of none is left out, but for what
    /// is due: with nothing due and nothing overdue the chip says so.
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
        return out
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
