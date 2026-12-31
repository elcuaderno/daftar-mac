import Foundation

/// The `[work]` table of the vault's `.daftar.toml` (`docs/specs/work-items.md`, 1).
public struct WorkSettings: Sendable, Equatable {
    /// Where `daftar-cli tasks archive` moves closed work.
    public var archiveFolder = "Tasks/Archive"
    /// A closed tree older than this many days is archived.
    public var archiveAfterDays = 90
    /// The notes `daftar-cli tasks archive` reads: right in this folder.
    public var tasksFolder = "Tasks"
    /// An epic's statuses, in the board's order, in small letters.
    public var epicStatuses = ["backlog", "planned", "active", "done", "dropped"]
    /// The statuses that close an epic: only those of [epicStatuses].
    public var epicClosed = ["done", "dropped"]
    /// The audit warns of a reason or a waiting field longer than this.
    public var reasonMax = 120

    public init() {}

    /// The settings in use: each key the vault and the computer leave out,
    /// or write with a value of the wrong type, is the default.
    public init(settings: ResolvedSettings) {
        func folder(_ key: String) -> String? {
            let folder = settings.string(key)?.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            return folder?.isEmpty == false ? folder : nil
        }
        archiveFolder = folder("work.archive_folder") ?? archiveFolder
        tasksFolder = folder("work.tasks_folder") ?? tasksFolder
        if let days = settings.int("work.archive_after_days"), days >= 0 { archiveAfterDays = days }
        if let max = settings.int("work.reason_max"), max > 0 { reasonMax = max }
        func words(_ key: String) -> [String]? {
            settings.strings(key).map { list in
                var seen: [String] = []
                for word in list.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !word.isEmpty && !seen.contains(word) {
                    seen.append(word)
                }
                return seen
            }
        }
        if let statuses = words("work.epic_statuses"), !statuses.isEmpty { epicStatuses = statuses }
        if let closed = words("work.epic_closed") { epicClosed = closed }
        epicClosed = epicClosed.filter(epicStatuses.contains)
    }

    /// An epic's status as [written] in its note: one of [epicStatuses], in
    /// any case, else the first of them.
    public func epicStatus(_ written: String?) -> String {
        let written = written?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return epicStatuses.first { $0 == written } ?? epicStatuses[0]
    }

    public func closes(_ status: String) -> Bool { epicClosed.contains(status) }
}

/// A note whose front matter has `type: epic` (`docs/specs/work-items.md`, 5.1).
public struct Epic: Sendable, Equatable, Identifiable {
    public var path: String
    /// The note's name.
    public var name: String
    /// One of `epic_statuses`.
    public var status: String
    public var target: Day?
    /// Its `id` property, shown on the card and not checked.
    public var tag: String?
    public var closed: Bool
    public var id: String { path }

    /// The context it lives in: its folder's name, "" at the vault's top.
    public var context: String {
        let parts = path.split(separator: "/")
        return parts.count > 1 ? String(parts[parts.count - 2]) : ""
    }

    /// Whether the note with [properties] is an epic: `type: epic`, the key
    /// and the value in any case.
    public static func isEpic(_ properties: [(key: String, values: [String])]) -> Bool {
        property(properties, "type")?.trimmingCharacters(in: .whitespaces).lowercased() == "epic"
    }

    /// The first value of the property [key], the key in any case.
    static func property(_ properties: [(key: String, values: [String])], _ key: String) -> String? {
        properties.first { $0.key.trimmingCharacters(in: .whitespaces).lowercased() == key }?.values.first
    }

    /// Why a status was not written.
    public enum MoveFailure: Error, Equatable {
        /// The epic's status is no longer the one the card showed.
        case moved
        /// The front matter is YAML the form cannot write back the same.
        case unwritable(String)
    }

    /// [text] with its `status` set to [status], written as the properties
    /// form writes it: one line changes, keeping its key and its quotes, or
    /// a `status` line is added at the end of the front matter. Refused when
    /// the status on disk, read as [settings] read it, is not [from].
    public static func moved(_ text: String, from: String, to status: String, settings: WorkSettings) throws -> String {
        let form = PropertySheet.read(text)
        guard var sheet = form.sheet else {
            if case .source(let reason) = form { throw MoveFailure.unwritable(reason) }
            throw MoveFailure.moved
        }
        let property = sheet.properties.first { $0.key.trimmingCharacters(in: .whitespaces).lowercased() == "status" }
        let now = settings.epicStatus(property?.value.items.first)
        guard now == from else { throw MoveFailure.moved }
        guard now != status else { return text }
        if let property {
            sheet.set(property.key, .text(status))
        } else {
            try sheet.add("status", .text(status))
        }
        return sheet.applied(to: text) ?? text
    }
}

