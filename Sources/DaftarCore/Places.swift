import Foundation

/// The places: the pages a window shows instead of a note, in the order
/// every app lists them, the `[sidebar]` table of `.daftar.toml` that hides
/// rows, the `daftar://open?path=` names that open them, and the count each
/// row shows (`docs/specs/redesign.md` in daftar-linux, sections 2.6 and 3;
/// a port of `daftar-core`'s `sidebar.rs`). A place is a view of what the
/// vault holds; nothing here writes it.
public enum Place: Hashable, Sendable {
    case inbox, today, upcoming, tasks, jobSearch, review
    /// An area by its id; nil is No area (wave 2).
    case area(String?)
    case bookmarks, updates, files, tags

    /// The four groups of places, in their order.
    public enum Section: String, Sendable, CaseIterable {
        case now = "Now", work = "Work", areas = "Areas", notes = "Notes"
        public var title: String { rawValue }
    }

    /// The places that are no area, in their order.
    public static let fixed: [Place] = [.inbox, .today, .upcoming, .tasks, .jobSearch, .review, .bookmarks, .updates, .files, .tags]

    /// Its name in links, settings and tests: `job-search`, `area:hatchup`, `area:none`.
    public var id: String {
        switch self {
        case .inbox: "inbox"
        case .today: "today"
        case .upcoming: "upcoming"
        case .tasks: "tasks"
        case .jobSearch: "job-search"
        case .review: "review"
        case .area(let id): "area:" + (id ?? "none")
        case .bookmarks: "bookmarks"
        case .updates: "updates"
        case .files: "files"
        case .tags: "tags"
        }
    }

    /// The place [id] names, in any case; nil for no place.
    public init?(id: String) {
        let id = id.trimmingCharacters(in: .whitespaces).lowercased()
        if id.hasPrefix("area:") {
            let area = String(id.dropFirst("area:".count))
            if area.isEmpty { return nil }
            self = .area(area == "none" ? nil : area)
            return
        }
        guard let place = Self.fixed.first(where: { $0.id == id }) else { return nil }
        self = place
    }

    /// The row's title; an area's is its name, which the areas give.
    public var title: String {
        switch self {
        case .inbox: "Inbox"
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .tasks: "Tasks"
        case .jobSearch: "Job Search"
        case .review: "Review"
        case .area(let id): id == nil ? "No area" : ""
        case .bookmarks: "Bookmarks"
        case .updates: "Updates"
        case .files: "Files"
        case .tags: "Tags"
        }
    }

    public var section: Section {
        switch self {
        case .inbox, .today, .upcoming: .now
        case .tasks, .jobSearch, .review: .work
        case .area: .areas
        case .bookmarks, .updates, .files, .tags: .notes
        }
    }

    /// The key of its icon in the icon table (section 11.3); an area draws its badge.
    public var icon: String? {
        switch self {
        case .inbox: "inbox"
        case .today: "today"
        case .upcoming: "upcoming"
        case .tasks: "ready"
        case .jobSearch: "jobs"
        case .review: "cards"
        case .updates: "updates"
        case .area, .bookmarks, .files, .tags: nil
        }
    }

    /// The command of the table that goes to it, when it has one.
    public var command: String? {
        switch self {
        case .inbox: "go.inbox"
        case .today: "go.today"
        case .upcoming: "go.upcoming"
        case .tasks: "go.tasks"
        case .jobSearch: "go.job-search"
        case .review: "go.review"
        case .updates: "go.updates"
        case .area, .bookmarks, .files, .tags: nil
        }
    }

    /// Whether [platform] has built the place's page: its command is not
    /// for later there. A place with no command is always there.
    public func isBuilt(on platform: CommandTable.Platform, _ table: CommandTable) -> Bool {
        guard let id = command, let command = table.command(id) else { return true }
        return !command.isLater(platform)
    }
}

/// The task views the Tasks place shows one at a time, in their order.
public enum TaskView: String, Sendable, CaseIterable {
    case ready, waiting, board, epics

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// The command of the table that shows it.
    public var command: String { "go." + rawValue }
}

