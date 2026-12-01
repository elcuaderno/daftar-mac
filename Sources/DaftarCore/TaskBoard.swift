import Foundation

/// The vault's tasks as a board: columns by status, by day or by file. A card
/// dropped on a status or a day column changes that task's line, and only it:
/// to done the task is ticked as a click ticks it, with its `✅` date and,
/// for a recurring one, the next occurrence.
public enum TaskBoard {
    public enum Grouping: String, CaseIterable, Sendable, Codable {
        case status, day, file, project
    }

    /// What a column writes on a task dropped on it.
    public enum Drop: Sendable, Hashable {
        /// The status, and the reason it is given with: a card dropped on
        /// Cancelled is asked for one first.
        case status(Character, reason: String? = nil)
        /// An `ON_HOLD` status, and who the task waits for, asked at the
        /// drop; nil for no one (`docs/specs/work-items.md`, 4.3).
        case waiting(Character, who: String? = nil)
        /// The day the card is filed by, its due date or else its scheduled
        /// one, set to this; nil takes both away. A task with no date gets a due one.
        case due(String?)
        /// The Tasks plugin's Postpone: see `TaskLine.postponed`.
        case postpone(TaskLine.Postpone)
    }

    public struct Column: Sendable, Identifiable, Equatable {
        public var id: String
        public var title: String
        public var tasks: [VaultTask]
        /// Nil for a column nothing can be dropped on, as Overdue.
        public var drop: Drop?
        /// Why a card dropped here stays where it was, for a column that takes no drop.
        public var refuses: String?

        public init(id: String, title: String, tasks: [VaultTask], drop: Drop?, refuses: String? = nil) {
            self.id = id
            self.title = title
            self.tasks = tasks
            self.drop = drop
            self.refuses = drop == nil ? refuses : nil
        }
    }

    /// What a column that takes no drop says to a card dragged over it.
    public enum Refusal {
        public static let overdue = "A task is overdue by its date: drop it on a day instead"
        public static let slipped = "A plan slipped by its date: drop it on a day instead"
        public static let later = "Pick the day in Edit Task"
        public static let grouping = "Group by Status or Day to move a card"
    }

    /// The columns worth drawing: every one that holds a task or takes a
    /// drop. An empty Overdue, Slipped or Later goes, while To Do, Done,
    /// Today and the vault's own statuses stay as places to drop on. No
    /// task is ever left out by it.
    public static func visible(_ columns: [Column]) -> [Column] {
        columns.filter { !$0.tasks.isEmpty || $0.drop != nil }
    }

