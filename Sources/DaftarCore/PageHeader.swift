import Foundation

/// What a work page counts, for the one line under its title
/// (`docs/specs/redesign.md` in daftar-linux, section 12.3).
public enum PageFacts: Sendable {
    /// [oldest]: the day of the oldest item's dated heading.
    case inbox(items: Int, oldest: Day?)
    /// [persian]: the Jalali date, when `appearance.persian_calendar` is on;
    /// [free]: the day's free time left from now, as the timeline writes it (`3h 30m`).
    case today(day: Day, persian: String?, meetings: Int, overdue: Int, due: Int, free: String?)
    case upcoming(tasks: Int)
    case ready(tasks: Int, notes: Int)
    case waiting(tasks: Int, people: Int)
    /// [allClosed]: Closed is on, every closed task and not only the last
    /// two weeks'; [note]: the one note chosen, by its title.
    case board(open: Int, closed: Int, allClosed: Bool, note: String?)
    case epics(open: Int, closed: Int)
    case jobSearch(going: Int, closed: Int, booked: Int)
    case weeklyReview(from: Day, to: Day, done: Int, cancelled: Int, overdue: Int)
    /// [session]: during a session, the card on screen and how many.
    case reviewCards(due: Int, total: Int, session: (at: Int, of: Int)?)
    case review(cards: Int, done: Int)
    case updates(notes: Int)
    /// The trackers asked for today, and how many of them are logged.
    case trackers(asked: Int, logged: Int)
    case datesAhead(ahead: Int, expired: Int)
    case shopping(toBuy: Int)
    /// The late task shown, of how many.
    case guidedReview(at: Int, of: Int)
    case weekAhead(tasks: Int, meetings: Int, time: String)
}

/// The line under a work page's title: parts joined by ` · `, each a count
/// and its noun, the noun singular for 1. A part whose count is 0 is left
/// out, but the first, which is always there.
public enum PageHeader {
    static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    /// Ready's facts from [work]: its tasks, and the notes they are in.
    public static func ready(_ work: WorkItems, today: Day) -> PageFacts {
        let groups = work.ready(today: today)
        return .ready(tasks: groups.reduce(0) { $0 + $1.tasks.count }, notes: Set(groups.map(\.path)).count)
    }

    /// Waiting's facts from [work]: its tasks, and the people other than `Someone`.
    public static func waiting(_ work: WorkItems) -> PageFacts {
        let groups = work.waiting()
        return .waiting(tasks: groups.reduce(0) { $0 + $1.tasks.count }, people: groups.filter { $0.who != "Someone" }.count)
    }

    /// `Mon 23 Nov`.
    static func short(_ day: Day) -> String {
        "\(RelativeDay.weekdays[day.weekdayFromMonday]) \(day.day) \(RelativeDay.months[day.month - 1])"
    }

    /// `Tuesday 1 December`.
    public static func long(_ day: Day) -> String {
        "\(weekdays[day.weekdayFromMonday]) \(day.day) \(Upcoming.months[day.month - 1])"
    }

    /// The summary of a page with [facts].
    public static func summary(_ facts: PageFacts) -> String {
        let count = { (n: Int, one: String) in Spoken.count(n, one) }
        // Each part with its count; the first is kept at 0.
        let parts: [(Int, String)]
        switch facts {
        case .inbox(let items, let oldest):
            parts = [(1, count(items, "item")), (oldest == nil ? 0 : 1, oldest.map { "oldest \(short($0))" } ?? "")]
        case .today(let day, let persian, let meetings, let overdue, let due, let free):
            parts = [
                (1, long(day) + (persian.map { " (\($0))" } ?? "")), (meetings, count(meetings, "meeting")), (overdue, "\(overdue) overdue"),
                (due, "\(due) due"), (free == nil ? 0 : 1, "free \(free ?? "")"),
            ]
        case .upcoming(let tasks):
            parts = [(1, count(tasks, "task") + " in 7 days")]
        case .ready(let tasks, let notes):
            parts = [(1, count(tasks, "task") + " to do now"), (notes, "in " + count(notes, "note"))]
        case .waiting(let tasks, let people):
            parts = [(1, count(tasks, "task") + " waiting"), (people, "on " + Spoken.count(people, "person", plural: "people"))]
        case .board(let open, let closed, let allClosed, let note):
            parts = [(1, "\(open) open"), (closed, allClosed ? "\(closed) closed" : "\(closed) closed in 14 days"), (note == nil ? 0 : 1, "in \(note ?? "")")]
        case .epics(let open, let closed):
            parts = [(1, "\(open) open"), (closed, "\(closed) closed")]
        case .jobSearch(let going, let closed, let booked):
            parts = [(1, "\(going) going"), (closed, "\(closed) closed"), (booked, "\(booked) booked in 14 days")]
        case .weeklyReview(let from, let to, let done, let cancelled, let overdue):
            let date = { (day: Day) in "\(day.day) \(RelativeDay.months[day.month - 1])" }
            parts = [(1, "\(date(from)) to \(date(to))"), (done, "\(done) done"), (cancelled, "\(cancelled) cancelled"), (overdue, "\(overdue) overdue")]
        case .reviewCards(let due, let total, let session):
            parts = session.map { [(1, "\($0.at) of \($0.of)")] } ?? [(1, "\(due) due"), (total, "\(total) in the vault")]
        case .review(let cards, let done):
            parts = [(1, count(cards, "card") + " due"), (done, "\(done) done this week")]
        case .updates(let notes):
            parts = [(1, notes == 1 ? "1 note changed since you read it" : "\(notes) notes changed since you read them")]
        case .trackers(let asked, let logged):
            parts = [(1, asked == 0 ? "none asked for today" : "\(logged) of \(asked) logged today")]
        case .datesAhead(let ahead, let expired):
            parts = [(1, count(ahead, "date") + " ahead"), (expired, "\(expired) expired")]
        case .shopping(let toBuy):
            parts = [(1, count(toBuy, "item") + " to buy")]
        case .guidedReview(let at, let of):
            parts = [(1, "\(at) of \(of)")]
        case .weekAhead(let tasks, let meetings, let time):
            parts = [(1, count(tasks, "task") + " today and in the next 7 days"), (meetings, count(meetings, "meeting") + (time.isEmpty ? "" : ", \(time)"))]
        }
        return parts.enumerated().filter { $0.offset == 0 || $0.element.0 > 0 }.map(\.element.1).joined(separator: " · ")
    }
}
