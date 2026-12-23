import Foundation
import Synchronization

/// The types the Tasks plugin gives a status: what it means, whatever its
/// symbol and name.
public enum TaskState: Sendable, Equatable, Hashable {
    case todo, inProgress, done, cancelled, nonTask
    /// Waiting on someone: open, but not in progress (`docs/specs/work-items.md`).
    case onHold

    /// The type of [status] among the four defaults.
    public init(status: Character) {
        self = TaskStatuses.defaults.type(status)
    }

    /// The plugin's own word: `TODO`, `IN_PROGRESS`, `ON_HOLD`, `DONE`, `CANCELLED`, `NON_TASK`.
    public init?(type: String) {
        switch type {
        case "TODO": self = .todo
        case "IN_PROGRESS": self = .inProgress
        case "ON_HOLD": self = .onHold
        case "DONE": self = .done
        case "CANCELLED": self = .cancelled
        case "NON_TASK": self = .nonTask
        default: return nil
        }
    }

    /// Ticked, cancelled, or not a task: no longer to be done.
    public var isFinished: Bool { self == .done || self == .cancelled || self == .nonTask }

    public var type: String {
        switch self {
        case .todo: "TODO"
        case .inProgress: "IN_PROGRESS"
        case .done: "DONE"
        case .cancelled: "CANCELLED"
        case .nonTask: "NON_TASK"
        case .onHold: "ON_HOLD"
        }
    }

    var name: String {
        switch self {
        case .todo: "Todo"
        case .inProgress: "In Progress"
        case .done: "Done"
        case .cancelled: "Cancelled"
        case .nonTask: "Non-task"
        case .onHold: "On Hold"
        }
    }

    /// The symbol a status of this type has among the defaults.
    var symbol: Character {
        switch self {
        case .todo: " "
        case .inProgress: "/"
        case .done: "x"
        case .cancelled: "-"
        case .nonTask: "~"
        case .onHold: "w"
        }
    }
}

/// One task as a ` ```tasks ` query sees it.
public struct QueryTask: Sendable, Equatable {
    /// The description, without its reason.
    public var text: String
    /// The status from the vault's settings: `[r]` is "In Review", in progress.
    public var status: TaskStatus
    public var reason: String?
    /// The note's path inside the vault, `Folder/Note.md`.
    public var path: String
    /// The heading above the task.
    public var section: String
    public var due: String?
    public var scheduled: String?
    public var done: String?
    public var recurring: String?
    public var start: String?
    public var created: String?
    public var cancelled: String?
    /// The priority's emoji, 🔺 ⏫ 🔼 🔽 or ⏬; nil for none.
    public var priority: String?
    /// Its `🆔`, and the IDs of its `⛔`.
    public var id: String?
    public var dependsOn: [String] = []
    /// Open and waiting on an open task; an open task waits on it
    /// (`docs/specs/work-items.md`, 3.3). The vault's to say: see `WorkItems`.
    public var blocked = false
    public var blocking = false
    /// Who owes the next step: its `[waiting:: …]` field.
    public var waiting: String?
    /// The name of the epic note it belongs to; the vault's to say.
    public var epic: String?
    /// Its note's area (`docs/specs/redesign.md`, 2.3): the id, nil for No
    /// area; the vault's to say, through `TaskQueryAnswer`'s areas.
    public var area: String?
    /// The area's name, for `group by area`.
    public var areaName: String?
    /// The area's place among the areas, No area last.
    public var areaRank = Int.max

    public var state: TaskState { status.type }
    public var category: TaskCategory? { status.category }

    /// The earliest of the start, scheduled and due dates: the plugin's "happens".
    var happens: String? { [start, scheduled, due].compactMap { $0 }.min() }

    public init(_ task: VaultTask, statuses: TaskStatuses = .current) {
        text = task.task.text
        status = statuses.status(task.task.status)
        reason = task.task.reason
        path = task.path
        section = task.task.section
        due = task.task.due
        scheduled = task.task.scheduled
        done = task.task.done
        recurring = task.task.recurring
        start = task.task.start
        created = task.task.created
        cancelled = task.task.cancelled
        priority = task.task.priority
        id = task.task.id
        dependsOn = task.task.dependsOn
        waiting = task.task.waiting
    }