/// What `daftar://open?path=<id>` opens (section 3.7).
public enum Destination: Hashable, Sendable, CaseIterable {
    case inbox, today, upcoming
    /// The Tasks place, at the view last shown in the window.
    case tasks
    case ready, waiting, board, epics
    case jobSearch, review, weeklyReview, reviewCards, updates
    case trackers, datesAhead, shopping

    public var id: String {
        switch self {
        case .inbox: "inbox"
        case .today: "today"
        case .upcoming: "upcoming"
        case .tasks: "tasks"
        case .ready: "ready"
        case .waiting: "waiting"
        case .board: "board"
        case .epics: "epics"
        case .jobSearch: "job-search"
        case .review: "review"
        case .weeklyReview: "weekly-review"
        case .reviewCards: "review-cards"
        case .updates: "updates"
        case .trackers: "trackers"
        case .datesAhead: "dates-ahead"
        case .shopping: "shopping"
        }
    }

    /// The place a link's `path` names, the old names too (`jobs` is Job
    /// Search, `drill` Review Cards); nil for none (`unknown(_:)` says so).
    public init?(id: String) {
        let id = id.trimmingCharacters(in: .whitespaces)
        switch id {
        case "jobs": self = .jobSearch
        case "drill": self = .reviewCards
        default:
            guard let found = Self.allCases.first(where: { $0.id == id }) else { return nil }
            self = found
        }
    }

    /// What a link to no place says: `No place is called “nope”.`
    public static func unknown(_ id: String) -> String {
        "No place is called “\(id.trimmingCharacters(in: .whitespaces))”."
    }

    public var title: String {
        switch self {
        case .inbox: "Inbox"
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .tasks: "Tasks"
        case .ready: "Ready"
        case .waiting: "Waiting"
        case .board: "Board"
        case .epics: "Epics"
        case .jobSearch: "Job Search"
        case .review: "Review"
        case .weeklyReview: "Weekly Review"
        case .reviewCards: "Review Cards"
        case .updates: "Updates"
        case .trackers: "Trackers"
        case .datesAhead: "Dates Ahead"
        case .shopping: "Shopping List"
        }
    }

    /// The command of the table that opens it.
    public var command: String { self == .shopping ? "go.shopping-list" : "go." + id }

    /// Whether [platform] has built its page: its command is not for later there.
    public func isBuilt(on platform: CommandTable.Platform, _ table: CommandTable) -> Bool {
        table.command(command).map { $0.isOn(platform) && !$0.isLater(platform) } ?? false
    }

    /// The notice of a place the app has not built, which opens Today:
    /// `Updates is not in Daftar for macOS yet`.
    public func notBuilt(app: String) -> String { "\(title) is not in Daftar for \(app) yet" }
}

/// The `[sidebar]` table of the vault's `.daftar.toml`: the rows hidden,
/// and whether Tags starts folded. A row can be hidden, never moved.
public struct SidebarRows: Sendable, Equatable {
    /// Place ids (`upcoming`) and areas (`area:bitbarg`), in small letters;
    /// an id no place has is left out.
    public var hidden: [String] = []
    public var tagsFolded = true

    public init(hidden: [String] = [], tagsFolded: Bool = true) {
        self.hidden = Self.known(hidden)
        self.tagsFolded = tagsFolded
    }

    /// `sidebar.hidden` and `sidebar.tags_folded` of [settings]; a value of the wrong type is the default.
    public init(settings: ResolvedSettings) {
        self.init(hidden: settings.strings("sidebar.hidden") ?? [], tagsFolded: settings.bool("sidebar.tags_folded") ?? true)
    }

    /// [ids] in small letters, each once, without those no place has.
    public static func known(_ ids: [String]) -> [String] {
        var out: [String] = []
        for id in ids.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where Place(id: id) != nil && !out.contains(id) {
            out.append(id)
        }
        return out
    }

    public func hides(_ place: Place) -> Bool { hidden.contains(place.id) }

    /// The list with [place] hidden, or shown again.
    public func hiding(_ place: Place, _ hide: Bool) -> [String] {
        hide ? (hides(place) ? hidden : hidden + [place.id]) : hidden.filter { $0 != place.id }
    }

