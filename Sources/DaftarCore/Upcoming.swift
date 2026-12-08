import Foundation

/// Upcoming: what comes in the next seven days (`docs/specs/redesign.md` in
/// daftar-linux, section 5). The open tasks whose day (📅, else ⏳) is from
/// tomorrow to the seventh day after today, one group a day. The overdue
/// and slipped tasks are Today's, so a task is never on both pages. A
/// repeating task is the occurrence its line writes; nothing is computed ahead.
public struct Upcoming: Sendable, Equatable {
    /// One day that has a task.
    public struct DayGroup: Sendable, Equatable, Identifiable {
        public var day: Day
        /// `Tomorrow`, else the weekday and the date: `Thursday, 3 December`.
        public var title: String
        /// The tasks with 📅 that day first, then those with only ⏳; then
        /// by priority, the note's path and the line.
        public var tasks: [VaultTask]
        public var id: Day { day }
    }

    /// The days that hold a task, in date order.
    public var days: [DayGroup] = []

    /// How many days after today the page reaches.
    public static let aheadDays = 7

    /// The open ones of [tasks] (as [statuses] type them) whose day is after
    /// [today] and no later than `aheadDays` after it.
    public init(_ tasks: some Sequence<VaultTask>, today: Day, statuses: TaskStatuses = .current) {
        let first = today.adding(days: 1).description, last = Self.lastDay(today).description
        let open = tasks.filter { task in
            guard !statuses.isClosed(task.task.status), let day = task.task.day else { return false }
            return day >= first && day <= last
        }
        // The keys worked out before the sort.
        let keyed = open.map { task in
            (task: task, day: task.task.day ?? "", undated: task.task.due == nil, rank: TaskBoard.rank(task.task.priority))
        }
        .sorted { a, b in
            if a.day != b.day { return a.day < b.day }
            if a.undated != b.undated { return !a.undated }
            if a.rank != b.rank { return a.rank < b.rank }
            if a.task.path != b.task.path { return a.task.path < b.task.path }
            return a.task.task.line < b.task.task.line
        }
        for entry in keyed {
            guard let day = Day(entry.day) else { continue }
            if let at = days.indices.last, days[at].day == day {
                days[at].tasks.append(entry.task)
            } else {
                days.append(DayGroup(day: day, title: Self.title(day, today: today), tasks: [entry.task]))
            }
        }
    }

    /// The last day Upcoming shows: the seventh after [today].
    public static func lastDay(_ today: Day) -> Day { today.adding(days: aheadDays) }

    static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// A day's title: `Tomorrow` the day after [today], else `Thursday, 3 December`.
    public static func title(_ day: Day, today: Day) -> String {
        day == today.adding(days: 1) ? "Tomorrow" : "\(weekdays[day.weekdayFromMonday]), \(day.day) \(months[day.month - 1])"
    }

    /// How many tasks the days hold.
    public var count: Int { days.reduce(0) { $0 + $1.tasks.count } }

    public var isEmpty: Bool { days.isEmpty }
}