    public init(text: String, state: TaskState, path: String, section: String = "", due: String? = nil,
                scheduled: String? = nil, done: String? = nil, recurring: String? = nil, reason: String? = nil, status: TaskStatus? = nil,
                start: String? = nil, created: String? = nil, cancelled: String? = nil, priority: String? = nil) {
        self.start = start
        self.created = created
        self.cancelled = cancelled
        self.priority = priority
        self.text = text
        self.status = status ?? TaskStatus(symbol: state.symbol, name: state.name, next: " ", type: state)
        self.reason = reason
        self.path = path
        self.section = section
        self.due = due
        self.scheduled = scheduled
        self.done = done
        self.recurring = recurring
    }

    var folder: String { Self.folder(of: path) }
    var filename: String { path.split(separator: "/").last.map(String.init) ?? path }

    /// A note's folder as the plugin writes it: with its slash, or `/` at the root.
    static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "/" }
        return String(path[...slash])
    }
}

/// The Obsidian Tasks plugin's query language, the part of it that can be
/// answered from the index: filters on status, dates, path, heading, text and
/// tags, joined with `AND`/`OR`/`NOT`, then `group by`, `sort by` and
/// `limit`. The rules are Daftar's on the phone (`TasksQuery.kt`).
///
/// What it cannot answer is kept in [notUnderstood] and shown. Dropping a
/// filter silently would list tasks the query was written to leave out.
public struct TasksQuery: Sendable {
    typealias Filter = @Sendable (QueryTask, Day) -> Bool
    typealias Comparison = @Sendable (QueryTask, QueryTask) -> ComparisonResult

    private var filters: [Filter] = []
    private var sorts: [Comparison] = []
    private var groupers: [@Sendable (QueryTask) -> String] = []
    /// What each grouper's groups are put in order by, when not by their names (`group by area`).
    private var groupOrders: [(@Sendable (QueryTask) -> Int)?] = []
    public private(set) var limit: Int?
    /// The lines this could not read, as written.
    public private(set) var notUnderstood: [String] = []

    /// The tasks the query selects, in the order it asks for. With no
    /// `sort by`, open tasks come before finished ones and sooner before later;
    /// ties keep the order they were given in.
    public func run<T>(_ tasks: [T], today: Day, view: (T) -> QueryTask) -> [T] {
        // Each task's groups are worked out once, not in every comparison of the sort.
        // The positions are sorted, not the tasks, which are large to move.
        // A task's view is made once, for its filters and then its groups and its sort.
        var kept: [Int] = []
        var views: [QueryTask] = []
        for at in tasks.indices {
            let task = view(tasks[at])
            if filters.allSatisfy({ $0(task, today) }) {
                kept.append(at)
                views.append(task)
            }
        }
        let groups = views.map { task in groupers.map { group in group(task) } }
        let ranks = views.map { task in groupOrders.map { $0?(task) ?? 0 } }
        let order: [Comparison] = sorts + [Self.defaultOrder]
        let sorted = kept.indices.sorted { a, b in
            for (level, (x, y)) in zip(groups[a], groups[b]).enumerated() {
                if ranks[a][level] != ranks[b][level] { return ranks[a][level] < ranks[b][level] }
                let result = Self.compare(x, y)
                if result != .orderedSame { return result == .orderedAscending }
            }
            for compare in order {
                let result = compare(views[a], views[b])
                if result != .orderedSame { return result == .orderedAscending }
            }
            return kept[a] < kept[b]
        }.map { tasks[kept[$0]] }
        return limit.map { Array(sorted.prefix($0)) } ?? sorted
    }

    /// Whether [task] passes every filter of the query on [today].
    public func matches(_ task: QueryTask, today: Day) -> Bool { filters.allSatisfy { $0(task, today) } }

    /// [tasks] that every one of [lines] matches, in their order: the
    /// morning digest's `notifications.digest_filter`
    /// (`docs/specs/more-vault-settings.md`, section 3). A line that cannot
    /// be read is left out.
    public static func filtered(_ tasks: [VaultTask], by lines: [String], today: Day, statuses: TaskStatuses) -> [VaultTask] {
        guard !lines.isEmpty else { return tasks }
        let query = parse(lines.joined(separator: "\n"))
        return tasks.filter { query.matches(QueryTask($0, statuses: statuses), today: today) }
    }

