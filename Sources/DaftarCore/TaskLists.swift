import Foundation

/// How the lists of tasks are made: which group of the Today page a task is
/// in, how a long group is cut into projects, and which rows are sub-tasks
/// of another row. Pure, so the page, the menu bar, the badges and the
/// digest all count the same tasks.
public enum TaskLists {
    /// The open tasks of the Today page.
    public struct Groups: Sendable, Equatable {
        /// A `📅` due day that has passed: a deadline that was missed.
        public var overdue: [VaultTask] = []
        /// A `⏳` scheduled day that has passed, with no due day: a plan
        /// that slipped, which is not a missed deadline.
        public var slipped: [VaultTask] = []
        public var today: [VaultTask] = []
        public var upcoming: [VaultTask] = []
        /// Every task under way, by its status's type, dated or not: a
        /// dated one is in its day's group too.
        public var inProgress: [VaultTask] = []
        /// Open tasks that wait on someone or something: on hold, with a
        /// `waiting` field or with a `[reason:: …]`, with no day ahead, and
        /// not overdue, due today or under way (`docs/specs/redesign.md`,
        /// 7.3): kept out of Slipped, since no one can do them now.
        public var waiting: [VaultTask] = []
        /// Tasks done in the seven days that end today.
        public var doneThisWeek = 0

        public init() {}
    }

    /// Whether [path] is in one of [folders], the vault's `tasks.folders`.
    /// With no folder named, every note is.
    public static func inFolders(_ path: String, _ folders: [String]) -> Bool {
        if folders.isEmpty { return true }
        return folders.contains { folder in
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            return path.hasPrefix(prefix) || path == folder || path == folder + ".md"
        }
    }

    /// A box in a note that is no task file, with no day: a checklist
    /// item of that note, which the lists leave out unless asked.
    public static func isChecklist(_ task: VaultTask, folders: [String]) -> Bool {
        task.task.day == nil && !inFolders(task.path, folders)
    }

    /// The groups of [tasks] for [today], with the days up to [days] ahead
    /// as upcoming. Each group is in the board's order: by day, then by
    /// priority, then by where the task is.
    public static func groups(_ tasks: some Sequence<VaultTask>, today: Day, days: Int = 7, statuses: TaskStatuses = .current,
                              folders: [String] = []) -> Groups {
        let horizon = today.adding(days: days), weekAgo = today.adding(days: -6)
        var groups = Groups()
        for task in tasks {
            let type = statuses.type(task.task.status)
            if statuses.isClosed(task.task.status) {
                if type == .done, let done = task.task.done.flatMap(Day.init), done >= weekAgo, done <= today { groups.doneThisWeek += 1 }
                continue
            }
            let doing = type == .inProgress
            let held = type == .onHold || task.task.waiting != nil || task.task.reason != nil
            guard let text = task.task.day, let day = Day(text) else {
                if isChecklist(task, folders: folders) { continue }
                if doing { groups.inProgress.append(task) } else if held { groups.waiting.append(task) }
                continue
            }
            if doing { groups.inProgress.append(task) }
            if day < today {
                if task.task.due != nil {
                    groups.overdue.append(task)
                } else if doing {
                    // Under way: in progress, not a plan that slipped.
                } else if held {
                    groups.waiting.append(task)
                } else {
                    groups.slipped.append(task)
                }
            } else if day == today {
                groups.today.append(task)
            } else if day <= horizon {
                groups.upcoming.append(task)
            }
        }
        groups.overdue = TaskBoard.sortedOpen(groups.overdue)
        groups.slipped = TaskBoard.sortedOpen(groups.slipped)
        groups.today = TaskBoard.sortedOpen(groups.today)
        groups.upcoming = TaskBoard.sortedOpen(groups.upcoming)
        groups.inProgress = TaskBoard.sortedOpen(groups.inProgress)
        groups.waiting = TaskBoard.sortedOpen(groups.waiting)
        return groups
    }

    /// Which part of Do today a task is in, for the mark before its text.
    public enum DoToday: Sendable, Equatable {
        /// A due day [days] before today: `3d late`, in red.
        case overdue(days: Int)
        case due
        /// The purple half circle.
        case inProgress

        /// The words before the task's text: `3d late` for an overdue one.
        public var mark: String? {
            if case .overdue(let days) = self { return "\(days)d late" }
            return nil
        }
    }