    /// The board of [tasks]. Done and cancelled tasks show when they closed
    /// within [closedWithin] days, or all of them when it is nil. A status
    /// goes to the column of its type, but a status under way that the
    /// vault named itself has a column of its own after In Progress, so
    /// `[r]` "In Review" is seen apart from `[/]`; a non-task is on no column.
    /// A Waiting column stands before Done when the vault has an `ON_HOLD` status.
    public static func columns(_ tasks: [VaultTask], by grouping: Grouping, today: Day, closedWithin: Int? = 14,
                               statuses: TaskStatuses = .current) -> [Column] {
        switch grouping {
        case .status:
            let since = closedWithin.map { today.adding(days: -$0) }
            let recent = { (date: String?) in
                guard let since else { return true }
                return date.flatMap(Day.init).map { $0 >= since } ?? false
            }
            var todo: [VaultTask] = [], doing: [VaultTask] = [], waiting: [VaultTask] = [], done: [VaultTask] = [], cancelled: [VaultTask] = []
            // The vault's own statuses under way, in the order it lists them.
            let own = statuses.all.filter { $0.type == .inProgress && !$0.isDefault }
            var named: [Character: [VaultTask]] = [:]
            for task in tasks {
                switch statuses.type(task.task.status) {
                case .inProgress:
                    if own.contains(where: { $0.symbol == task.task.status }) { named[task.task.status, default: []].append(task) } else { doing.append(task) }
                case .done: if recent(task.task.done) { done.append(task) }
                case .cancelled: if recent(task.task.cancelled) { cancelled.append(task) }
                case .nonTask: break
                case .onHold: waiting.append(task)
                case .todo: todo.append(task)
                }
            }
            var columns = [
                Column(id: "todo", title: "To Do", tasks: sortedOpen(todo), drop: .status(" ")),
                Column(id: "doing", title: "In Progress", tasks: sortedOpen(doing), drop: .status("/")),
            ] + own.map {
                Column(id: "status:\($0.symbol)", title: $0.name, tasks: sortedOpen(named[$0.symbol] ?? []), drop: .status($0.symbol))
            }
            if let onHold = statuses.first(.onHold) {
                columns.append(Column(id: "waiting", title: "Waiting", tasks: sortedOpen(waiting), drop: .waiting(onHold.symbol)))
            }
            columns.append(Column(id: "done", title: "Done", tasks: sortedClosed(done, by: \.done), drop: .status("x")))
            columns.append(Column(id: "cancelled", title: "Cancelled", tasks: sortedClosed(cancelled, by: \.cancelled), drop: .status("-")))
            return columns
        case .day:
            let tomorrow = today.adding(days: 1), week = today.adding(days: 7)
            var columns: [String: [VaultTask]] = [:]
            for task in tasks where task.task.isOpen(in: statuses) {
                let key: String
                if let text = task.task.day, let day = Day(text) {
                    // Only a due day that passed is overdue; a scheduled one is a plan that slipped.
                    key = day < today ? (task.task.due != nil ? "overdue" : "slipped") : day == today ? "today" : day == tomorrow ? "tomorrow" : day <= week ? "week" : "later"
                } else {
                    key = "none"
                }
                columns[key, default: []].append(task)
            }
            let all: [(String, String, Drop?, String?)] = [
                ("overdue", "Overdue", nil, Refusal.overdue),
                ("slipped", "Slipped", nil, Refusal.slipped),
                ("today", "Today", .due(today.description), nil),
                ("tomorrow", "Tomorrow", .due(tomorrow.description), nil),
                ("week", "Next 7 Days", .due(week.description), nil),
                ("later", "Later", nil, Refusal.later),
                ("none", "No Date", .due(nil), nil),
            ]
            return all.map { Column(id: $0.0, title: $0.1, tasks: sortedOpen(columns[$0.0] ?? []), drop: $0.2, refuses: $0.3) }
        case .file:
            let byFile = Dictionary(grouping: tasks.filter { $0.task.isOpen(in: statuses) }, by: \.path)
            // Each title once, not twice in every comparison of the sort.
            let titled = byFile.keys.map { (path: $0, title: Vault.title(of: $0)) }
            return titled.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map {
                Column(id: $0.path, title: $0.title, tasks: sortedOpen(byFile[$0.path]!), drop: nil, refuses: Refusal.grouping)
            }
        case .project:
            // A column for each project of each note, the notes by title and a note's projects as it writes them.
            let open = tasks.filter { $0.task.isOpen(in: statuses) }
            let byProject = Dictionary(grouping: open) { $0.path + "\u{1}" + $0.task.group }
            let keyed = byProject.map { key, tasks in
                (key: key, title: Vault.title(of: tasks[0].path), project: tasks[0].task.group, first: tasks.map(\.task.line).min() ?? 0, tasks: tasks)
            }
            return keyed.sorted { a, b in
                let order = a.title.localizedStandardCompare(b.title)
                if order != .orderedSame { return order == .orderedAscending }
                return (a.first, a.key) < (b.first, b.key)
            }.map {
                Column(id: $0.key, title: $0.project.isEmpty ? $0.title : "\($0.title) › \($0.project)", tasks: sortedOpen($0.tasks), drop: nil, refuses: Refusal.grouping)
            }
        }
    }

    /// The columns a card of the column [id] can be moved to: each that
    /// takes a drop, but its own. None in a grouping no drop changes.
    public static func targets(from id: Column.ID, in columns: [Column]) -> [Column] {
        columns.filter { $0.drop != nil && $0.id != id }
    }

    /// The columns [task] can be moved to: each that takes a drop and does not hold it already.
    public static func targets(for task: VaultTask, in columns: [Column]) -> [Column] {
        let own = columns.first { $0.tasks.contains { $0.id == task.id } }?.id
        return columns.filter { $0.drop != nil && $0.id != own }
    }

    /// A way an arrow key goes on the board.
    public enum Direction: Sendable, Hashable {
        case up, down, left, right
    }