    /// The groups a task is listed under, outermost first. A group may be
    /// named "" -- no heading, grouped by heading -- and has no title.
    public func groups(of task: QueryTask) -> [String] { groupers.map { $0(task) } }

    /// Reads the body of the fence. [file] is the path of the note the query
    /// is written in, which `{{query.file.*}}` stands for.
    public static func parse(_ source: String, file: String? = nil) -> TasksQuery {
        var query = TasksQuery()
        for raw in source.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            // A blank line and a comment say nothing; a layout line says how
            // to draw the list, not which tasks are in it.
            if line.isEmpty || line.hasPrefix("#") || layout.contains(where: { lower.hasPrefix($0) }) { continue }
            guard let expanded = placeholders(line, file: file) else {
                query.notUnderstood.append(line)
                continue
            }
            let low = expanded.lowercased()
            if low.hasPrefix("group by ") {
                let spec = String(expanded.dropFirst("group by ".count))
                if spec.trimmingCharacters(in: .whitespaces).lowercased() == "area" {
                    query.groupers.append { $0.areaName ?? "No area" }
                    query.groupOrders.append { $0.areaRank }
                } else if let group = group(spec) {
                    query.groupers.append(group)
                    query.groupOrders.append(nil)
                }
                else { query.notUnderstood.append(line) }
            } else if low.hasPrefix("filter by function ") {
                if let expression = TaskExpression.parse(String(expanded.dropFirst("filter by function ".count))) {
                    query.filters.append { task, _ in expression.test(task) }
                } else {
                    query.notUnderstood.append(line)
                }
            } else if let match = low.wholeMatch(of: /limit (?:to )?([0-9]+)(?: tasks?)?/) {
                query.limit = Int(match.1)
            } else if low.hasPrefix("sort by ") {
                if let sort = sort(String(low.dropFirst("sort by ".count))) { query.sorts.append(sort) }
                else { query.notUnderstood.append(line) }
            } else if let filter = expression(expanded) {
                query.filters.append(filter)
            } else {
                query.notUnderstood.append(line)
            }
        }
        return query
    }

    private static let layout = ["hide ", "show ", "short mode", "full mode", "explain", "ignore global query"]

    private static let namedGroups: [String: String] = [
        "filename": "task.file.filenameWithoutExtension", "path": "task.file.path", "folder": "task.file.folder",
        "heading": "task.heading", "status": "task.status.name", "status.name": "task.status.name",
        "status.type": "task.status.type", "status.category": "task.status.category",
    ]

    private static func group(_ spec: String) -> (@Sendable (QueryTask) -> String)? {
        switch spec.trimmingCharacters(in: .whitespaces).lowercased() {
        case "epic": return { $0.epic ?? "No epic" }
        case "waiting": return { $0.waiting.map(WorkItems.waitingName) ?? "Someone" }
        default: break
        }
        let source: String
        if spec.lowercased().hasPrefix("function ") {
            source = String(spec.dropFirst("function ".count))
        } else {
            guard let named = namedGroups[spec.trimmingCharacters(in: .whitespaces).lowercased()] else { return nil }
            source = named
        }
        guard let expression = TaskExpression.parse(source) else { return nil }
        return { task in
            switch expression.evaluate(task) {
            case .null: ""
            case .list(let items): items.map(\.display).joined(separator: ", ")
            case let value: value.display
            }
        }
    }

    private static func placeholders(_ line: String, file: String?) -> String? {
        guard line.contains("{{") else { return line }
        guard let file else { return nil }
        let name = file.split(separator: "/").last.map(String.init) ?? file
        let values = [
            "query.file.path": file, "query.file.folder": QueryTask.folder(of: file), "query.file.filename": name,
            "query.file.filenameWithoutExtension": name.removingSuffix(".md"),
        ]
        var unknown = false
        let out = line.replacing(/\{\{([^}]*)\}\}/) { match in
            if let value = values[match.1.trimmingCharacters(in: .whitespaces)] { return value }
            unknown = true
            return String(match.0)
        }
        return unknown ? nil : out
    }

    // MARK: Filters

    /// A filter line, which may be a boolean combination:
    /// `(due today) OR (scheduled today)`, `NOT (done)`.
    static func expression(_ line: String) -> Filter? {
        let text = line.trimmingCharacters(in: .whitespaces)
        if !text.hasPrefix("("), text.prefixMatch(of: negation) == nil { return filter(text) }
        var combination = Combination(text: Array(text))
        return combination.parse()
    }

    nonisolated(unsafe) static let negation = /(?i)NOT\s*\(/

    static func filter(_ line: String) -> Filter? {
        let text = line.trimmingCharacters(in: .whitespaces)
        switch text.lowercased() {
        case "done": return { task, _ in task.state.isFinished }
        case "not done": return { task, _ in !task.state.isFinished }
        case "is recurring": return { task, _ in task.recurring != nil }
        case "is not recurring": return { task, _ in task.recurring == nil }
        case "has reason": return { task, _ in task.reason != nil }
        case "no reason": return { task, _ in task.reason == nil }
        case "is blocked": return { task, _ in task.blocked }
        case "is not blocked": return { task, _ in !task.blocked }
        case "is blocking": return { task, _ in task.blocking }
        case "is not blocking": return { task, _ in !task.blocking }
        case "has id": return { task, _ in task.id != nil }
        case "no id": return { task, _ in task.id == nil }
        case "has waiting": return { task, _ in task.waiting != nil }
        case "no waiting": return { task, _ in task.waiting == nil }
        case "has epic": return { task, _ in task.epic != nil }
        case "no epic": return { task, _ in task.epic == nil }
        default: break
        }
        if let match = text.wholeMatch(of: /(?i)status\.category is( not)? (backlog|unstarted|started|completed|canceled)/) {
            let wanted = TaskCategory(rawValue: match.2.lowercased())
            let negate = match.1 != nil
            return { task, _ in (task.category == wanted) != negate }
        }
        if let match = text.wholeMatch(of: /(?i)area is( not)?\s+(.+)/) {
            let negate = match.1 != nil
            let wanted = match.2.trimmingCharacters(in: .whitespaces).lowercased()
            return { task, _ in
                let holds = wanted == "none" || wanted == "no area"
                    ? task.area == nil
                    : task.area == wanted || task.areaName?.lowercased() == wanted
                return holds != negate
            }
        }
        if let match = text.wholeMatch(of: /(?i)id (is|includes)\s+(.+)/) {
            let exact = match.1.lowercased() == "is"
            let wanted = match.2.trimmingCharacters(in: .whitespaces).lowercased()
            return { task, _ in
                guard let id = task.id?.lowercased() else { return false }
                return exact ? id == wanted : id.contains(wanted)
            }
        }
        if let match = text.wholeMatch(of: /(?i)(waiting|epic) (includes|does not include)\s+(.+)/) {
            let epic = match.1.lowercased() == "epic"
            let negate = match.2.lowercased().hasPrefix("does not")
            let value = String(match.3).trimmingCharacters(in: .whitespaces)
            return { task, _ in ((epic ? task.epic : task.waiting) ?? "").localizedCaseInsensitiveContains(value) != negate }
        }
        if let match = text.wholeMatch(of: /(?i)status\.type is( not)? (todo|in[_ ]progress|on[_ ]hold|done|cancelled|non[_ ]task)/) {
            let wanted = TaskState(type: match.2.uppercased().replacingOccurrences(of: " ", with: "_")) ?? .todo
            let negate = match.1 != nil
            return { task, _ in (task.state == wanted) != negate }
        }
        if let match = text.wholeMatch(of: /(?i)status\.name (is not|is|includes|does not include)\s+(.+)/) {
            let relation = match.1.lowercased()
            let value = String(match.2).trimmingCharacters(in: .whitespaces)
            return { task, _ in
                switch relation {
                case "is": task.status.name.caseInsensitiveCompare(value) == .orderedSame
                case "is not": task.status.name.caseInsensitiveCompare(value) != .orderedSame
                case "includes": task.status.name.localizedCaseInsensitiveContains(value)
                default: !task.status.name.localizedCaseInsensitiveContains(value)
                }
            }
        }
        if let match = text.wholeMatch(of: /(?i)reason (includes|does not include)\s+(.+)/) {
            let negate = match.1.lowercased().hasPrefix("does not")
            let value = String(match.2).trimmingCharacters(in: .whitespaces)
            return { task, _ in (task.reason ?? "").localizedCaseInsensitiveContains(value) != negate }
        }
        if let match = text.wholeMatch(of: /(?i)priority is( above| below| not)? (lowest|low|none|normal|medium|high|highest)/) {
            let wanted = priorities[match.2.lowercased()] ?? 3
            let relation = match.1.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
            return { task, _ in
                let rank = TaskBoard.rank(task.priority)
                switch relation {
                // A smaller rank is a higher priority.
                case "above": return rank < wanted
                case "below": return rank > wanted
                case "not": return rank != wanted
                default: return rank == wanted
                }
            }
        }
        if let match = text.wholeMatch(of: /(?i)(has|no) (due|scheduled|done|happens|start|created|cancelled) date/), let field = dateField(String(match.2)) {
            let wantsOne = match.1.lowercased() == "has"
            return { task, _ in (field(task) != nil) == wantsOne }
        }
        if let match = text.wholeMatch(of: /(?i)(due|scheduled|done|happens|starts|created|cancelled)( on or before| on or after| before| after| on| in)?\s+(.+)/),
            let field = dateField(String(match.1))
        {
            // The plugin's `starts` also takes a task with no start date: it can be started.
            let undated = match.1.lowercased() == "starts"
            var relation = match.2.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? "on"
            var phrase = String(match.3).trimmingCharacters(in: .whitespaces)
            let sample = Day(year: 2000, month: 1, day: 1)
            // `due in 3 days`: the `in` is the phrase's, not a relation before `3 days`.
            if DateRange(phrase, today: sample) == nil, relation == "in", DateRange("in " + phrase, today: sample) != nil {
                phrase = "in " + phrase
                relation = "on"
            }
            guard DateRange(phrase, today: sample) != nil else { return nil }
            let ranges = DateRange.Cache(phrase)
            return { [relation] task, today in
                guard let value = field(task) else { return undated }
                guard let range = ranges.range(today: today), let day = Day(value) else { return false }
                return range.relation(relation, day) ?? false
            }
        }
        if let match = text.wholeMatch(of: /(?i)(description|path|heading|filename|folder) (includes|does not include)\s+(.+)/) {
            let field: @Sendable (QueryTask) -> String = switch match.1.lowercased() {
            case "description": { $0.text }
            case "path": { $0.path }
            case "heading": { $0.section }
            case "filename": { $0.filename }
            default: { $0.folder }
            }
            let negate = match.2.lowercased().hasPrefix("does not")
            let value = String(match.3).trimmingCharacters(in: .whitespaces)
            return { task, _ in field(task).localizedCaseInsensitiveContains(value) != negate }
        }
        if let match = text.wholeMatch(of: /(?i)(tag|tags) (include|includes|do not include|does not include)\s+(.+)/) {
            let negate = match.2.lowercased().contains("not")
            var wanted = String(match.3).trimmingCharacters(in: .whitespaces)
            if wanted.hasPrefix("#") { wanted.removeFirst() }
            let tag = wanted
            return { task, _ in
                let has = tags(in: task.text).contains { $0.localizedCaseInsensitiveContains(tag) }
                return has != negate
            }
        }
        return nil
    }

    private static func dateField(_ name: String) -> (@Sendable (QueryTask) -> String?)? {
        switch name.lowercased() {
        case "due": { $0.due }
        case "scheduled": { $0.scheduled }
        case "done": { $0.done }
        case "start", "starts": { $0.start }
        case "created": { $0.created }
        case "cancelled": { $0.cancelled }
        case "happens": { $0.happens }
        default: nil
        }
    }

    /// The plugin's names for a priority, by `TaskBoard.rank`: the highest is 0, none is 3.
    private static let priorities = ["highest": 0, "high": 1, "medium": 2, "none": 3, "normal": 3, "low": 4, "lowest": 5]

    private static func tags(in text: String) -> [String] {
        text.matches(of: /(?:^|[^\p{L}\p{N}_])#([\p{L}\p{N}_\/-]*[\p{L}_\/-][\p{L}\p{N}_\/-]*)/).map { String($0.1) }
    }

    // MARK: Sorting

    private static func sort(_ spec: String) -> Comparison? {
        let parts = spec.split(whereSeparator: \.isWhitespace).map(String.init)
        let reverse = parts.count == 2 && parts[1] == "reverse"
        guard parts.count == 1 || reverse else { return nil }
        let key: Comparison
        switch parts[0] {
        case "due": key = dates { $0.due }
        case "scheduled": key = dates { $0.scheduled }
        case "done": key = dates { $0.done }
        case "happens": key = dates { $0.happens }
        case "start": key = dates { $0.start }
        case "created": key = dates { $0.created }
        case "cancelled": key = dates { $0.cancelled }
        // The highest first, as the plugin sorts a priority.
        case "priority": key = { a, b in compare(TaskBoard.rank(a.priority), TaskBoard.rank(b.priority)) }
        case "status": key = { a, b in compare(a.state.isFinished ? 1 : 0, b.state.isFinished ? 1 : 0) }
        case "path": key = { a, b in compare(a.path.lowercased(), b.path.lowercased()) }
        case "filename": key = { a, b in compare(a.filename.lowercased(), b.filename.lowercased()) }
        case "heading": key = { a, b in compare(a.section.lowercased(), b.section.lowercased()) }
        case "description": key = { a, b in compare(a.text.lowercased(), b.text.lowercased()) }
        default: return nil
        }
        return reverse ? { a, b in key(b, a) } : key
    }

    /// Dated first, soonest first, as the plugin sorts a date.
    private static func dates(_ of: @escaping @Sendable (QueryTask) -> String?) -> Comparison {
        { a, b in
            switch (of(a), of(b)) {
            case (nil, nil): .orderedSame
            case (nil, _): .orderedDescending
            case (_, nil): .orderedAscending
            case let (x?, y?): compare(x, y)
            }
        }
    }

    private static let defaultOrder: Comparison = { a, b in
        let finished = compare(a.state.isFinished ? 1 : 0, b.state.isFinished ? 1 : 0)
        if finished != .orderedSame { return finished }
        return dates { $0.due ?? $0.scheduled }(a, b)
    }

    static func compare<V: Comparable>(_ a: V, _ b: V) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }

    /// `(a) AND (b)`, `(a) OR NOT (b)`, nested to any depth, in the plugin's
    /// order of operators: `NOT`, `XOR`, `AND`, `OR`.
    /// Brackets and `NOT` one in another, and the operators of a line, have
    /// the limits a function line has (`TaskExpression.deepest`, `longest`).
    private struct Combination {
        var text: [Character]
        var at = 0
        var depth = 0
        var steps = 0

        private mutating func step() -> Bool {
            steps += 1
            return steps <= TaskExpression.longest
        }

        mutating func parse() -> Filter? {
            guard let result = sequence() else { return nil }
            skipSpace()
            return at == text.count ? result : nil
        }

        /// The Tasks plugin's order: `NOT` first, then `XOR`, then `AND`,
        /// then `OR`, so `(a) OR (b) AND (c)` is a, or b and c both.
        private mutating func sequence() -> Filter? {
            guard var left = conjunction() else { return nil }
            while take("OR ") {
                guard step(), let right = conjunction() else { return nil }
                let l = left
                left = { t, d in l(t, d) || right(t, d) }
            }
            return left
        }

        private mutating func conjunction() -> Filter? {
            guard var left = exclusive() else { return nil }
            // `AND NOT (b)` is `AND` and then an operand that starts with `NOT`.
            while take("AND ") {
                guard step(), let right = exclusive() else { return nil }
                let l = left
                left = { t, d in l(t, d) && right(t, d) }
            }
            return left
        }

        private mutating func exclusive() -> Filter? {
            guard var left = operand() else { return nil }
            while take("XOR ") {
                guard step(), let right = operand() else { return nil }
                let l = left
                left = { t, d in l(t, d) != right(t, d) }
            }
            return left
        }

        private mutating func take(_ word: String) -> Bool {
            skipSpace()
            guard starts(with: word) else { return false }
            at += word.count
            return true
        }

        private func starts(with word: String) -> Bool {
            let end = at + word.count
            guard end <= text.count else { return false }
            return String(text[at..<end]).uppercased() == word
        }

        private mutating func operand() -> Filter? {
            skipSpace()
            if let match = String(text[at...]).prefixMatch(of: TasksQuery.negation) {
                at += match.0.count - 1
                guard depth < TaskExpression.deepest else { return nil }
                depth += 1
                defer { depth -= 1 }
                guard let inner = operand() else { return nil }
                return { t, d in !inner(t, d) }
            }
            guard at < text.count, text[at] == "(", let close = closing(at) else { return nil }
            let inside = String(text[(at + 1)..<close]).trimmingCharacters(in: .whitespaces)
            at = close + 1
            if inside.hasPrefix("(") || inside.prefixMatch(of: TasksQuery.negation) != nil {
                guard depth < TaskExpression.deepest else { return nil }
                var nested = Combination(text: Array(inside), depth: depth + 1, steps: steps)
                defer { steps = nested.steps }
                return nested.parse()
            }
            return TasksQuery.filter(inside)
        }

        private func closing(_ open: Int) -> Int? {
            var depth = 0
            for index in open..<text.count {
                if text[index] == "(" { depth += 1 }
                if text[index] == ")" {
                    depth -= 1
                    if depth == 0 { return index }
                }
            }
            return nil
        }

        private mutating func skipSpace() {
            while at < text.count, text[at].isWhitespace { at += 1 }
        }
    }
}