    /// One who the tasks of Waiting wait on, and the tasks.
    public struct Waiting: Sendable, Equatable, Identifiable {
        /// The `waiting` value as shown, `Someone` for none.
        public var who: String
        public var tasks: [VaultTask]
        public var id: String { who }
    }

    /// How many of a task's sub-tasks are done.
    public struct Progress: Sendable, Equatable, Hashable {
        public var done: Int
        public var total: Int
    }

    /// One row of a list: a task, with the sub-tasks of it that are in the
    /// same list folded under it.
    public struct Row: Sendable, Equatable, Identifiable {
        public var task: VaultTask
        /// Its sub-tasks in this list, at any depth, in the note's order.
        public var children: [VaultTask] = []
        /// Its direct sub-tasks in the note, done and all; nil with none.
        public var progress: Progress?
        /// The text of the task it is a sub-task of, when that task is not
        /// a row of this list: what says where an orphan belongs.
        public var parent: String?
        public var id: String { task.id }

        public init(task: VaultTask, children: [VaultTask] = [], progress: Progress? = nil, parent: String? = nil) {
            self.task = task
            self.children = children
            self.progress = progress
            self.parent = parent
        }
    }

    /// The rows of one project of one note.
    public struct Section: Sendable, Equatable, Identifiable {
        public var path: String
        /// The project's heading; empty for tasks above every heading.
        public var project: String
        public var rows: [Row]
        public var id: String { path + "\u{1}" + project }

        public init(path: String, project: String, rows: [Row]) {
            self.path = path
            self.project = project
            self.rows = rows
        }
        /// The tasks in it, sub-tasks counted.
        public var count: Int { rows.reduce(0) { $0 + 1 + $1.children.count } }
    }

    /// [tasks] cut into projects, in the order each project first comes in
    /// [tasks], with sub-tasks under their parents. [siblings] gives every
    /// task of a note, closed ones too: the progress is counted from them.
    public static func sections(_ tasks: [VaultTask], statuses: TaskStatuses = .current, siblings: (String) -> [ParsedTask]) -> [Section] {
        let listed = Set(tasks.map(\.id))
        var notes: [String: [Int: ParsedTask]] = [:]
        func note(_ path: String) -> [Int: ParsedTask] {
            if let known = notes[path] { return known }
            let made = Dictionary(siblings(path).map { ($0.line, $0) }, uniquingKeysWith: { first, _ in first })
            notes[path] = made
            return made
        }
        var sections: [Section] = []
        var sectionAt: [String: Int] = [:]
        var rowAt: [String: (section: Int, row: Int)] = [:]
        // Parents before their sub-tasks, whatever the list's order: a sub-task is put under a row that is there.
        var later: [VaultTask] = []
        func top(_ task: VaultTask) -> String? {
            let lines = note(task.path)
            var found: String?
            var line = task.task.parent
            var steps = 0
            while let at = line, let parent = lines[at], steps < 32 {
                let id = "\(task.path):\(at)"
                if listed.contains(id) { found = id }
                line = parent.parent
                steps += 1
            }
            return found
        }
        for task in tasks {
            if top(task) != nil {
                later.append(task)
                continue
            }
            let key = task.path + "\u{1}" + task.task.group
            let at: Int
            if let known = sectionAt[key] {
                at = known
            } else {
                at = sections.count
                sectionAt[key] = at
                sections.append(Section(path: task.path, project: task.task.group, rows: []))
            }
            let lines = note(task.path)
            var row = Row(task: task)
            let own = lines.values.filter { $0.parent == task.task.line && statuses.type($0.status) != .cancelled && statuses.type($0.status) != .nonTask }
            if !own.isEmpty { row.progress = Progress(done: own.count { statuses.type($0.status) == .done }, total: own.count) }
            if let parent = task.task.parent, let above = lines[parent] { row.parent = above.text }
            rowAt[task.id] = (at, sections[at].rows.count)
            sections[at].rows.append(row)
        }
        for task in later.sorted(by: { ($0.path, $0.task.line) < ($1.path, $1.task.line) }) {
            guard let id = top(task), let place = rowAt[id] else { continue }
            sections[place.section].rows[place.row].children.append(task)
        }
        return sections
    }

