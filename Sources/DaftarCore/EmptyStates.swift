import Foundation

/// What an empty state's one button does. The app maps it to its own command.
public enum EmptyAction: Sendable, Equatable {
    case capture
    case newTask
    /// New Note in [folder] (`""` the root), named [name] when it is not
    /// empty, starting with [text].
    case newNote(folder: String, name: String = "", text: String = "")
    /// New Note with an epic's front matter, in [folder].
    case newEpicNote(folder: String, text: String)
    case showUpcoming, showAllNotes, showChecklists, showClosed, clearFilter, clearFocus, syncNow, chooseCalendars
    case openVault, addVault, searchByMeaning, openWeeklyReview, openDaftarToml, close

    /// The button's label.
    public var label: String {
        switch self {
        case .capture: "Capture"
        case .newTask: "New Task"
        case .newNote(_, let name, _): name.isEmpty ? "New Note" : "New Note “\(name)”"
        case .newEpicNote: "New Epic Note"
        case .showUpcoming: "Show Upcoming"
        case .showAllNotes: "Show All Notes"
        case .showChecklists: "Show Checklists"
        case .showClosed: "Show Closed"
        case .clearFilter: "Clear Filter"
        case .clearFocus: "Clear Focus"
        case .syncNow: "Sync Now"
        case .chooseCalendars: "Choose Calendars"
        case .openVault: "Open Vault…"
        case .addVault: "Add a Vault"
        case .searchByMeaning: "Search by Meaning"
        case .openWeeklyReview: "Open Weekly Review"
        case .openDaftarToml: "Open .daftar.toml"
        case .close: "Close"
        }
    }

    /// Whether it writes the vault, so a read-only vault leaves it out.
    public var writes: Bool {
        switch self {
        case .capture, .newTask, .newNote, .newEpicNote: true
        default: false
        }
    }
}

/// An empty place: its icon's key (`docs/specs/redesign.md` in daftar-linux,
/// section 11.3), a title, one line and at most one action.
public struct EmptyState: Sendable, Equatable {
    public var icon: String
    public var title: String
    /// One sentence; code in it (`job_stage`, `[w]`) is between backticks.
    public var line: String
    public var action: EmptyAction?

    public init(icon: String, title: String, line: String, action: EmptyAction?) {
        self.icon = icon
        self.title = title
        self.line = line
        self.action = action
    }

    /// The state in a vault that can be written or not: in a read-only one,
    /// an action that writes is not shown (Sync Now stays: a read-only clone pulls).
    public func writable(_ writable: Bool) -> EmptyState {
        var state = self
        if !writable, action?.writes == true { state.action = nil }
        return state
    }
}

/// The words of every empty place (section 11.2), one function per place,
/// from the facts it needs. The three apps say the same words.
public enum EmptyStates {
    /// What the board knows when it shows no card.
    public struct BoardFacts: Sendable, Equatable {
        /// The filter as typed.
        public var query = ""
        /// The note chosen in the note menu, by its title.
        public var note: String?
        /// Checklists are hidden, and some would show.
        public var checklistsWouldShow = false
        /// Checklists are hidden, and they would match the filter.
        public var checklistsWouldMatch = false
        /// The vault has a task, open or closed.
        public var anyTask = false
        /// The vault has an open task.
        public var anyOpen = false

        public init(query: String = "", note: String? = nil, checklistsWouldShow: Bool = false, checklistsWouldMatch: Bool = false,
                    anyTask: Bool = false, anyOpen: Bool = false) {
            self.query = query
            self.note = note
            self.checklistsWouldShow = checklistsWouldShow
            self.checklistsWouldMatch = checklistsWouldMatch
            self.anyTask = anyTask
            self.anyOpen = anyOpen
        }
    }

    /// The query as a title quotes it: trimmed.
    private static func quoted(_ query: String) -> String { "“\(query.trimmingCharacters(in: .whitespaces))”" }

    /// A day as a line says it, in the app's style (`RelativeDay.label`): `tomorrow`, `Thu`, `12 Dec`.
    static func day(_ day: Day, today: Day) -> String { RelativeDay.label(day, today: today) }

    /// The Inbox: [path] the inbox note, [exists] whether it is there.
    public static func inbox(path: String, exists: Bool) -> EmptyState {
        exists
            ? EmptyState(icon: "inbox", title: "Inbox zero", line: "Everything you captured has found its note.", action: .capture)
            : EmptyState(icon: "inbox", title: "No inbox yet", line: "Capture writes to `\(path)`, and each item waits here until it moves.", action: .capture)
    }