/// The days a date phrase in a query means: `today`, `2026-10-09`, `this week`,
/// `next month`, `in 3 days`, or two dates for a range.
struct DateRange: Equatable {
    var start: Day
    var end: Day

    init(start: Day, end: Day) {
        self.start = start
        self.end = end
    }

    init?(_ phrase: String, today: Day) {
        let text = phrase.trimmingCharacters(in: .whitespaces).lowercased()
        let monday = today.adding(days: -((today.weekday + 5) % 7))
        let first = Day(year: today.year, month: today.month, day: 1)
        func month(_ start: Day) -> DateRange { DateRange(start: start, end: start.adding(months: 1).adding(days: -1)) }
        switch text {
        case "today": self.init(start: today, end: today)
        case "tomorrow": self.init(start: today.adding(days: 1), end: today.adding(days: 1))
        case "yesterday": self.init(start: today.adding(days: -1), end: today.adding(days: -1))
        case "this week": self.init(start: monday, end: monday.adding(days: 6))
        case "next week": self.init(start: monday.adding(days: 7), end: monday.adding(days: 13))
        case "last week": self.init(start: monday.adding(days: -7), end: monday.adding(days: -1))
        case "this month": self = month(first)
        case "next month": self = month(first.adding(months: 1))
        case "last month": self = month(first.adding(months: -1))
        default:
            if let match = text.wholeMatch(of: /in ([0-9]+) days?/), let n = Int(match.1) {
                self.init(start: today.adding(days: n), end: today.adding(days: n))
            } else if let match = text.wholeMatch(of: /([0-9]+) days? ago/), let n = Int(match.1) {
                self.init(start: today.adding(days: -n), end: today.adding(days: -n))
            } else if let match = text.wholeMatch(of: /([0-9]{4}-[0-9]{2}-[0-9]{2})\s+([0-9]{4}-[0-9]{2}-[0-9]{2})/) {
                guard let a = Day(String(match.1)), let b = Day(String(match.2)), a <= b else { return nil }
                self.init(start: a, end: b)
            } else if let day = Day(text) {
                self.init(start: day, end: day)
            } else {
                return nil
            }
        }
    }