    /// The card an arrow key goes to from the card [id] in [columns]: up and
    /// down within its column, held at its ends; left and right to the
    /// nearest column that holds a card, at the same row or that column's
    /// last; nowhere past the board's edge. With no card, or one no column
    /// holds (filtered away), the first card of the first column that has one.
    public static func step(from id: String?, _ direction: Direction, in columns: [Column]) -> String? {
        let first = columns.first { !$0.tasks.isEmpty }?.tasks.first?.id
        guard let id, let c = columns.firstIndex(where: { $0.tasks.contains { $0.id == id } }),
              let row = columns[c].tasks.firstIndex(where: { $0.id == id }) else { return first }
        let tasks = columns[c].tasks
        switch direction {
        case .up: return tasks[max(row - 1, 0)].id
        case .down: return tasks[min(row + 1, tasks.count - 1)].id
        case .left, .right:
            let others = direction == .left ? Array(columns[..<c].reversed()) : Array(columns[(c + 1)...])
            guard let next = others.first(where: { !$0.tasks.isEmpty }) else { return id }
            return next.tasks[min(row, next.tasks.count - 1)].id
        }
    }

    /// The column a card of the column [id] moves to with ⇧← or ⇧→: the
    /// nearest one that way that takes a drop, and what it writes. Nil at
    /// the board's edge, and in a grouping no drop changes.
    public static func neighbourDrop(of id: Column.ID, _ direction: Direction, in columns: [Column]) -> (column: Column, drop: Drop)? {
        guard let c = columns.firstIndex(where: { $0.id == id }) else { return nil }
        let others: [Column]
        switch direction {
        case .left: others = columns[..<c].reversed()
        case .right: others = Array(columns[(c + 1)...])
        case .up, .down: return nil
        }
        guard let next = others.first(where: { $0.drop != nil }), let drop = next.drop else { return nil }
        return (next, drop)
    }

    /// [tasks] in the order of [open], with each task's day and rank worked
    /// out once before the sort: the comparator made them again for every
    /// comparison, a third of a second for a column of 35,000 tasks.
    static func sortedOpen(_ tasks: [VaultTask]) -> [VaultTask] {
        let keys = tasks.map { (day: $0.task.day ?? "9999", rank: rank($0.task.priority)) }
        return tasks.indices.sorted { i, j in
            if keys[i].day != keys[j].day { return keys[i].day < keys[j].day }
            if keys[i].rank != keys[j].rank { return keys[i].rank < keys[j].rank }
            let a = tasks[i], b = tasks[j]
            return (a.path, a.task.line) < (b.path, b.task.line)
        }.map { tasks[$0] }
    }

    /// [tasks] in the order of [closed], by the date at [date].
    static func sortedClosed(_ tasks: [VaultTask], by date: KeyPath<ParsedTask, String?>) -> [VaultTask] {
        let keys = tasks.map { $0.task[keyPath: date] }
        return tasks.indices.sorted { i, j in closed(keys[i], keys[j], tasks[i], tasks[j]) }.map { tasks[$0] }
    }

    /// The order of open tasks: by day, the ones with none last, then by
    /// priority, then where they are.
    static func open(_ a: VaultTask, _ b: VaultTask) -> Bool {
        let da = a.task.day ?? "9999", db = b.task.day ?? "9999"
        if da != db { return da < db }
        let pa = rank(a.task.priority), pb = rank(b.task.priority)
        if pa != pb { return pa < pb }
        return (a.path, a.task.line) < (b.path, b.task.line)
    }

    /// The last one closed first.
    static func closed(_ a: String?, _ b: String?, _ x: VaultTask, _ y: VaultTask) -> Bool {
        if (a ?? "") != (b ?? "") { return (a ?? "") > (b ?? "") }
        return (x.path, x.task.line) < (y.path, y.task.line)
    }

    static func rank(_ priority: String?) -> Int {
        switch priority {
        case "🔺": 0
        case "⏫": 1
        case "🔼": 2
        case "🔽": 4
        case "⏬": 5
        default: 3
        }
    }