    /// The rows of the Today page a key can stand on, in the page's order:
    /// each project's heading where a card has headings, then the rows it
    /// shows. What is folded has no place in it, so a key never lands on
    /// a row that is not drawn.
    public struct Cursor: Sendable, Equatable {
        public struct Place: Sendable, Equatable, Identifiable {
            /// The card and the row or heading in it: a task under way is in two cards, at two places.
            public var id: String
            public var card: String
            /// The fold id of the project it is in (`TodayFolds.id(card:section:)`).
            public var section: String
            /// Nil for a project's heading.
            public var task: VaultTask?
            /// Whether its card has headings, so its project can be folded.
            public var folds: Bool
        }

        public var places: [Place] = []

        public init(_ places: [Place] = []) { self.places = places }

        /// One card of the page: its title, its tasks cut into projects, and whether it may start folded.
        public struct Card: Sendable {
            public var title: String
            public var sections: [Section]
            public var folds: Bool

            public init(title: String, sections: [Section], folds: Bool = true) {
                self.title = title
                self.sections = sections
                self.folds = folds
            }
        }

        public static func id(card: String, task: String) -> String { card + "\u{2}" + task }

        /// The places of [cards] with [folds] as the page draws them.
        public init(cards: [Card], folds: TodayFolds) {
            for card in cards {
                let count = card.sections.reduce(0) { $0 + $1.count }
                let headed = TodayFolds.isHeaded(count: count, sections: card.sections.count)
                for section in card.sections {
                    let fold = TodayFolds.id(card: card.title, section: section.id)
                    if headed { places.append(Place(id: fold, card: card.title, section: fold, task: nil, folds: true)) }
                    guard folds.isOpen(card: card.title, section: section.id, count: count, sections: card.sections.count, folds: card.folds) else { continue }
                    for row in section.rows {
                        places.append(Place(id: Self.id(card: card.title, task: row.id), card: card.title, section: fold, task: row.task, folds: headed))
                        guard folds.showsSubTasks(card: card.title, row: row.id, children: row.children.count) else { continue }
                        for child in row.children {
                            places.append(Place(id: Self.id(card: card.title, task: child.id), card: card.title, section: fold, task: child, folds: headed))
                        }
                    }
                }
            }
        }

        public func place(_ id: String?) -> Place? { id.flatMap { id in places.first { $0.id == id } } }

        /// The place [by] steps from [id], stopping at the ends. With no
        /// place yet, or one that is gone, a step down is the first place
        /// and a step up the last. Nil only when the page has no row.
        public func moved(from id: String?, by steps: Int) -> String? {
            guard !places.isEmpty else { return nil }
            guard let id, let at = places.firstIndex(where: { $0.id == id }) else {
                return steps < 0 ? places.last?.id : places.first?.id
            }
            return places[min(max(at + steps, 0), places.count - 1)].id
        }

        /// The place that takes the selection when [id] leaves the page (a
        /// task ticked, or moved to another day): the next one, else the one
        /// before. The same task in another card leaves with it, so it is never the answer.
        public func after(removing id: String) -> String? {
            guard let at = places.firstIndex(where: { $0.id == id }) else { return nil }
            let gone = places[at].task?.id
            func stays(_ place: Place) -> Bool { place.id != id && (gone == nil || place.task?.id != gone) }
            return places[(at + 1)...].first(where: stays)?.id ?? places[..<at].last(where: stays)?.id
        }

        /// [id] when it is still a place, else the place that now stands
        /// where it stood ([at], the index it had): a row that left by
        /// another hand gives the selection to the row that moved up.
        public func resolved(_ id: String?, at: Int) -> String? {
            guard let id else { return nil }
            if places.contains(where: { $0.id == id }) { return id }
            return places.isEmpty ? nil : places[min(max(at, 0), places.count - 1)].id
        }

        public func index(of id: String?) -> Int? { id.flatMap { id in places.firstIndex { $0.id == id } } }

        /// Whether the project of [place] shows its rows: a row is a place only while it does.
        public func isOpen(_ place: Place) -> Bool {
            places.contains { $0.section == place.section && $0.task != nil }
        }
    }