    /// The sections with their rows, in order: the places [built] keeps and
    /// this table does not hide, the [areas] by their order and No area
    /// after them. A section with no row left is not there, and with no
    /// area there is no Areas section at all.
    public func sections(areas: [String] = [], built: (Place) -> Bool = { _ in true }) -> [(section: Place.Section, places: [Place])] {
        var places: [Place] = []
        for place in Place.fixed {
            if place == .bookmarks, !areas.isEmpty { places += areas.map { .area($0) } + [.area(nil)] }
            places.append(place)
        }
        return Place.Section.allCases.map { section in
            (section, places.filter { $0.section == section && built($0) && !hides($0) })
        }
        .filter { !$0.places.isEmpty }
    }

    /// The rows of [section] that are hidden, for Show Hidden Places.
    public func hiddenPlaces(in section: Place.Section) -> [Place] {
        hidden.compactMap { Place(id: $0) }.filter { $0.section == section }
    }
}

/// What the rows count (section 3.2). A count of 0 draws nothing.
public struct PlaceCounts: Sendable, Equatable {
    /// The items of the inbox note.
    public var inbox = 0
    /// The overdue and the due today, as `TaskLists.groups` reads them: the Dock's badge.
    public var today = 0
    /// Of [today], the overdue: the rest are due today.
    public var overdue = 0
    /// The Ready list, by task.
    public var tasks = 0
    /// The Waiting view's tasks, on its child row.
    public var waiting = 0
    /// The applications whose stage is going: neither waiting nor closed.
    public var jobSearch = 0
    /// The Review Cards due now.
    public var review = 0
    /// This week's review is not in the vault yet: the Review row's dot.
    public var reviewDot = false
    /// The notes changed since they were last read.
    public var updates = 0
    /// Each area's open tasks, by id, whatever the focus.
    public var areas: [String: Int] = [:]
    /// The open tasks of the notes no area claims.
    public var noArea = 0

    public init(inbox: Int = 0, today: Int = 0, overdue: Int = 0, tasks: Int = 0, waiting: Int = 0, jobSearch: Int = 0, review: Int = 0,
                reviewDot: Bool = false, updates: Int = 0) {
        self.inbox = inbox
        self.today = today
        self.overdue = overdue
        self.tasks = tasks
        self.waiting = waiting
        self.jobSearch = jobSearch
        self.review = review
        self.reviewDot = reviewDot
        self.updates = updates
    }

    /// The counts on [today], from the inbox note's [inbox] text (nil when
    /// there is no inbox note, which is 0), Today's [groups], the [work]
    /// items, the [jobs] with the stages [keys] calls waiting, the cards
    /// due, the vault's [files] (for this week's review) and the notes
    /// [updated] since read.
    public init(today day: Day, inbox: String?, groups: TaskLists.Groups, work: WorkItems, jobs: JobSearch, keys: JobKeys,
                cardsDue: Int, files: some Sequence<String>, updated: Int) {
        self.init(
            inbox: inbox.map { Inbox.items($0).count } ?? 0,
            today: groups.overdue.count + groups.today.count,
            overdue: groups.overdue.count,
            tasks: work.ready(today: day).reduce(0) { $0 + $1.tasks.count },
            waiting: work.waiting().reduce(0) { $0 + $1.tasks.count },
            jobSearch: Self.going(jobs, keys: keys),
            review: cardsDue,
            reviewDot: WeeklyReview.thisWeek(today: day, in: files) == nil,
            updates: updated)
    }

    /// The Today row's count in words (section 3.8): `5 tasks: 2 overdue,
    /// 3 due`, or one part when the other is none (`2 tasks overdue`).
    public var spokenToday: String {
        let due = today - overdue
        let tasks = Spoken.count(today, "task")
        if overdue > 0, due > 0 { return "\(tasks): \(overdue) overdue, \(due) due" }
        return overdue > 0 ? "\(tasks) overdue" : "\(tasks) due"
    }

    /// The open tasks the row of the area [id] counts; nil is No area.
    public func area(_ id: String?) -> Int { id.map { areas[$0] ?? 0 } ?? noArea }

    /// The applications that need something from Parham: neither waiting on
    /// the company (`jobs.waiting`) nor closed (`jobs.closed`).
    public static func going(_ jobs: JobSearch, keys: JobKeys) -> Int {
        jobs.applications.filter { application in
            !application.closed && !keys.waiting.contains { $0.lowercased() == application.stage.lowercased() }
        }.count
    }
}
