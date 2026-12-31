import Foundation

/// What an edit made outside an editor wrote, kept so it can be taken back:
/// a tick, a status, a postpone, a board drop, the task form, a new task,
/// Sort Tasks. It holds the one run of lines the edit changed, as they were
/// and as they became, so an undo writes back bytes the file already had
/// and nothing about how a task is written changes.
///
/// An undo follows the rule of every edit (`VaultEdits`): the file is read
/// again, and the lines are put back only when the lines the edit wrote are
/// still exactly there. A note changed since, by a sync, another app or
/// the editor, is left as it is.
public struct EditUndo: Equatable, Sendable {
    /// The note, as a vault path.
    public var path: String
    /// The first line the edit changed, from 0.
    public var line: Int
    /// The lines as they were, each with the `\r` it had.
    public var before: [String]
    /// The lines the edit left in their place.
    public var after: [String]
    /// What the notice says: "Completed: Book the train".
    public var said: String
    /// What Edit › Undo names: "Complete Task".
    public var action: String

    public init(path: String, line: Int, before: [String], after: [String], said: String, action: String) {
        self.path = path
        self.line = line
        self.before = before
        self.after = after
        self.said = said
        self.action = action
    }

    /// What the person did, which the notice and the Edit menu name.
    public enum What: Sendable, Equatable {
        /// A click on a task's box.
        case tick
        /// A status menu.
        case status
        /// A card dropped on a board column, or Postpone.
        case drop(TaskBoard.Drop)
        /// The task form, saved.
        case form
        /// A new task in the note titled [note].
        case added(note: String)
        /// Sort Tasks in the note titled [note].
        case sorted(note: String)
        /// An epic moved to the column titled [status] of the Epics board.
        case epicMove(epic: String, status: String)
        /// An application moved to the column titled [stage] of the Job Search board.
        case jobMove(company: String, stage: String)
        /// A time Plan Day wrote at the start of a task's text.
        case planned
        /// Clear Time: the time at the start of a task's text taken away.
        case timeCleared
        /// Someday in the guided review: the days taken off a task.
        case someday
        /// A task made one of the week's priorities, or no more one.
        case priority(Bool)
        /// A day logged in the tracker named [name].
        case logged(name: String)
        /// [items] items put on the shopping list titled [note], [first] the
        /// first of them, in [section] when one was chosen.
        case toBuy(note: String, items: Int, first: String, section: String?)
        /// [item] of the shopping list moved to [section].
        case movedToBuy(item: String, section: String)
    }

    /// The receipt of an edit that took [old] to [new]: the one run of
    /// lines that differs, found from the lines the two share at the start
    /// and at the end. Nil when nothing changed.
    public static func receipt(path: String, old: String, new: String, what: What, statuses: TaskStatuses = .current,
                               today: Day = .today()) -> EditUndo? {
        guard old != new else { return nil }
        let was = old.components(separatedBy: "\n"), now = new.components(separatedBy: "\n")
        var start = 0
        while start < was.count, start < now.count, was[start] == now[start] { start += 1 }
        var end = 0
        while end < was.count - start, end < now.count - start, was[was.count - 1 - end] == now[now.count - 1 - end] { end += 1 }
        // An edit that only took lines away wrote no line to know its place
        // by: the line above it, or else the one under it, is kept with it.
        if start + end == now.count {
            if start > 0 { start -= 1 } else { end -= 1 }
        }
        let before = Array(was[start..<(was.count - end)]), after = Array(now[start..<(now.count - end)])
        let label = label(what, before: before, after: after, statuses: statuses, today: today)
        return EditUndo(path: path, line: start, before: before, after: after, said: label.said, action: label.action)
    }

    /// [text] with the edit of [undo] taken back. Throws `textMoved` when
    /// the lines the edit wrote are not exactly where it wrote them: the
    /// note changed since, and nothing is to be written.
    public static func reverted(_ text: String, _ undo: EditUndo) throws -> String {
        var lines = text.components(separatedBy: "\n")
        let end = undo.line + undo.after.count
        guard undo.line >= 0, !undo.after.isEmpty, end <= lines.count, Array(lines[undo.line..<end]) == undo.after else {
            throw VaultEdits.Failure.textMoved
        }
        lines.replaceSubrange(undo.line..<end, with: undo.before)
        return lines.joined(separator: "\n")
    }