    /// The line of the heading [section] is filed under in its note, found
    /// by the line of its first task, never by the heading's name: a note
    /// with two `## Work` sections has two places. A project is the nearest
    /// heading of level 1 or 2 above the task (`ParsedTask.project`), else
    /// the nearest heading of any level (`ParsedTask.section`). Nil for
    /// tasks above every heading, and when [headings] no longer has it.
    public static func headingLine(of section: Section, in headings: [Heading]) -> Int? {
        guard !section.project.isEmpty, let first = section.rows.first?.task.task else { return nil }
        let above = headings.filter { $0.line < first.line }
        let heading = first.project.isEmpty ? above.last : above.last { $0.level <= 2 }
        guard let heading, heading.text == section.project else { return nil }
        return heading.line
    }

    /// Quick add's task: [text] as typed, made on [today] and scheduled for
    /// it, so it is in Due today at once. The fields New Task's form starts
    /// with, so the line is the one New Task writes. What was typed is read
    /// as a task's line is: a date or a priority typed is that field, and
    /// kept (one `⏳`, the typed one), and a whole task line pasted is that
    /// task, not a task inside a task. Nil for a blank line.
    public static func quickTask(_ text: String, today: Day) -> TaskFields? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var fields = TaskLine.fields(text) ?? TaskLine.fields("- [ ] " + text),
            !fields.text.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        fields.created = fields.created ?? today.description
        fields.scheduled = fields.scheduled ?? today.description
        return fields
    }

    /// One list of the menu bar's popover: its rows and how many it left out.
    public struct MenuSlice: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable { case inProgress, overdue, today }
        public var kind: Kind
        public var tasks: [VaultTask]
        /// The tasks of the group that are not shown, for "and N more in Today".
        public var hidden: Int
        public var id: Kind { kind }
        public var title: String {
            switch kind {
            case .inProgress: "In progress"
            case .overdue: "Overdue"
            case .today: "Due today"
            }
        }
        /// Every task of the slice, shown or not.
        public var total: Int { tasks.count + hidden }
    }

    /// The popover's lists: what is under way (at most [inProgress]), what
    /// is overdue, what is due today, sharing [limit] rows. Each list that
    /// has tasks gets one row first, then the rows left go in that order,
    /// so a long overdue list never hides that something is due today. A
    /// task under way with a day is in two groups; it is shown in the first
    /// and counted there only. A group with no task gives no slice.
    public static func menu(_ groups: Groups, limit: Int = 10, inProgress cap: Int = 3) -> [MenuSlice] {
        var seen = Set<String>()
        var lists: [(MenuSlice.Kind, [VaultTask])] = []
        for (kind, tasks) in [(MenuSlice.Kind.inProgress, groups.inProgress), (.overdue, groups.overdue), (.today, groups.today)] {
            let fresh = tasks.filter { !seen.contains($0.id) }
            seen.formUnion(fresh.map(\.id))
            if !fresh.isEmpty { lists.append((kind, fresh)) }
        }
        func most(_ kind: MenuSlice.Kind, _ count: Int) -> Int { kind == .inProgress ? min(count, cap) : count }
        var shown = Array(repeating: 0, count: lists.count)
        var left = max(0, limit)
        // Every list here has a task, and a cap of at least one.
        for index in lists.indices where left > 0 && most(lists[index].0, 1) > 0 {
            shown[index] = 1
            left -= 1
        }
        for index in lists.indices where left > 0 {
            let more = min(left, most(lists[index].0, lists[index].1.count) - shown[index])
            shown[index] += more
            left -= more
        }
        return lists.indices.map { index in
            let (kind, tasks) = lists[index]
            return MenuSlice(kind: kind, tasks: Array(tasks.prefix(shown[index])), hidden: tasks.count - shown[index])
        }
    }

    /// The morning digest's words, from the tasks it is about; nil when there
    /// is none, so no digest is sent. The title says the most pressing
    /// group: what is due today, else what is overdue (and what slipped),
    /// else what slipped; never "Nothing due today" on an alert that came.
    /// The body names up to five due today, then, while fewer than five
    /// are, up to three overdue, and counts what it did not name.
    public static func digest(due: [VaultTask], overdue: [VaultTask], slipped: [VaultTask]) -> (title: String, body: String)? {
        guard !due.isEmpty || !overdue.isEmpty || !slipped.isEmpty else { return nil }
        func names(_ tasks: [VaultTask], _ count: Int, _ mark: String = "") -> [String] {
            tasks.prefix(count).map { "• " + TaskText.plain($0.task.text) + mark }
        }
        let title: String
        if !due.isEmpty {
            title = "\(due.count) due today"
        } else if !overdue.isEmpty {
            title = "\(overdue.count) overdue" + (slipped.isEmpty ? "" : ", \(slipped.count) slipped")
        } else {
            title = "\(slipped.count) slipped"
        }
        var lines = names(due, 5)
        if due.count > 5 { lines.append("and \(due.count - 5) more due today") }
        let overdueNamed = due.count < 5 ? min(overdue.count, 3) : 0
        lines += names(overdue, overdueNamed, " (overdue)")
        if due.isEmpty && overdue.isEmpty { lines += names(slipped, 3) }
        // What the title and the names have not said.
        var counts: [String] = []
        if overdue.count > overdueNamed { counts.append(overdueNamed == 0 ? "\(overdue.count) overdue" : "\(overdue.count - overdueNamed) more overdue") }
        let slippedNamed = due.isEmpty && overdue.isEmpty ? min(slipped.count, 3) : 0
        if slipped.count > slippedNamed, !due.isEmpty || slippedNamed > 0 {
            counts.append(slippedNamed == 0 ? "\(slipped.count) slipped" : "\(slipped.count - slippedNamed) more slipped")
        }
        if !counts.isEmpty { lines.append(counts.joined(separator: " · ")) }
        return (title, lines.joined(separator: "\n"))
    }

    /// The text of a `tasks.folders` value as the folders it names.
    public static func folders(_ values: [String]) -> [String] {
        values.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }.filter { !$0.isEmpty }
    }
}