/// The tasks of an epic, counted (`docs/specs/work-items.md`, 5.3).
public struct EpicProgress: Sendable, Equatable {
    public var done = 0
    public var canceled = 0
    public var open = 0
    public var blocked = 0
    public var waiting = 0

    public init() {}

    /// Done and open: the cancelled ones are out of it.
    public var total: Int { done + open }

    /// Done of the total; nil when the total is 0.
    public var ratio: Double? { total > 0 ? Double(done) / Double(total) : nil }
}

/// An epic on the board, with its progress.
public struct EpicCard: Sendable, Equatable, Identifiable {
    public var epic: Epic
    public var progress: EpicProgress
    public var id: String { epic.path }

    /// The epic's panel's first line in the reader (`docs/specs/work-items.md`,
    /// 5.5): `Epic · active · 2/5 done · 1 blocked · 1 waiting · target
    /// 2026-12-20`, a part that is 0 or absent left out.
    public var summary: String {
        var parts = ["Epic", epic.status]
        if progress.total > 0 { parts.append("\(progress.done)/\(progress.total) done") }
        if progress.blocked > 0 { parts.append("\(progress.blocked) blocked") }
        if progress.waiting > 0 { parts.append("\(progress.waiting) waiting") }
        if let target = epic.target { parts.append("target \(target)") }
        return parts.joined(separator: " · ")
    }
}

/// One status's column of the Epics board.
public struct EpicColumn: Sendable, Equatable, Identifiable {
    public var status: String
    public var cards: [EpicCard]
    public var id: String { status }
}

/// The Ready list's tasks of one heading of one note.
public struct ReadyGroup: Sendable, Equatable {
    public var path: String
    public var heading: String
    /// Indexes into `WorkItems.tasks`.
    public var tasks: [Int]
}

/// The Waiting list's tasks that wait on one person, team or company.
public struct WaitingGroup: Sendable, Equatable {
    /// The `waiting` value as shown, `Someone` for none.
    public var who: String
    /// Indexes into `WorkItems.tasks`.
    public var tasks: [Int]
}

/// The vault's tasks with what they mean together (`docs/specs/work-items.md`):
/// the epics and the tasks that belong to each, the `⛔` dependencies that
/// make one task blocked and another blocking, who each waits for, and the
/// Ready and Waiting lists. Worked out once from an index, so a view and a
/// query read the same answer. The rules are Daftar's on Linux (`work_items.rs`).
public struct WorkItems: Sendable {
    public let statuses: TaskStatuses
    public let settings: WorkSettings
    /// In the vault's order: by path, then line.
    public private(set) var tasks: [VaultTask] = []
    /// The shopping list's note (`docs/specs/shopping-list.md`, 1): its
    /// tasks are in no list and no count here, and still resolve an ID, a
    /// `⛔` and an epic.
    public let shopping: String?
    /// The epics, by path.
    public private(set) var epics: [String: Epic] = [:]
    /// The epic each task belongs to, by its path.
    private var epicOf: [String?] = []
    /// Whether the task's own `[epic:: …]` names an epic note.
    private var fieldResolves: [Bool] = []
    /// The task each one is a sub-task of.
    private var parents: [Int?] = []
    /// The tasks with each ID.
    private var byID: [String: [Int]] = [:]
    /// Each task by its path and line.
    private var at: [String: Int] = [:]
    /// The tasks of each epic, by its path.
    private var members: [String: [Int]] = [:]
    /// The IDs some open task waits on.
    private var awaited: Set<String> = []

    /// How much of a blocker's text a blocked task's row shows.
    static let blockerLetters = 40