    // MARK: What it says

    /// The longest a task's words are in a notice.
    static let longest = 48

    /// The notice and the Edit menu's name for an edit that took the lines
    /// [before] to [after].
    public static func label(_ what: What, before: [String], after: [String], statuses: TaskStatuses = .current,
                             today: Day = .today()) -> (said: String, action: String) {
        switch what {
        case .added(let note): return ("Added the task to \(note).", "Add Task")
        case .sorted(let note): return ("Sorted the tasks of \(note).", "Sort Tasks")
        case .epicMove(let epic, let status): return ("Moved \(epic) to \(status).", "Move Epic")
        case .jobMove(let company, let stage): return ("Moved \(company) to \(stage).", "Move Application")
        case .logged(let name): return ("Logged \(name).", "Log \(name)")
        case .toBuy(let note, let items, let first, let section):
            return ("Added \(items == 1 ? short(TaskText.plain(first)) : "\(items) items") to \(section ?? note).", items == 1 ? "Add Item" : "Add Items")
        case .movedToBuy(let item, let section): return ("Moved \(short(TaskText.plain(item))) to \(section).", "Move Item")
        case .tick, .status, .drop, .form, .planned, .timeCleared, .someday, .priority: break
        }
        let was = before.lazy.compactMap { TaskLine.fields(clean($0)) }.first
        let lines = after.compactMap { TaskLine.fields(clean($0)) }
        // A repeating task that was ticked left two lines: the one that changed status is the task.
        let now = lines.first { $0.status != was?.status } ?? lines.first
        let words = (now ?? was).map { short(TaskText.plain($0.text)) } ?? ""
        let said = { (verb: String) in words.isEmpty ? verb : "\(verb): \(words)" }
        if let was, let now, was.status != now.status {
            let status = statuses.status(now.status)
            switch status.type {
            case .done: return (said("Completed"), "Complete Task")
            case .cancelled: return (said("Cancelled"), "Cancel Task")
            case .todo where statuses.isClosed(was.status): return (said("Reopened"), "Reopen Task")
            case .todo, .inProgress, .onHold, .nonTask:
                let name = status.isDefault && status.type == .todo ? "To Do" : status.name
                return (said(name), "Change Status")
            }
        }
        if what == .planned { return (said("Planned"), "Plan Day") }
        if what == .someday { return (said("Someday"), "Someday") }
        if case .priority(let chosen) = what { return (said(chosen ? "A priority" : "No priority"), "Change Priority") }
        if what == .timeCleared { return (said("Cleared the time"), "Clear Time") }
        if case .drop(let drop) = what {
            switch drop {
            case .postpone:
                let day = now.flatMap { $0.due ?? $0.scheduled ?? $0.start }.flatMap(Day.init)
                return (said(day.map { "Postponed to \(RelativeDay.label($0, today: today))" } ?? "Postponed"), "Postpone Task")
            case .due(let day):
                guard let day = day.flatMap(Day.init) else { return (said("No date"), "Move Task") }
                return (said("Moved to \(RelativeDay.label(day, today: today))"), "Move Task")
            case .status, .waiting: break
            }
        }
        return (said("Changed"), "Edit Task")
    }

    private static func clean(_ line: String) -> String { line.hasSuffix("\r") ? String(line.dropLast()) : line }