/// A day next to today in a few letters: what a row says in place of
/// `2026-10-14`, which the eye has to work out.
public enum RelativeDay {
    static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "today", "tomorrow", "Thu" for a day of the coming week, "12 Dec"
    /// after it; "yesterday", "5 days late" for a due day that passed and
    /// "5 days ago" for any other.
    public static func label(_ day: Day, today: Day, due: Bool = false) -> String {
        let days = today.days(to: day)
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case 2...6: return weekdays[day.weekdayFromMonday]
        case 7...:
            let text = "\(day.day) \(months[day.month - 1])"
            return day.year == today.year ? text : "\(text) \(day.year)"
        default: return span(-days) + (due ? " late" : " ago")
        }
    }

    /// "5 days", "3 weeks", "4 months": coarser as it grows.
    public static func span(_ days: Int) -> String {
        if days < 14 { return Spoken.count(days, "day") }
        if days < 70 { return Spoken.count(days / 7, "week") }
        return Spoken.count(days / 30, "month")
    }
}

/// A task's sentence as the parts a row draws: Markdown's marks are for the
/// note's source, and a list shows what they mean.
public enum TaskText {
    public enum Run: Sendable, Equatable {
        case plain(String)
        case bold(String)
        case italic(String)
        case code(String)
        case highlight(String)
        case strikethrough(String)
        case tag(String)
        /// A wikilink: what it shows, and its target as written (`Note#Heading`).
        case link(label: String, target: String)
        /// A Markdown link to the web or to a note.
        case web(label: String, address: String)

        /// The letters the run shows.
        public var text: String {
            switch self {
            case .plain(let text), .bold(let text), .italic(let text), .code(let text), .highlight(let text), .strikethrough(let text), .tag(let text): text
            case .link(let label, _), .web(let label, _): label
            }
        }
    }

