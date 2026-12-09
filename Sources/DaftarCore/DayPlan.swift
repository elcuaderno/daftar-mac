import Foundation

/// The `[plan]` settings of the vault (`docs/specs/day-planning.md` in
/// daftar-linux, 3.2): how long a task takes when it says nothing, the
/// minutes left free after a meeting, and the step a planned start is on.
public struct PlanSettings: Sendable, Equatable {
    /// Minutes, 5 to 480.
    public var length = 30
    /// Minutes, 0 to 60.
    public var buffer = 5
    /// One of `steps`.
    public var step = 15

    /// The steps a plan may take: each divides an hour.
    public static let steps = [5, 10, 15, 20, 30]

    public init(length: Int = 30, buffer: Int = 5, step: Int = 15) {
        self.length = length
        self.buffer = buffer
        self.step = step
    }

    /// The settings in use: a key left out, or out of its range, is the default.
    public init(settings: ResolvedSettings) {
        if let length = settings.int("plan.length"), (5...480).contains(length) { self.length = length }
        if let buffer = settings.int("plan.buffer"), (0...60).contains(buffer) { self.buffer = buffer }
        if let step = settings.int("plan.step"), Self.steps.contains(step) { self.step = step }
    }
}

/// How much of each area's hours a day has booked (2.3): one row per area
/// that has hours on the day or something booked on it, in the areas'
/// order, and No area last.
public struct DayBudget: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        /// The area's id; nil for No area.
        public var area: String?
        /// Minutes its meetings and timed tasks take, overlaps counted once.
        public var booked: Int
        /// Minutes of its hours on the day; nil with none.
        public var of: Int?
        public var id: String { area ?? "" }

        /// More is booked than its hours hold: written in red.
        public var over: Bool { of.map { booked > $0 } ?? false }

        /// `1h 15m of 3h`, or `1h` with no hours.
        public var said: String {
            let booked = Timeline.duration(booked)
            return of.map { "\(booked) of \(Timeline.duration($0))" } ?? booked
        }
    }

    public var rows: [Row]

    /// The rows of [timeline], whose items know their areas, under [focus]:
    /// with one, only its row.
    public init(_ timeline: Timeline, areas: Areas, focus: AreaScope? = nil) {
        func booked(_ area: String?) -> Int {
            Areas.joined(timeline.items.filter { $0.area == area }.map { $0.start..<$0.end }).reduce(0) { $0 + $1.count }
        }
        var rows: [Row] = []
        for area in areas.list {
            let hours = area.hours(on: timeline.day).reduce(0) { $0 + $1.count }
            let minutes = booked(area.id)
            if hours > 0 || minutes > 0 { rows.append(Row(area: area.id, booked: minutes, of: hours > 0 ? hours : nil)) }
        }
        let none = booked(nil)
        if none > 0 { rows.append(Row(area: nil, booked: none, of: nil)) }
        self.rows = focus.map { scope in rows.filter { scope.holds($0.area) } } ?? rows
    }
}

/// Plan Day (3): the day's tasks placed one by one, in their order, at the
/// earliest free start of their area's hours, and those that fit nowhere.
public enum DayPlan {
    /// A task and where the plan puts it, in minutes after midnight.
    public struct Placed: Sendable, Hashable, Identifiable {
        public var task: VaultTask
        public var start: Int
        public var end: Int
        public var id: String { task.id }

        public init(task: VaultTask, start: Int, end: Int) {
            self.task = task
            self.start = start
            self.end = end
        }
    }

    public struct Result: Sendable, Equatable {
        /// By start.
        public var placed: [Placed] = []
        /// In the plan's order.
        public var unfit: [VaultTask] = []
    }

    /// What Plan Day looks at (3.1) of [tasks], in the plan's order (3.3):
    /// the open tasks overdue on [day], due or scheduled on it, or under way.
    /// Left out: a task with a time (the plan goes around it), one on hold,
    /// waiting on someone or blocked by an open task ([openIDs], the `🆔`
    /// of the vault's open tasks), and one that starts after the day.
    public static func candidates(_ tasks: [VaultTask], day: Day, statuses: TaskStatuses = .current, openIDs: Set<String> = []) -> [VaultTask] {
        var seen = Set<String>()
        let kept = tasks.filter { isCandidate($0, day: day, statuses: statuses, openIDs: openIDs) && seen.insert($0.id).inserted }
        return ordered(kept, day: day, statuses: statuses)
    }