    /// The work of the notes of [index] that [keep] says are shown, read
    /// with the vault's [statuses] and [settings].
    public init(index: VaultIndex, statuses: TaskStatuses? = nil, settings: WorkSettings = WorkSettings(), shopping: String? = nil,
                keep: (String) -> Bool = { _ in true }) {
        self.statuses = statuses ?? index.statuses
        self.settings = settings
        self.shopping = shopping
        let paths = index.notes.keys.filter(keep).sorted()
        for path in paths {
            let properties = index.notes[path]!.parsed.properties
            guard Epic.isEpic(properties) else { continue }
            let status = settings.epicStatus(Epic.property(properties, "status"))
            let tag = Epic.property(properties, "id")?.trimmingCharacters(in: .whitespaces)
            epics[path] = Epic(
                path: path, name: Vault.title(of: path), status: status,
                target: Epic.property(properties, "target").flatMap { Day($0.trimmingCharacters(in: .whitespaces)) },
                tag: tag?.isEmpty == false ? tag : nil, closed: settings.closes(status))
        }
        for path in paths {
            let note = index.notes[path]!
            for task in note.parsed.tasks {
                let i = tasks.count
                let parent = task.parent.flatMap { at["\(path):\($0)"] }
                let own = task.epic.map { epicNamed($0, from: path, index: index) }
                let epic = own.flatMap { $0 } ?? parent.flatMap { epicOf[$0] } ?? headingEpic(note, line: task.line, index: index)
                    ?? (epics[path] != nil ? path : nil)
                fieldResolves.append(own.map { $0 != nil } ?? true)
                epicOf.append(epic)
                parents.append(parent)
                if let id = task.id { byID[id, default: []].append(i) }
                if let epic { members[epic, default: []].append(i) }
                at["\(path):\(task.line)"] = i
                tasks.append(VaultTask(path: path, task: task))
            }
        }
        for i in tasks.indices where isOpen(i) { awaited.formUnion(tasks[i].task.dependsOn) }
    }

