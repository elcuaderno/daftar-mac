import Foundation

/// The slash bar's items for a task's dates, priority and repeat rule: on a
/// task line `/due`, `/sched`, `/prio` set the Tasks plugin's own fields
/// (`📅`, `⏳`, `🛫`, `⏫ 🔼 🔽`, `🔁`), the same signifiers the New Task form
/// and the vault already use. Nothing new is written to disk.
public enum TaskSnippets {
    /// The group the items are listed under.
    public static let group = "Task"
    private static let prefix = "task-field-"

    /// The items for a task line on [today]: due, scheduled and start days,
    /// a priority, a repeat rule. [defaultScheduled] is
    /// `tasks.default_scheduled`: with more than 0 (and not a day another
    /// item names) there is also "Scheduled in N days".
    public static func items(today: Day, defaultScheduled: Int) -> [Snippet] {
        func day(_ id: String, _ title: String, _ emoji: String, _ offset: Int, _ symbol: String, _ color: String) -> Snippet {
            Snippet(prefix + id, title, group, symbol, color, "\(emoji) \(today.adding(days: offset))")
        }
        var items = [
            day("due-today", "Due today", "📅", 0, "calendar.badge.exclamationmark", "red"),
            day("due-tomorrow", "Due tomorrow", "📅", 1, "calendar.badge.exclamationmark", "red"),
            day("due-week", "Due next week", "📅", 7, "calendar.badge.exclamationmark", "red"),
            day("scheduled-today", "Scheduled today", "⏳", 0, "hourglass", "orange"),
            day("scheduled-tomorrow", "Scheduled tomorrow", "⏳", 1, "hourglass", "orange"),
            day("scheduled-week", "Scheduled next week", "⏳", 7, "hourglass", "orange"),
        ]
        if defaultScheduled > 0, ![0, 1, 7].contains(defaultScheduled) {
            items.append(day("scheduled-default", "Scheduled in \(defaultScheduled) days", "⏳", defaultScheduled, "hourglass", "orange"))
        }
        items += [
            day("start-today", "Start today", "🛫", 0, "airplane.departure", "blue"),
            Snippet(prefix + "priority-high", "Priority high", group, "arrow.up.circle.fill", "red", "⏫"),
            Snippet(prefix + "priority-medium", "Priority medium", group, "arrow.up.circle", "orange", "🔼"),
            Snippet(prefix + "priority-low", "Priority low", group, "arrow.down.circle", "blue", "🔽"),
            Snippet(prefix + "repeat-day", "Repeat every day", group, "repeat", "purple", "🔁 every day"),
            Snippet(prefix + "repeat-week", "Repeat every week", group, "repeat", "purple", "🔁 every week"),
            Snippet(prefix + "repeat-month", "Repeat every month", group, "repeat", "purple", "🔁 every month"),
        ]
        return items
    }

    /// A new task line with the dates a new task gets (`TaskFields.new`, the
    /// New Task form's): `➕` today, and `⏳` [defaultScheduled] days on when
    /// that is more than 0; the caret after the box.
    public static func newTask(today: Day, defaultScheduled: Int) -> Snippet {
        let fields = TaskFields.new(today: today, scheduled: defaultScheduled)
        let dates = [("➕", fields.created), ("⏳", fields.scheduled)].compactMap { emoji, value in value.map { "\(emoji) \($0)" } }
        return Snippet("task-new", "New task, dated", "Lists", "calendar.badge.plus", "orange", "- [ ]  " + dates.joined(separator: " "), cursor: 6, block: true)
    }

    /// The slash bar's items for a `/` at [slash] of [text]: on a task
    /// line the task's items come first, then the usual ones; on any other
    /// line the usual ones, with "New task, dated" after "Task".
    public static func slashCommands(slashAt slash: Int, in text: NSString, today: Day, time: String, defaultScheduled: Int) -> [Snippet] {
        var usual = EditorCommands.slashCommands(today: today, time: time)
        if isTaskLine(slashAt: slash, in: text) { return items(today: today, defaultScheduled: defaultScheduled) + usual }
        let after = (usual.firstIndex { $0.id == "task" } ?? -1) + 1
        usual.insert(newTask(today: today, defaultScheduled: defaultScheduled), at: after)
        return usual
    }

    /// Whether the `/` at [slash] is on a task line, read without the `/`.
    public static func isTaskLine(slashAt slash: Int, in text: NSString) -> Bool {
        guard slash < text.length else { return false }
        let line = text.lineRange(for: NSRange(location: slash, length: 0))
        let raw = text.substring(with: line).trimmingCharacters(in: .newlines) as NSString
        let without = raw.replacingCharacters(in: NSRange(location: slash - line.location, length: 1), with: "")
        return TaskLine.fields(without) != nil
    }

    public static func isField(_ snippet: Snippet) -> Bool { snippet.id.hasPrefix(prefix) }

    /// The edit a task item makes: the `/` and the [query] typed after it
    /// come out of the line, and the item's field is set on the task, at
    /// the line's end as the Tasks plugin reads it. A field of the same
    /// kind already there takes the new value, so a task never has two `📅`.
    /// The line is written by `TaskLine.edited`, the edit form's writer.
    /// Nil for any other item, or when the line is no task.
    public static func edit(_ snippet: Snippet, slashAt slash: Int, query: Int, in text: NSString) -> (range: NSRange, text: String, cursor: Int, selected: Int)? {
        guard isField(snippet), slash + 1 + query <= text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: slash, length: 0))
        var contents = 0
        text.getLineStart(nil, end: nil, contentsEnd: &contents, for: line)
        let range = NSRange(location: line.location, length: contents - line.location)
        let raw = text.substring(with: range) as NSString
        var cut = NSRange(location: slash - line.location, length: min(1 + query, raw.length - (slash - line.location)))
        // The space before the `/` goes with it when nothing but a space or the end follows.
        let next = NSMaxRange(cut) < raw.length ? raw.character(at: NSMaxRange(cut)) : 0x20
        if cut.location > 0, raw.character(at: cut.location - 1) == 0x20, next == 0x20 {
            cut = NSRange(location: cut.location - 1, length: cut.length + 1)
        }
        let without = raw.replacingCharacters(in: cut, with: "")
        guard var fields = TaskLine.fields(without), let meta = TaskMetadata.split("x " + snippet.text).meta.first else { return nil }
        let value = meta.value.isEmpty ? nil : meta.value
        switch meta.emoji {
        case "📅": fields.due = value
        case "⏳": fields.scheduled = value
        case "🛫": fields.start = value
        case "🔁": fields.recurring = value
        case "🔺", "⏫", "🔼", "🔽", "⏬": fields.priority = meta.emoji
        default: return nil
        }
        guard let written = TaskLine.edited(without, fields) else { return nil }
        // The caret at the end of the task, before a block id.
        let id = written.firstMatch(of: /\s+\^[A-Za-z0-9-]+$/).map { ($0.output as Substring).utf16.count } ?? 0
        return (range, written, line.location + (written as NSString).length - id, 0)
    }
}