    /// Whether Plan Day on [day] places [task] (see `candidates`).
    public static func isCandidate(_ task: VaultTask, day: Day, statuses: TaskStatuses = .current, openIDs: Set<String> = []) -> Bool {
        let type = statuses.type(task.task.status)
        guard !type.isFinished, type != .nonTask, type != .onHold, task.task.waiting == nil else { return false }
        guard TaskTime.parse(task.task.text) == nil, task.task.dependsOn.allSatisfy({ !openIDs.contains($0) }) else { return false }
        if let start = task.task.start.flatMap(Day.init), start > day { return false }
        return type == .inProgress || task.task.day.flatMap(Day.init).map { $0 <= day } == true
    }

    /// [tasks] in the plan's order: by priority, under way first, overdue
    /// (the oldest first) before the day's own, a due date before a
    /// scheduled one, then by note and line.
    static func ordered(_ tasks: [VaultTask], day: Day, statuses: TaskStatuses) -> [VaultTask] {
        let keys = tasks.map { task -> (Int, Int, String, Int) in
            let late = task.task.day.flatMap(Day.init).flatMap { $0 < day ? $0.description : nil }
            return (TaskBoard.rank(task.task.priority), statuses.type(task.task.status) == .inProgress ? 0 : 1, late ?? "~",
                    task.task.due == nil ? 1 : 0)
        }
        return tasks.indices.sorted { i, j in
            let a = keys[i], b = keys[j]
            if a.0 != b.0 { return a.0 < b.0 }
            if a.1 != b.1 { return a.1 < b.1 }
            if a.2 != b.2 { return a.2 < b.2 }
            if a.3 != b.3 { return a.3 < b.3 }
            return (tasks[i].path, tasks[i].task.line) < (tasks[j].path, tasks[j].task.line)
        }.map { tasks[$0] }
    }

    /// [tasks], in the plan's order, placed on [timeline]'s day (3.4): each
    /// at the earliest multiple of the step, in its area's hours (or the
    /// working day), where its whole length is free of the meetings (each
    /// with the buffer after it), the timed tasks, the time before now and
    /// the tasks placed before it.
    /// - Parameters:
    ///   - timeline: the day built with every area's meetings and timed tasks.
    ///   - lengths: a length the person set, by task id; the setting else.
    ///   - area: the area of a task's note; nil for No area.
    public static func place(_ tasks: [VaultTask], on timeline: Timeline, areas: Areas, settings: PlanSettings = PlanSettings(),
                             lengths: [String: Int] = [:], area: (VaultTask) -> String? = { _ in nil }) -> Result {
        let step = max(1, settings.step)
        func rounded(_ minute: Int) -> Int { (minute + step - 1) / step * step }
        var taken = timeline.items.map { item in item.start..<(item.meeting == nil ? item.end : min(1440, item.end + settings.buffer)) }
        if let now = timeline.now { taken.append(0..<rounded(now)) }
        var result = Result()
        for task in tasks {
            let length = lengths[task.id] ?? settings.length
            let own = area(task).flatMap(areas.area).flatMap { $0.hours.isEmpty ? nil : $0 }
            let hours = own?.hours(on: timeline.day) ?? timeline.workingDay
            var found: Int?
            search: for range in hours {
                var start = rounded(range.lowerBound)
                while start + length <= range.upperBound {
                    if let clash = taken.first(where: { $0.overlaps(start..<(start + length)) }) {
                        start = rounded(clash.upperBound)
                        continue
                    }
                    found = start
                    break search
                }
            }
            guard let start = found else {
                result.unfit.append(task)
                continue
            }
            taken.append(start..<(start + length))
            result.placed.append(Placed(task: task, start: start, end: start + length))
        }
        result.placed.sort { ($0.start, $0.end) < ($1.start, $1.end) }
        return result
    }
}