    /// The epic [field], an `[epic:: …]` value in the note [source], names:
    /// the note its first wikilink goes to, else the epic whose name or
    /// alias it is; nil when that is no epic.
    private func epicNamed(_ field: String, from source: String, index: VaultIndex) -> String? {
        if let match = field.firstMatch(of: /\[\[([^\[\]]+)\]\]/) {
            return index.resolve(Wikilink(String(match.1)).target, from: source).flatMap { epics[$0] == nil ? nil : $0 }
        }
        let name = field.trimmingCharacters(in: .whitespaces).lowercased()
        let sorted = epics.values.sorted { $0.path < $1.path }
        if let found = sorted.first(where: { $0.name.lowercased() == name }) { return found.path }
        return sorted.first { epic in
            index.notes[epic.path]?.parsed.aliases.contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == name } == true
        }?.path
    }

    /// The epic of the nearest heading above [line] in [note], up through
    /// the headings it is under, that is one wikilink to an epic note.
    private func headingEpic(_ note: NoteEntry, line: Int, index: VaultIndex) -> String? {
        var level = Int.max
        for heading in note.parsed.headings.reversed() where heading.line < line && heading.level < level {
            level = heading.level
            guard let match = heading.text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /\[\[([^\[\]]+)\]\]/),
                let path = index.resolve(Wikilink(String(match.1)).target, from: note.path), epics[path] != nil
            else { continue }
            return path
        }
        return nil
    }

    /// Whether [i] is in the lists and their counts: not an item of the shopping list.
    private func isListed(_ i: Int) -> Bool { shopping == nil || tasks[i].path != shopping }

    /// The tasks the lists and the counts are made from.
    public var listed: [VaultTask] { shopping == nil ? tasks : tasks.filter { $0.path != shopping } }

    /// The task on [line] (from 0) of [path].
    public func find(_ path: String, line: Int) -> Int? { at["\(path):\(line)"] }

    /// The tasks whose `🆔` is [id].
    public func withID(_ id: String) -> [Int] { byID[id] ?? [] }

    public func type(_ i: Int) -> TaskState { statuses.type(tasks[i].task.status) }

    public func isOpen(_ i: Int) -> Bool { !type(i).isFinished }

    /// The open tasks [i] waits on, in the vault's order: none when it is closed.
    public func blockers(_ i: Int) -> [Int] {
        guard isOpen(i) else { return [] }
        return Set(tasks[i].task.dependsOn.flatMap(withID).filter(isOpen)).sorted()
    }

    /// Open, and waiting on an open task.
    public func isBlocked(_ i: Int) -> Bool { !blockers(i).isEmpty }

    /// Open, and an open task waits on it.
    public func isBlocking(_ i: Int) -> Bool {
        isOpen(i) && tasks[i].task.id.map(awaited.contains) == true
    }

    /// The open tasks that wait on [i].
    public func blockedBy(_ i: Int) -> [Int] {
        guard isOpen(i), let id = tasks[i].task.id else { return [] }
        return tasks.indices.filter { isOpen($0) && tasks[$0].task.dependsOn.contains(id) }
    }

    /// What a blocked task's row says of what holds it (`docs/specs/work-items.md`,
    /// 4.1): its first open blocker's text, cut at 40 letters with `…`, and
    /// `+N` for the other open blockers; nil when nothing holds it.
    public func blockedMark(_ i: Int) -> String? {
        let blockers = blockers(i)
        guard let first = blockers.first else { return nil }
        let text = tasks[first].task.text
        var mark = text.count > Self.blockerLetters ? String(text.prefix(Self.blockerLetters)) + "…" : text
        if blockers.count > 1 { mark += " +\(blockers.count - 1)" }
        return mark
    }

    /// The epic [i] belongs to.
    public func epic(_ i: Int) -> Epic? { epicOf[i].flatMap { epics[$0] } }

    /// [task]'s row for VoiceOver (`Spoken.task`), with its marks (4.1):
    /// who it waits for, what blocks it, and its epic unless [showsEpic] is
    /// false (a row inside the epic's own panel).
    public func spoken(_ task: VaultTask, showsEpic: Bool = true, today: Day) -> String {
        let at = find(task.path, line: task.task.line)
        return Spoken.task(task.task, note: Vault.title(of: task.path), today: today,
                           blocked: at.flatMap(blockedMark), epic: showsEpic ? at.flatMap(epic)?.name : nil)
    }

    /// The first open task that blocks [task], the one its lock opens.
    public func firstBlocker(_ task: VaultTask) -> VaultTask? {
        find(task.path, line: task.task.line).flatMap { blockers($0).first }.map { tasks[$0] }
    }

    /// Whether [i]'s own `[epic:: …]` field, when it has one, names an epic note.
    public func epicFieldResolves(_ i: Int) -> Bool { fieldResolves[i] }

    /// The task [i] is a sub-task of.
    public func parent(_ i: Int) -> Int? { parents[i] }

    /// The tasks of the epic at [path], in the vault's order.
    public func epicTasks(_ path: String) -> [Int] { members[path] ?? [] }

    /// The epic at [path]'s tasks, counted.
    public func progress(_ path: String) -> EpicProgress {
        var progress = EpicProgress()
        for i in epicTasks(path) {
            let status = statuses.status(tasks[i].task.status)
            switch status.category {
            case .completed?: progress.done += 1
            case .canceled?: progress.canceled += 1
            default:
                guard !status.isClosed else { continue }
                progress.open += 1
                if isBlocked(i) { progress.blocked += 1 }
                if status.type == .onHold { progress.waiting += 1 }
            }
        }
        return progress
    }

    /// The card of the epic at [path], nil when it is no epic.
    public func card(_ path: String) -> EpicCard? {
        epics[path].map { EpicCard(epic: $0, progress: progress(path)) }
    }

    /// The Epics board: a column for each open status in the settings'
    /// order, and the closed ones, which the board folds into one Closed
    /// column. In a column the soonest target first, those with none
    /// after, then by name, then by path.
    public func board() -> (columns: [EpicColumn], closed: [EpicColumn]) {
        var columns: [EpicColumn] = [], closed: [EpicColumn] = []
        for status in settings.epicStatuses {
            let cards = epics.values.filter { $0.status == status }.map { EpicCard(epic: $0, progress: progress($0.path)) }
                .sorted { a, b in
                    switch (a.epic.target, b.epic.target) {
                    case let (x?, y?) where x != y: return x < y
                    case (_?, nil): return true
                    case (nil, _?): return false
                    default: break
                    }
                    let names = a.epic.name.localizedStandardCompare(b.epic.name)
                    return names != .orderedSame ? names == .orderedAscending : a.epic.path < b.epic.path
                }
            let column = EpicColumn(status: status, cards: cards)
            if settings.closes(status) { closed.append(column) } else { columns.append(column) }
        }
        return (columns, closed)
    }

    /// The tasks to do now: open, not on hold, not blocked, and with no
    /// start or scheduled day after [today]. By note, then heading in the
    /// note's order; in a heading by due day (none last), priority, then line.
    public func ready(today: Day) -> [ReadyGroup] {
        func due(_ day: String?) -> Bool { day.flatMap(Day.init).map { $0 <= today } ?? true }
        let picked = tasks.indices.filter { i in
            let task = tasks[i].task
            return isListed(i) && isOpen(i) && type(i) != .onHold && !isBlocked(i) && due(task.start) && due(task.scheduled)
        }
        var groups: [ReadyGroup] = []
        var place: [String: Int] = [:]
        for i in picked {
            let key = tasks[i].path + "\n" + tasks[i].task.section
            if let at = place[key] {
                groups[at].tasks.append(i)
            } else {
                place[key] = groups.count
                groups.append(ReadyGroup(path: tasks[i].path, heading: tasks[i].task.section, tasks: [i]))
            }
        }
        for g in groups.indices {
            groups[g].tasks.sort { a, b in
                let x = tasks[a].task, y = tasks[b].task
                if (x.due ?? "9999") != (y.due ?? "9999") { return (x.due ?? "9999") < (y.due ?? "9999") }
                let rx = TaskBoard.rank(x.priority), ry = TaskBoard.rank(y.priority)
                return rx != ry ? rx < ry : x.line < y.line
            }
        }
        return groups
    }

    /// Ready of the notes [within] keeps, a focus's area: what blocks a task
    /// is still read from every note, so a task blocked from another area's
    /// note is not ready.
    public func ready(today: Day, within keep: (String) -> Bool) -> [ReadyGroup] {
        ready(today: today).filter { keep($0.path) }
    }

    /// Waiting of the notes [within] keeps, a focus's area.
    public func waiting(within keep: (String) -> Bool) -> [WaitingGroup] {
        waiting().compactMap { group in
            var group = group
            group.tasks = group.tasks.filter { keep(tasks[$0].path) }
            return group.tasks.isEmpty ? nil : group
        }
    }

    /// The Epics board of the epics whose note [within] keeps, a focus's area.
    public func board(within keep: (String) -> Bool) -> (columns: [EpicColumn], closed: [EpicColumn]) {
        let all = board()
        func kept(_ columns: [EpicColumn]) -> [EpicColumn] {
            columns.map { column in
                var column = column
                column.cards = column.cards.filter { keep($0.epic.path) }
                return column
            }
        }
        return (kept(all.columns), kept(all.closed))
    }

    /// The first day after [today] an open task that is not on hold starts
    /// or is scheduled on: when an empty Ready fills again.
    public func nextStart(today: Day) -> Day? {
        tasks.indices.filter { isListed($0) && isOpen($0) && type($0) != .onHold }
            .flatMap { [tasks[$0].task.start, tasks[$0].task.scheduled] }
            .compactMap { $0.flatMap(Day.init) }
            .filter { $0 > today }
            .min()
    }

    /// The tasks waiting on someone: open, and on hold or with a `waiting`
    /// field. By who (in any case, a wikilink by its text), `Someone` for
    /// none and last; in a group the oldest `⏳` first, then by place.
    public func waiting() -> [WaitingGroup] {
        var groups: [String: WaitingGroup] = [:]
        for i in tasks.indices where isListed(i) && isOpen(i) && (type(i) == .onHold || tasks[i].task.waiting != nil) {
            let who = tasks[i].task.waiting.map(Self.waitingName)
            groups[who?.lowercased() ?? "\u{10FFFF}", default: WaitingGroup(who: who ?? "Someone", tasks: [])].tasks.append(i)
        }
        return groups.sorted { $0.key < $1.key }.map { _, group in
            var group = group
            group.tasks.sort { ((tasks[$0].task.scheduled ?? "9999"), $0) < ((tasks[$1].task.scheduled ?? "9999"), $1) }
            return group
        }
    }

    /// Who a `waiting` value names, as shown: a value that is one wikilink
    /// by its text (its alias, else its target's name), else the value as written.
    public static func waitingName(_ value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespaces)
        guard let match = value.wholeMatch(of: /\[\[([^\[\]]+)\]\]/) else { return value }
        let link = Wikilink(String(match.1))
        return link.alias ?? Vault.title(of: link.target)
    }

    /// [i] as a query sees it, with its blocks and its epic.
    public func queryTask(_ i: Int) -> QueryTask {
        var task = QueryTask(tasks[i], statuses: statuses)
        task.blocked = isBlocked(i)
        task.blocking = isBlocking(i)
        task.epic = epic(i)?.name
        return task
    }

    /// [task] as a query sees it: with its blocks and its epic when it is
    /// one of these tasks.
    public func queryView(_ task: VaultTask) -> QueryTask {
        find(task.path, line: task.task.line).map(queryTask) ?? QueryTask(task, statuses: statuses)
    }

    /// A new ID for a task of the note at [path] (`docs/specs/work-items.md`,
    /// 3.2): the note's `prefix`, drawn by [random] again until no task of
    /// [index] has it.
    public static func newID(index: VaultIndex, path: String, random: (Int) -> Int = { Int.random(in: 0..<$0) }) -> String {
        let taken = Set(index.notes.values.flatMap { $0.parsed.tasks.compactMap(\.id) })
        let prefix = index.notes[path].flatMap { TaskIds.prefix($0.parsed.properties) }
        return TaskIds.draw(prefix: prefix, taken: taken.contains, random: random)
    }
}