    /// Today with nothing due: the next dated open task of [tasks] after [today], if any.
    public static func doToday(_ tasks: [VaultTask], today: Day, statuses: TaskStatuses = .current) -> EmptyState {
        let after = today.description
        let next = tasks.filter { !statuses.isClosed($0.task.status) }
            .compactMap { task in task.task.day.flatMap { $0 > after ? ($0, task) : nil } }
            .min { a, b in (a.0, a.1.path, a.1.task.line) < (b.0, b.1.path, b.1.task.line) }
        let line = next.flatMap { text, task in Day(text).map { "Next: \(TaskText.plain(task.task.text)) \(day($0, today: today))." } }
        return EmptyState(icon: "today", title: "Nothing due today", line: line ?? "No open task has a date.", action: .showUpcoming)
    }

    /// Today's meetings with no week note for today in [folder].
    public static func calendarNotSynced(folder: String) -> EmptyState {
        EmptyState(
            icon: "calendar", title: "Calendar not synced today",
            line: "There is no week note for today in `\(folder)/`. Daftar on the phone writes it when it syncs.", action: .syncNow)
    }

    /// The meetings' header when the week note was last changed on [last],
    /// before [today]: `Written yesterday`; nil when it was written today.
    public static func written(_ last: Day, today: Day) -> String? {
        last < today ? "Written \(day(last, today: today))" : nil
    }

    public static func upcoming() -> EmptyState {
        EmptyState(icon: "upcoming", title: "Nothing coming up", line: "No open task is due or scheduled in the next 7 days.", action: .newTask)
    }

    /// An empty Ready: [waiting] tasks wait on someone, and the next open
    /// task that is not on hold starts or is scheduled on [next].
    public static func ready(waiting: Int, next: Day?, today: Day) -> EmptyState {
        var line = "No task can be started today."
        if waiting > 0 { line += " \(waiting) \(waiting == 1 ? "waits" : "wait") on someone." }
        if let next { line += " The next starts \(day(next, today: today))." }
        return EmptyState(icon: "ready", title: "All clear", line: line, action: .showUpcoming)
    }

    /// Ready's facts read from [work]: how many wait, and the next start.
    public static func ready(_ work: WorkItems, today: Day) -> EmptyState {
        ready(waiting: work.waiting().reduce(0) { $0 + $1.tasks.count }, next: work.nextStart(today: today), today: today)
    }

    /// An empty Waiting: [onHold] is the vault's first `ON_HOLD` status symbol.
    public static func waiting(onHold: Character?) -> EmptyState {
        let line = onHold.map { "Mark a task `[\($0)]`, or add `[waiting:: Name]` to it, to keep track of what others owe you." }
            ?? "Add `[waiting:: Name]` to a task to keep track of what others owe you."
        return EmptyState(icon: "waiting", title: "Nothing waiting", line: line, action: .newTask)
    }

