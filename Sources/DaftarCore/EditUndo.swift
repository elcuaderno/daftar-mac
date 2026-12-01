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
        case .tick, .status, .drop, .form: break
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