    /// The range of one phrase, made once for each day the query runs on
    /// rather than once for each task it tests.
    final class Cache: Sendable {
        let phrase: String
        private let last = Mutex<(today: Day, range: DateRange?)?>(nil)

        init(_ phrase: String) { self.phrase = phrase }

        func range(today: Day) -> DateRange? {
            last.withLock { last in
                if let last, last.today == today { return last.range }
                let range = DateRange(phrase, today: today)
                last = (today, range)
                return range
            }
        }
    }

    func relation(_ relation: String, _ date: Day) -> Bool? {
        switch relation {
        case "before": date < start
        case "after": date > end
        case "on", "in": date >= start && date <= end
        case "on or before": date <= end
        case "on or after": date >= start
        default: nil
        }
    }
}

extension Day {
    /// 1 is Sunday, as `Calendar` counts.
    var weekday: Int {
        Self.utc.component(.weekday, from: date)
    }
}

/// A ` ```tasks ` block's answer as the reader draws it, worked out from an
/// index off the main thread: each task with its groups, the links its text
/// needs, and the lines the query could not read.
public struct TaskQueryAnswer: Sendable {
    public struct Row: Sendable {
        public var path: String
        public var line: Int
        public var status: Character
        public var text: String
        public var groups: [String]
        public var closed: Bool
        /// The status's name when it is one of the vault's own.
        public var statusName: String?
        public var reason: String?
        public var due: String?
        public var scheduled: String?
        public var done: String?
        public var priority: String?
        public var recurring: String?
        /// Who it waits for, the epic note's name, and what blocks it
        /// (`WorkItems.blockedMark`), each shown after the reason.
        public var waiting: String?
        public var epic: String?
        public var blocked: String?
        /// The first open blocker, which the blocked mark opens.
        public var blocker: VaultTask?
    }

