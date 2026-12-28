import Foundation

/// The guided review (`docs/specs/guided-review.md` in daftar-linux): the
/// late tasks one at a time, each with one answer, then the week ahead.
/// Which tasks are late, what each answer writes, and where the review is.
/// Nothing is stored: an answered task is not late any more.
public enum GuidedReview {
    /// A task whose day passed.
    public struct Late: Sendable, Equatable, Identifiable {
        public var task: VaultTask
        /// Its 📅, else its ⏳.
        public var day: Day
        public var daysLate: Int
        /// Where it was when the review began, which names it when an edit moved its line.
        public var id: String

        /// A task this late is more often one to drop than one to move.
        public var isLong: Bool { daysLate >= GuidedReview.longLate }

        /// A repeating task needs a day to repeat from, so it has no Someday.
        public var repeats: Bool { task.task.recurring != nil }
    }

    /// From so many days late, the card says so in the warning colour.
    static let longLate = 30
    /// The days after today the lightest is one of.
    static let week = 6
    /// The most tasks of the week that may be priorities.
    public static let mostPriorities = 3

    /// The ones of [tasks], the task lists' own, to decide on [today], the
    /// oldest late day first; those of [shopping], the shopping list's
    /// note, are not. A box in a note that is no task file is a checklist
    /// item only while it has no day, and a late task has one.
    public static func late(_ tasks: some Sequence<VaultTask>, today: Day, statuses: TaskStatuses = .current, shopping: String? = nil) -> [Late] {
        tasks.compactMap { task in task.path == shopping ? nil : late(task, today: today, statuses: statuses) }
            .sorted { a, b in (a.day, a.task.path, a.task.task.line) < (b.day, b.task.path, b.task.task.line) }
    }

    /// [task] when it is late on [today] and to be decided: open, not under
    /// way or on hold, waiting on no one and with no reason written.
    static func late(_ task: VaultTask, today: Day, statuses: TaskStatuses) -> Late? {
        guard let text = task.task.day, text < today.description, statuses.type(task.task.status) == .todo, task.task.waiting == nil,
            task.task.reason == nil, let day = Day(text)
        else { return nil }
        return Late(task: task, day: day, daysLate: day.days(to: today), id: task.id)
    }

    /// Where [late], read when the review began, is in [text], its note's
    /// now: on its line, or the nearest line with the same task, which an
    /// answer or a sync moved. Nil when it is late no more, or not there.
    public static func find(_ late: Late, in text: String, today: Day, statuses: TaskStatuses = .current) -> Late? {
        let was = late.task.task
        // The parser's own reading, so a box in a code block is no task here either.
        let same = NoteParser.parse(text).tasks.compactMap { task -> Late? in
            guard task.text == was.text, var found = Self.late(VaultTask(path: late.task.path, task: task), today: today, statuses: statuses),
                found.day == late.day
            else { return nil }
            found.id = late.id
            return found
        }
        return same.min { abs($0.task.task.line - was.line) < abs($1.task.task.line - was.line) }
    }

    /// Of the six days after [today], the one that the fewest open ones of
    /// [tasks] are for; the earliest of those that are equal.
    public static func lightestDay(_ tasks: some Sequence<VaultTask>, today: Day, statuses: TaskStatuses = .current) -> Day {
        var counts: [String: Int] = [:]
        for task in tasks where task.task.isOpen(in: statuses) { if let day = task.task.day { counts[day, default: 0] += 1 } }
        let days = (1...week).map { today.adding(days: $0) }
        return days.min { (counts[$0.description] ?? 0, $0) < (counts[$1.description] ?? 0, $1) } ?? today
    }

    /// [raw] with its late day's field, the 📅 when it has one and else the
    /// ⏳, set to [day]; every other byte as it is.
    public static func moved(_ raw: String, to day: Day) -> String? {
        TaskLine.changingFields(raw) { body in
            TaskMetadata.setting("📅", to: day.description, in: body) ?? TaskMetadata.setting("⏳", to: day.description, in: body)
        }
    }

    /// [raw] without its ⏳ and its 📅; nil for a repeating task.
    public static func someday(_ raw: String) -> String? {
        guard TaskLine.fields(raw)?.recurring == nil else { return nil }
        return TaskLine.changingFields(raw) { TaskMetadata.removing(["⏳", "📅"], from: $0) }
    }

    // MARK: The week's priorities

    private static let high = ["⏫", "🔺"]

    public static func isPriority(_ task: VaultTask) -> Bool { task.task.priority.map(high.contains) ?? false }

    /// Whether one more task of [week], the week's own, may be a priority.
    public static func canChoose(_ week: some Sequence<VaultTask>) -> Bool {
        week.lazy.filter(isPriority).count < mostPriorities
    }

    /// [raw] with ⏫, in the place of the priority it has; or, to be one of
    /// the week's no more, without its ⏫ or 🔺.
    public static func chosen(_ raw: String, _ chosen: Bool) -> String? {
        TaskLine.changingFields(raw) { TaskMetadata.settingPriority(chosen ? "⏫" : nil, in: $0) }
    }

    // MARK: Where the review is

    public enum Answer: Sendable, Equatable { case moved, done, dropped, someday, skipped }

    /// One review: the late tasks as they were when it began, how far it
    /// is, and what each was answered.
    public struct Session: Sendable, Equatable {
        private var tasks: [Late]
        private var answers: [Answer?] = []
        /// The review shows the week ahead, before the last late task or after it.
        public var showsWeek: Bool

        public init(_ tasks: [Late]) {
            self.tasks = tasks
            showsWeek = tasks.isEmpty
        }

        /// The late task shown; nil when all of them had their turn.
        public var current: Late? { answers.count < tasks.count ? tasks[answers.count] : nil }

        public var total: Int { tasks.count }

        /// `3 of 41`: the tasks answered or passed, the one shown among them.
        public var place: (at: Int, of: Int) { (min(answers.count + 1, tasks.count), tasks.count) }

        /// The task shown is [late] now: an edit above it moved its line.
        public mutating func found(_ late: Late) {
            if answers.count < tasks.count { tasks[answers.count] = late }
        }

        /// The task shown was answered, or with nil had to be passed over.
        public mutating func answer(_ answer: Answer?) {
            guard current != nil else { return }
            answers.append(answer)
            if current == nil { showsWeek = true }
        }

        /// The task [id] was answered and the answer taken back: it is the one shown again.
        public mutating func undo(_ id: String) {
            guard let at = tasks.firstIndex(where: { $0.id == id }), at < answers.count else { return }
            // The ones after it that were answered or passed keep their answers and are not asked again.
            tasks.insert(tasks.remove(at: at), at: answers.count - 1)
            answers.remove(at: at)
            showsWeek = false
        }

        /// What Finish says: `3 moved, 1 done`, or `Nothing changed`.
        public var summary: String {
            let parts: [(Answer, String)] = [(.moved, "moved"), (.done, "done"), (.dropped, "dropped"), (.someday, "someday")]
            let said = parts.compactMap { answer, word in
                let count = answers.count { $0 == answer }
                return count > 0 ? "\(count) \(word)" : nil
            }
            return said.isEmpty ? "Nothing changed" : said.joined(separator: ", ")
        }
    }
}