    nonisolated(unsafe) private static let pattern =
        /`([^`]+)`|\[\[([^\]|]+)(?:\|([^\]]+))?\]\]|\[([^\]]+)\]\(<?([^)\s>]+)>?\)|\*\*([^*]+)\*\*|==(?:[🔴🟠🟡🟢🔵🟣])?([^=]+)==|\b_([^_\s][^_]*)_\b|(^|\s)(#[\p{L}][\p{L}\p{N}_\/-]*)|~~([^~]+)~~|\*([^*\s](?:[^*]*[^*\s])?)\*/

    public static func runs(_ text: String) -> [Run] {
        // No mark, no pattern: most task lines are plain.
        guard text.utf8.contains(where: { $0 == 0x60 || $0 == 0x5B || $0 == 0x2A || $0 == 0x3D || $0 == 0x5F || $0 == 0x23 || $0 == 0x7E }) else {
            return text.isEmpty ? [] : [.plain(text)]
        }
        var runs: [Run] = []
        var at = text.startIndex
        func plain(_ part: Substring) {
            guard !part.isEmpty else { return }
            if case .plain(let before) = runs.last {
                runs[runs.count - 1] = .plain(before + part)
            } else {
                runs.append(.plain(String(part)))
            }
        }
        for match in text.matches(of: pattern) {
            plain(text[at..<match.range.lowerBound])
            at = match.range.upperBound
            if let code = match.1 {
                runs.append(.code(String(code)))
            } else if let target = match.2 {
                runs.append(.link(label: match.3.map(String.init) ?? label(of: String(target)), target: String(target)))
            } else if let label = match.4, let address = match.5 {
                runs.append(.web(label: String(label), address: String(address)))
            } else if let bold = match.6 {
                runs.append(.bold(String(bold)))
            } else if let highlight = match.7 {
                runs.append(.highlight(String(highlight)))
            } else if let italic = match.8 {
                runs.append(.italic(String(italic)))
            } else if let tag = match.10 {
                plain(match.9 ?? "")
                runs.append(.tag(String(tag)))
            } else if let struck = match.11 {
                runs.append(.strikethrough(String(struck)))
            } else if let italic = match.12 {
                runs.append(.italic(String(italic)))
            }
        }
        plain(text[at...])
        return runs
    }

    /// What `[[Folder/Note#Heading]]` shows with no label: `Note › Heading`.
    public static func label(of target: String) -> String {
        let parts = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let note = parts[0].split(separator: "/").last.map(String.init) ?? ""
        let heading = parts.count > 1 ? String(parts[1]) : ""
        return [note, heading].filter { !$0.isEmpty }.joined(separator: " › ")
    }

    /// The text with no marks at all: for a notification or a tooltip.
    public static func plain(_ text: String) -> String { runs(text).map(\.text).joined() }

    /// The notes a task names, each once, in order: a row offers them as
    /// places to go, since the task says what and its note says how.
    public static func links(_ text: String) -> [(label: String, target: String)] {
        var seen = Set<String>()
        return runs(text).compactMap { run in
            guard case .link(let label, let target) = run, seen.insert(target).inserted else { return nil }
            return (label, target)
        }
    }
}

extension TaskLists.Groups {
    /// Do today (`docs/specs/redesign.md`, 7.2): the overdue, then the
    /// day's own, then the ones under way, each task once, in the first
    /// part it is in, with the mark of that part.
    public func doToday(today: Day) -> [(task: VaultTask, part: TaskLists.DoToday)] {
        var seen = Set<String>()
        var out: [(task: VaultTask, part: TaskLists.DoToday)] = []
        for task in overdue where seen.insert(task.id).inserted {
            out.append((task, .overdue(days: task.task.due.flatMap(Day.init).map { $0.days(to: today) } ?? 0)))
        }
        for task in self.today where seen.insert(task.id).inserted { out.append((task, .due)) }
        for task in inProgress where seen.insert(task.id).inserted { out.append((task, .inProgress)) }
        return out
    }

    /// The tasks of Do today, in its order.
    public func doTodayTasks(today: Day) -> [VaultTask] { doToday(today: today).map(\.task) }

    /// The tasks under way that Do today shows as such: not overdue and not due today.
    public var inProgressOnly: [VaultTask] {
        let elsewhere = Set((overdue + today).map(\.id))
        return inProgress.filter { !elsewhere.contains($0.id) }
    }

    /// Waiting by who it waits on (`WorkItems.waitingName`), as the Waiting
    /// view groups it: by name in any case, `Someone` for none and last;
    /// in a group the oldest `⏳` first, then by place.
    public var waitingByWho: [TaskLists.Waiting] {
        var groups: [String: TaskLists.Waiting] = [:]
        for task in waiting {
            let who = task.task.waiting.map(WorkItems.waitingName)
            groups[who?.lowercased() ?? "\u{10FFFF}", default: TaskLists.Waiting(who: who ?? "Someone", tasks: [])].tasks.append(task)
        }
        return groups.sorted { $0.key < $1.key }.map { _, group in
            var group = group
            group.tasks.sort { ($0.task.scheduled ?? "9999", $0.path, $0.task.line) < ($1.task.scheduled ?? "9999", $1.path, $1.task.line) }
            return group
        }
    }
}