    public var rows: [Row] = []
    public var notUnderstood: [String] = []
    public var links: [String: String] = [:]

    /// [work] is the vault's work items when they were worked out already;
    /// else they are worked out here, for a query that asks for what only
    /// they know (blocked, blocking, epic).
    public init(_ source: String, in path: String, index: VaultIndex, today: Day, work: WorkItems? = nil, areas: Areas = Areas()) {
        let query = TasksQuery.parse(source, file: path)
        let statuses = index.statuses
        let lower = source.lowercased()
        let work = work ?? (lower.contains("block") || lower.contains("epic") ? WorkItems(index: index) : nil)
        // A task's area is read only for a query that asks for it.
        let jobs = !areas.isEmpty && lower.contains("area") ? JobNotes(index: index) : nil
        var areaOf: [String: Area?] = [:]
        let view = { (task: VaultTask) -> QueryTask in
            var view = work?.queryView(task) ?? QueryTask(task, statuses: statuses)
            if let jobs {
                let area = areaOf[task.path] ?? areas.area(of: task.path, jobs: jobs)
                areaOf[task.path] = .some(area)
                view.area = area?.id
                view.areaName = area?.name
                view.areaRank = area.flatMap { area in areas.list.firstIndex { $0.id == area.id } } ?? Int.max
            }
            return view
        }
        let found = query.run(index.tasksInOrder, today: today, view: view)
        notUnderstood = query.notUnderstood
        rows = found.map { task in
            for link in NoteParser.parse(task.task.text).links where links[link.target] == nil {
                if let target = index.resolve(link, from: task.path) { links[link.target] = target }
            }
            let status = statuses.status(task.task.status)
            let at = work?.find(task.path, line: task.task.line)
            let groupedByEpic = lower.contains("group by epic")
            return Row(
                path: task.path, line: task.task.line, status: task.task.status, text: task.task.text,
                groups: query.groups(of: view(task)), closed: statuses.isClosed(task.task.status),
                statusName: status.isDefault ? nil : status.name, reason: task.task.reason, due: task.task.due,
                scheduled: task.task.scheduled, done: task.task.done, priority: task.task.priority, recurring: task.task.recurring,
                waiting: task.task.waiting,
                epic: groupedByEpic ? nil : at.flatMap { work?.epic($0)?.name }, blocked: at.flatMap { work?.blockedMark($0) },
                blocker: at.flatMap { i in work.flatMap { work in work.blockers(i).first.map { work.tasks[$0] } } })
        }
    }
}