    /// The lines a task line becomes when it is dropped on [drop]; nil when
    /// it is not a task, or nothing changes. A card already of the column's
    /// type keeps its own symbol (`[>]` dropped on To Do stays `[>]`), but
    /// not under way, where each status has its own column: `[r]` dropped
    /// on In Progress becomes `[/]`.
    public static func moved(_ raw: String, to drop: Drop, today: Day, statuses: TaskStatuses = .current) -> [String]? {
        guard var fields = TaskLine.fields(raw) else { return nil }
        switch drop {
        case .status(let status, let reason):
            let type = statuses.type(status)
            let target = type == statuses.type(fields.status) && type != .inProgress ? fields.status : status
            return TaskLine.settingStatus(raw, to: target, reason: reason, today: today, statuses: statuses)
        case .waiting(let status, let who):
            let target = statuses.type(status) == statuses.type(fields.status) ? fields.status : status
            return TaskLine.settingStatus(raw, to: target, waiting: who ?? "", today: today, statuses: statuses)
        case .due(let day):
            // A card is filed by its due date, else its scheduled one (`ParsedTask.day`): the
            // column moves that date. A task with neither gets a due date; No Date takes both.
            if let day {
                if fields.due != nil || fields.scheduled == nil {
                    guard fields.due != day else { return nil }
                    fields.due = day
                } else {
                    guard fields.scheduled != day else { return nil }
                    fields.scheduled = day
                }
            } else {
                guard fields.due != nil || fields.scheduled != nil else { return nil }
                fields.due = nil
                fields.scheduled = nil
            }
        case .postpone(let amount):
            guard let later = TaskLine.postponed(fields, by: amount, today: today, statuses: statuses) else { return nil }
            fields = later
        }
        return TaskLine.edited(raw, fields).map { [$0] }
    }
}

extension VaultEdits {
    /// The task on [line] of [text] dropped on a board column. [task] is
    /// what the card showed, whose status and words the line must still hold.
    public static func moveTask(in text: String, line: Int, task: ParsedTask, to drop: TaskBoard.Drop, today: Day,
                                statuses: TaskStatuses = .current) throws -> String {
        try changeTask(in: text, line: line, task: task) { TaskBoard.moved($0, to: drop, today: today, statuses: statuses) }
    }

    /// The task on [line] of [text] set to [status], from a status menu:
    /// exactly that symbol, with [reason] and who it is [waiting] for, or
    /// none. [task] is what the menu was opened on.
    public static func setTaskStatus(in text: String, line: Int, task: ParsedTask, to status: Character, reason: String? = nil,
                                     waiting: String? = nil, today: Day, statuses: TaskStatuses = .current) throws -> String {
        try changeTask(in: text, line: line, task: task) {
            TaskLine.settingStatus($0, to: status, reason: reason, waiting: waiting, today: today, statuses: statuses)
        }
    }

    /// [change] applied to the line of [task], which must still hold its
    /// status and words; the text unchanged when [change] gives nil.
    private static func changeTask(in text: String, line: Int, task: ParsedTask, _ change: (String) -> [String]?) throws -> String {
        var lines = text.components(separatedBy: "\n")
        guard line >= 0, line < lines.count else { throw Failure.taskMoved }
        let raw = lines[line]
        let crlf = raw.hasSuffix("\r")
        let clean = crlf ? String(raw.dropLast()) : raw
        guard let now = TaskLine.parse(clean, line: line, section: ""), now.status == task.status, now.text == task.text else {
            throw Failure.taskMoved
        }
        guard let replacement = change(clean) else { return text }
        lines.replaceSubrange(line...line, with: replacement.map { crlf ? $0 + "\r" : $0 })
        return lines.joined(separator: "\n")
    }
}

extension TaskLine {
    /// How far the Tasks plugin's Postpone menu moves a task.
    public enum Postpone: String, Sendable, Hashable, CaseIterable {
        case day, twoDays, threeDays, week, twoWeeks, month

        public var title: String {
            switch self {
            case .day: "a Day"
            case .twoDays: "2 Days"
            case .threeDays: "3 Days"
            case .week: "a Week"
            case .twoWeeks: "2 Weeks"
            case .month: "a Month"
            }
        }

        func apply(to day: Day) -> Day {
            switch self {
            case .day: day.adding(days: 1)
            case .twoDays: day.adding(days: 2)
            case .threeDays: day.adding(days: 3)
            case .week: day.adding(days: 7)
            case .twoWeeks: day.adding(days: 14)
            case .month: day.adding(months: 1)
            }
        }
    }

    /// The task postponed as the Tasks plugin does: its due date, or else its
    /// scheduled date, or else its start date moves on by [amount]. A date
    /// already past moves on from today, so an overdue task is not overdue
    /// again at once. Nil for an open task with none of the three dates,
    /// and for a done or cancelled task.
    public static func postponed(_ fields: TaskFields, by amount: Postpone, today: Day, statuses: TaskStatuses = .current) -> TaskFields? {
        guard !statuses.isClosed(fields.status) else { return nil }
        var fields = fields
        for key in [\TaskFields.due, \TaskFields.scheduled, \TaskFields.start] {
            guard let text = fields[keyPath: key], let day = Day(text) else { continue }
            fields[keyPath: key] = amount.apply(to: max(day, today)).description
            return fields
        }
        return nil
    }
}