    /// The board with no card, and why (the Mac's `BoardView.emptyMessage`, its words kept).
    public static func board(_ facts: BoardFacts) -> EmptyState {
        let query = facts.query.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            let title = "No task matches \(quoted(query))"
            if facts.note == nil, facts.checklistsWouldMatch {
                return EmptyState(icon: "board", title: title, line: "Checklist items do: the boxes with no date in notes outside the task folders.", action: .showChecklists)
            }
            if let note = facts.note {
                return EmptyState(icon: "board", title: title, line: "In \(note). Clear the filter, or look in all notes.", action: .showAllNotes)
            }
            return EmptyState(icon: "board", title: title, line: "Clear the filter to see every task.", action: .clearFilter)
        }
        if let note = facts.note {
            return EmptyState(icon: "board", title: "No open tasks in \(note)", line: "The board is showing this note only.", action: .showAllNotes)
        }
        if facts.checklistsWouldShow {
            return EmptyState(
                icon: "board", title: "No dated tasks", line: "The boxes with no date in notes outside the task folders are checklists, and are not shown.",
                action: .showChecklists)
        }
        if facts.anyTask, !facts.anyOpen {
            return EmptyState(icon: "board", title: "Nothing open", line: "Every task is done or cancelled.", action: .newTask)
        }
        return EmptyState(icon: "board", title: "No tasks", line: "A task is a line like `- [ ] Call Sara 📅 2026-11-02` in any note.", action: .newTask)
    }

    /// The Epics board with no epic note; a new one goes in [folder] with [firstStatus].
    public static func noEpics(folder: String, firstStatus: String) -> EmptyState {
        EmptyState(
            icon: "epics", title: "No epics",
            line: "An epic is a note whose front matter has `type: epic`; its tasks name it, sit under a heading that links to it, or are in it.",
            action: .newEpicNote(folder: folder, text: "---\ntype: epic\nstatus: \(firstStatus)\n---\n"))
    }

    /// Every epic is closed, and the [closed] of them are folded in Closed.
    public static func epicsClosed(_ closed: Int) -> EmptyState {
        EmptyState(
            icon: "epics", title: "Every epic is closed", line: "\(closed) closed \(closed == 1 ? "epic is" : "epics are") folded in Closed.",
            action: .showClosed)
    }

    /// The job search with no application, a new one made in [folder] on [today].
    public static func jobSearch(folder: String, today: Day) -> EmptyState {
        EmptyState(
            icon: "jobs", title: "No applications", line: "An application is a note with a `job_stage` property, such as `job_stage: applied`.",
            action: .newNote(folder: folder, text: "---\njob_stage: applied\njob_applied: \(today)\n---\n"))
    }

    /// Review Cards with no card in the deck folder [deck].
    public static func noCards(deck: String, weeklyReview: Bool) -> EmptyState {
        EmptyState(
            icon: "cards", title: "No cards", line: "A card is a heading in `\(deck)`, and its section is the answer.",
            action: weeklyReview ? .openWeeklyReview : nil)
    }

    /// Review Cards with none due; the next is due on [next].
    public static func noCardsDue(next: Day, today: Day, weeklyReview: Bool) -> EmptyState {
        EmptyState(icon: "cards", title: "No cards are due", line: "The next is due \(day(next, today: today)).", action: weeklyReview ? .openWeeklyReview : nil)
    }

    /// A session of [reviewed] cards just ended; the next is due on [next].
    public static func cardsDone(_ reviewed: Int, next: Day, today: Day) -> EmptyState {
        EmptyState(
            icon: "cards", title: "Done for now", line: "\(Spoken.count(reviewed, "card")) reviewed. The next is due \(day(next, today: today)).",
            action: .close)
    }

    /// A search for [query] that found no note; [meaning] whether search by meaning is there and on.
    public static func search(_ query: String, meaning: Bool) -> EmptyState {
        EmptyState(
            icon: "search", title: "No results for \(quoted(query))", line: "No note says these words.",
            action: meaning ? .searchByMeaning : .newNote(folder: "", name: query.trimmingCharacters(in: .whitespaces)))
    }

    /// No vault chosen; the desktop opens one.
    public static func firstRun() -> EmptyState {
        EmptyState(icon: "vault", title: "Choose a vault", line: "A vault is a folder of Markdown notes, usually a Git repository.", action: .openVault)
    }

    /// Updates with no note changed since it was read.
    public static func updates() -> EmptyState {
        EmptyState(icon: "updates", title: "All read", line: "No note changed since you last read it.", action: nil)
    }

    /// Trackers with no `[trackers.<id>]` section.
    public static func trackers() -> EmptyState {
        EmptyState(
            icon: "trackers", title: "No trackers",
            line: "A tracker is a `[trackers.<id>]` section: the note that keeps the log, its kind, and how a day's line looks.", action: .openDaftarToml)
    }

    /// Dates Ahead with no day marked in a note.
    public static func datesAhead() -> EmptyState {
        EmptyState(
            icon: "dates", title: "No dates ahead",
            line: "Write `[expires:: 2030-02-10 Passport]` beside a day that runs out, or `[yearly:: 1990-05-04 Sara's birthday]` for one that comes each year.",
            action: nil)
    }

    /// The shopping list with nothing to buy; [named] is false with no `shopping.note`.
    public static func shopping(named: Bool) -> EmptyState {
        named
            ? EmptyState(icon: "shopping", title: "Nothing to buy", line: "Type an item above to add it.", action: nil)
            : EmptyState(icon: "shopping", title: "No shopping list", line: "`shopping.note` names the note whose tasks are the list.", action: .openDaftarToml)
    }

    /// A list the focus on [area] leaves empty, which would not be empty
    /// without it; [icon] is the place's own.
    public static func narrowed(_ area: String, icon: String) -> EmptyState {
        EmptyState(icon: icon, title: "Nothing in \(area)", line: "The focus shows \(area) only.", action: .clearFocus)
    }

    /// Settings' search for [query] that matches no setting.
    public static func settingsSearch(_ query: String) -> EmptyState {
        EmptyState(
            icon: "search", title: "No setting matches \(quoted(query))", line: "A key Daftar has no control for may still be set in .daftar.toml.",
            action: .openDaftarToml)
    }

    /// A vault, its folder named [name], whose index has no note.
    public static func noNotes(_ name: String) -> EmptyState {
        EmptyState(icon: "vault", title: "This vault has no notes yet", line: "\(name) holds no Markdown file.", action: .newNote(folder: ""))
    }
}