    private static func short(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count > longest else { return text }
        return text.prefix(longest - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// What a move or a rename of a note or a folder did, kept so it can be
/// taken back (`docs/specs/redesign.md`, 13.3): where each file went, and
/// the text before and after of every note whose links it rewrote. An
/// undo moves each file back by a plain rename and writes the notes'
/// texts back, only when every file is where the move left it, every old
/// place is free, and every note it rewrote is as it left it.
public struct MoveUndo: Equatable, Sendable {
    /// Old path to new path: one for a note, many for a folder.
    public var moves: [String: String]
    /// The notes whose links followed, by their path after the move.
    public var touched: [String: (before: String, after: String)]
    /// The folder moved, old and new; nil for a file.
    public var folder: (from: String, to: String)?
    public var said: String
    public var action: String

    public init(moves: [String: String], touched: [String: (before: String, after: String)], folder: (from: String, to: String)?, said: String,
                action: String) {
        self.moves = moves
        self.touched = touched
        self.folder = folder
        self.said = said
        self.action = action
    }

    public static func == (a: MoveUndo, b: MoveUndo) -> Bool {
        a.moves == b.moves && a.said == b.said && a.action == b.action && a.folder?.from == b.folder?.from && a.folder?.to == b.folder?.to
            && a.touched.keys.sorted() == b.touched.keys.sorted()
            && a.touched.allSatisfy { key, value in b.touched[key].map { $0.before == value.before && $0.after == value.after } ?? false }
    }

    /// The words of a move of [from] to [to]: a rename when the folder is
    /// the same, a move else; [notes] is how many other notes' links followed.
    public static func words(from: String, to: String, folder: Bool, notes: Int) -> (said: String, action: String) {
        func name(_ path: String) -> String { Vault.isNote(path) ? Vault.title(of: path) : String(path.split(separator: "/").last ?? "") }
        func parent(_ path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }
        let follow = notes == 0 ? "" : notes == 1 ? " 1 note's links follow." : " \(notes) notes' links follow."
        if parent(from) == parent(to) {
            return ("Renamed \(name(from)) to \(name(to)).", folder ? "Rename Folder" : "Rename Note")
        }
        let into = parent(to).split(separator: "/").last.map(String.init) ?? "the vault"
        return ("Moved \(name(to)) to \(into).\(follow)", folder ? "Move Folder" : "Move Note")
    }

    /// Why the move cannot go back, as the notice says it; nil when it can.
    /// [exists] says whether a vault path is a file or a folder now, and
    /// [text] what a note holds now.
    /// An old place that differs from the new one only by case is the
    /// file itself on a disk that folds case, not a file in the way.
    public func refusal(exists: (String) -> Bool, text: (String) -> String?) -> String? {
        func taken(_ old: String, _ new: String) -> Bool { exists(old) && Slugs.fold(old) != Slugs.fold(new) }
        if let folder {
            let name = String(folder.to.split(separator: "/").last ?? "")
            if !exists(folder.to) { return "\(name) is not there any more; nothing was undone." }
            if taken(folder.from, folder.to) { return "\(name) could not go back: \(folder.from) is taken; nothing was undone." }
        }
        for (old, new) in moves.sorted(by: { $0.key < $1.key }) {
            if !exists(new) { return "\(Vault.title(of: new)) is not there any more; nothing was undone." }
            if taken(old, new) { return "\(Vault.title(of: new)) could not go back: \(old) is taken; nothing was undone." }
        }
        for (path, texts) in touched.sorted(by: { $0.key < $1.key }) where text(path) != texts.after {
            return "\(Vault.title(of: path)) changed since; nothing was undone."
        }
        return nil
    }

    /// The moves the other way: new path to old.
    public var reversed: [String: String] { Dictionary(uniqueKeysWithValues: moves.map { ($0.value, $0.key) }) }
}

/// A note sent to the Trash, kept so it can be taken back
/// (`docs/specs/redesign.md`, 13.3): its bytes, its path, its bookmark
/// and its icon, read before the trash, and where the Trash put it.
public struct TrashUndo: Equatable, Sendable {
    public var path: String
    public var bytes: Data
    /// It was bookmarked.
    public var bookmarked: Bool
    /// Its own entry in the icons' file.
    public var icon: Iconic.Icon?
    /// Where the system's Trash put it, to move it back from.
    public var trashed: URL?

    public init(path: String, bytes: Data, bookmarked: Bool, icon: Iconic.Icon?, trashed: URL?) {
        self.path = path
        self.bytes = bytes
        self.bookmarked = bookmarked
        self.icon = icon
        self.trashed = trashed
    }

    /// The largest note a trash keeps in memory to take back: a larger one asks first and has no Undo.
    public static let largest = 16 * 1024 * 1024

    public var said: String { "Moved \(Vault.title(of: path)) to the Trash." }
    public var action: String { "Move to Trash" }

    /// The words of a trash of [path] that [links] notes link to.
    public static func words(_ path: String, links: Int) -> String {
        "Moved \(Vault.title(of: path)) to the Trash." + (links > 0 ? " \(Spoken.count(links, "note")) link here; their links show as missing." : "")
    }

    /// Why it cannot come back, when a file is at its path again.
    public static func refusal(_ path: String, taken: Bool) -> String? { taken ? "\(path) is there again; nothing was undone." : nil }
}

/// One edit made outside an editor that can be taken back: lines of a
/// note, a move or a rename, or a note sent to the Trash.
/// Line edits made by one action, each with its own receipt: Plan Day's
/// Apply writes each task on its own, and its Undo puts each line back,
/// through the same guard, the last written first.
public struct EditGroup: Equatable, Sendable {
    public var edits: [EditUndo]
    /// What the notice says: "Planned 5 tasks".
    public var said: String
    /// What Edit › Undo names: "Plan Day".
    public var action: String

    public init(edits: [EditUndo], said: String, action: String) {
        self.edits = edits
        self.said = said
        self.action = action
    }
}

public enum Undoable: Equatable, Sendable {
    case lines(EditUndo)
    case move(MoveUndo)
    case trash(TrashUndo)
    /// Several line edits made at once, taken back together: a day's plan.
    case group(EditGroup)

    /// What Edit › Undo names: "Complete Task", "Move Note".
    public var action: String {
        switch self {
        case .lines(let edit): edit.action
        case .move(let move): move.action
        case .trash(let trash): trash.action
        case .group(let group): group.action
        }
    }

    /// What the notice said of it: "Completed: Book the train".
    public var said: String {
        switch self {
        case .lines(let edit): edit.said
        case .move(let move): move.said
        case .trash(let trash): trash.said
        case .group(let group): group.said
        }
    }

    /// The note it is about: a line edit's, a moved note where it went, a trashed note's.
    public var path: String {
        switch self {
        case .lines(let edit): edit.path
        case .move(let move): move.folder?.to ?? move.moves.values.sorted().first ?? ""
        case .trash(let trash): trash.path
        case .group(let group): group.edits.first?.path ?? ""
        }
    }

    /// The notes it is about, whose receipts a refusal drops.
    public var paths: Set<String> {
        switch self {
        case .lines(let edit): [edit.path]
        case .move(let move): Set(move.moves.values).union(move.touched.keys)
        case .trash(let trash): [trash.path]
        case .group(let group): Set(group.edits.map(\.path))
        }
    }
}

/// What a notice of the window is: said the same, shown apart, and kept
/// for as long as it takes to read.
public enum NoticeKind: String, Sendable, Equatable, CaseIterable {
    /// Something to know: "Up to date".
    case info
    /// Something the app did: "Completed: Book the train".
    case success
    /// Something the app did not do: "Nothing was written".
    case failure

    /// The words by which a notice that names no kind is known as a failure.
    static let failing = [
        "could not", "cannot", "nothing was", "was not", "were not", "did not", "not saved", "is read-only", "is not there",
    ]

    /// The kind of a notice whose writer named none, by its words: a
    /// sentence that says something was not done is a failure, any other
    /// only says something.
    public static func read(_ text: String?) -> NoticeKind {
        guard let text = text?.lowercased() else { return .info }
        return failing.contains { text.contains($0) } ? .failure : .info
    }

    /// The SF Symbol before the words; none for a notice that only says something.
    public var symbol: String? {
        switch self {
        case .info: nil
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        }
    }

    /// What VoiceOver says, since it does not see the symbol or its colour.
    public func spoken(_ text: String) -> String {
        self == .failure ? "Problem: \(text)" : text
    }

    /// How long a notice stays: long enough to read at an easy pace, five
    /// seconds at least, eight for a failure or one that offers Undo,
    /// twenty for one that offers a choice to think about, and never
    /// more than twenty.
    public static func seconds(for text: String, kind: NoticeKind, offer: Offer = .none) -> Double {
        let words = text.split(whereSeparator: \.isWhitespace).count
        var seconds = max(5, 4 + Double(words) * 0.3)
        if kind == .failure || offer == .undo { seconds = max(seconds, 8) }
        if offer == .choice { seconds = 20 }
        return min(seconds, 20)
    }

    /// What a notice offers beside its words.
    public enum Offer: Sendable, Equatable {
        case none
        /// Undo: one click, on something just done.
        case undo
        /// A choice with consequences, as making the vault read-only.
        case choice
    }
}
