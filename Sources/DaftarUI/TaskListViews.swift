import AppKit
import DaftarCore
import SwiftUI

/// One task of a list: its box, its sentence as it reads (not as it is
/// written), and under it where it is, when it is for, and the notes it
/// names. The rules are `TaskLists`, `RelativeDay` and `TaskText` in core.
struct TaskRow: View {
    var task: VaultTask
    var color: Color = Palette.accent
    /// What the list knows of it: its sub-tasks' progress and its parent.
    var row: TaskLists.Row?
    /// Whether the row names its note and project: a list under a heading that says them does not.
    var showsPlace = true
    /// Opens a note the task names, by the link's target as written; nil for a row with no link chips.
    var openNote: ((String) -> Void)?
    var open: () -> Void
    @Environment(VaultStore.self) private var store
    @ViewState private var whole = false

    /// A sentence longer than this is cut to two lines, with a way to read all of it.
    static let long = 110

    var body: some View {
        let text = task.task.text
        let rtl = TextDirection.startsRtl(text)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
            } label: {
                // The phone's squares: open, and in progress with a dot.
                Image(systemName: store.index.statuses.type(task.task.status) == .inProgress ? "square.inset.filled" : "square")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(color)
            }
            .buttonStyle(.plain)
            .help("Complete")
            // A checkbox drawn as a square: VoiceOver hears a toggle with its task.
            .accessibilityLabel(Self.plain(text))
            .accessibilityValue(Spoken.status(task.task.status))
            .accessibilityAddTraits(.isToggle)
            .accessibilityHint("Completes the task")
            VStack(alignment: .leading, spacing: 3) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Self.styled(text))
                                .lineLimit(whole ? nil : 2)
                                .multilineTextAlignment(rtl ? .trailing : .leading)
                                .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                            TaskStatusBadge(status: task.task.status)
                        }
                        if let reason = task.task.reason { TaskReasonLabel(reason: reason) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Spoken.task(task.task, note: Vault.title(of: task.path), today: .today()))
                .accessibilityHint("Opens the note at the task")
                meta
                links
            }
        }
    }

    private var meta: some View {
        HStack(spacing: 5) {
            if showsPlace {
                Text(Vault.title(of: task.path)).foregroundStyle(Palette.aqua)
                if !task.task.group.isEmpty { Text("› \(task.task.group)").foregroundStyle(.secondary) }
            }
            // The heading under the project, which the project's own heading does not say.
            if task.task.section != task.task.group, !task.task.section.isEmpty {
                Text("› \(task.task.section)").foregroundStyle(.secondary)
            }
            if let parent = row?.parent {
                Label(Self.plain(parent), systemImage: "arrow.turn.down.right")
                    .foregroundStyle(.secondary)
                    .help("A sub-task of: \(Self.plain(parent))")
            }
            if let progress = row?.progress {
                Label("\(progress.done)/\(progress.total)", systemImage: "checklist")
                    .monospacedDigit()
                    .foregroundStyle(progress.done == progress.total ? Palette.green : Palette.muted)
                    .help("\(progress.done) of \(Spoken.count(progress.total, "sub-task")) done")
                    .accessibilityLabel("\(progress.done) of \(Spoken.count(progress.total, "sub-task")) done")
            }
            TaskDayPills(task: task.task)
            TaskMarks(task: task.task)
            if Self.plain(task.task.text).count > Self.long {
                Button { whole.toggle() } label: {
                    Image(systemName: whole ? "chevron.up" : "ellipsis")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(whole ? "Show less" : "Show the whole task")
                .accessibilityLabel(whole ? "Show less" : "Show the whole task")
            }
        }
        .font(.caption).lineLimit(1)
    }

    /// The notes the task names, each a way to go there: the task line says what, its note says how.
    @ViewBuilder private var links: some View {
        if let openNote {
            let named = TaskText.links(task.task.text).prefix(3)
            if !named.isEmpty {
                HStack(spacing: 10) {
                    ForEach(Array(named.enumerated()), id: \.offset) { _, link in
                        Button { openNote(link.target) } label: {
                            Label(link.label, systemImage: "doc.text")
                                .font(.caption).foregroundStyle(Palette.link).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help("Open \(link.label)")
                        .accessibilityHint("Opens the note")
                    }
                }
            }
        }
    }

    /// The Tasks plugin's priority emoji, as a coloured mark: each its own.
    static let priority: [String: (symbol: String, color: Color)] = [
        "🔺": ("exclamationmark.2", Palette.red), "⏫": ("chevron.up.2", Palette.red), "🔼": ("chevron.up", Palette.accent),
        "🔽": ("chevron.down", Palette.blue), "⏬": ("chevron.down.2", Palette.blue),
    ]

    /// The sentence with no marks: `[[Target|label]]` as its label, `**bold**` as bold's letters.
    static func plain(_ text: String) -> String { TaskText.plain(text) }

    /// The sentence as it reads: bold, code, a tag and a link each drawn as what they are.
    static func styled(_ text: String) -> AttributedString {
        var out = AttributedString()
        for run in TaskText.runs(text) {
            var part = AttributedString(run.text)
            switch run {
            case .plain: break
            case .bold: part.inlinePresentationIntent = .stronglyEmphasized
            case .italic: part.inlinePresentationIntent = .emphasized
            case .code:
                part.inlinePresentationIntent = .code
                part.swiftUI.foregroundColor = Palette.mint
            case .highlight: part.swiftUI.backgroundColor = Palette.yellow.opacity(0.28)
            case .tag: part.swiftUI.foregroundColor = Palette.purple
            case .link, .web: part.swiftUI.foregroundColor = Palette.link
            }
            out += part
        }
        return out
    }
}

/// A task's days as words next to today, each in the colour of what it
/// means: a due day that passed is red, a plan that slipped is yellow.
struct TaskDayPills: View {
    var task: ParsedTask
    var today: Day = .today()
    /// A closed task's days say nothing urgent.
    var closed = false

    var body: some View {
        if let due = task.due { pill(due, due: true) }
        if let scheduled = task.scheduled, scheduled != task.due { pill(scheduled, due: false) }
    }

    private func pill(_ text: String, due: Bool) -> some View {
        let day = Day(text)
        let color = Self.color(day, due: due, today: today, closed: closed)
        let said = day.map { RelativeDay.label($0, today: today, due: due && !closed) } ?? text
        return Label(said, systemImage: due ? "calendar" : "hourglass")
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .background(color.opacity(0.13), in: Capsule())
            .fixedSize()
            .help("\(due ? "Due" : "Scheduled") \(text)")
            .accessibilityLabel("\(due ? "due" : "scheduled") \(said)")
    }

    static func color(_ day: Day?, due: Bool, today: Day, closed: Bool) -> Color {
        guard !closed, let day else { return Palette.muted }
        if day < today { return due ? Palette.red : Palette.yellow }
        return day == today ? Palette.accent : Palette.blue
    }
}

/// That a task repeats, and its priority.
struct TaskMarks: View {
    var task: ParsedTask

    var body: some View {
        if let rule = task.recurring {
            Image(systemName: "repeat").foregroundStyle(Palette.pink)
                .help("Repeats \(rule)")
                .accessibilityLabel("repeats \(rule)")
        }
        if let priority = task.priority, let mark = TaskRow.priority[priority] {
            Image(systemName: mark.symbol).foregroundStyle(mark.color)
                .help(Spoken.priority(priority) ?? "")
                .accessibilityLabel(Spoken.priority(priority) ?? "")
        }
    }
}

/// A group of the Today page: its tasks cut into projects, each under a
/// heading that folds, with sub-tasks under their parents. A long group
/// opens folded, so it is a page of projects and not of two hundred rows.
struct TaskListCard: View {
    var title: String
    var symbol: String
    var tasks: [VaultTask]
    var color: Color
    var model: WindowModel
    /// What the group is, under its title, for one whose name does not say it.
    var note: String?
    /// False for a group that is always shown whole: what is due.
    var folds = true
    @Environment(VaultStore.self) private var store
    /// The headings and the sub-task lists the person opened or shut against the rule.
    @ViewState private var flipped: Set<String> = []

    /// More tasks than this and the group has headings; more than `shut` and they start folded.
    static let headed = 6
    static let shut = 20

    var body: some View {
        if !tasks.isEmpty {
            let sections = store.taskSections(tasks)
            let headed = sections.count > 1 && tasks.count > Self.headed
            let shut = folds && tasks.count > Self.shut
            Card(title: title, symbol: symbol, color: color, count: tasks.count) {
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                // Lazy: only the rows on screen are made. Two hundred overdue
                // tasks made the page 135 MB the first time it showed.
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(sections) { section in
                        let open = !headed || (shut == flipped.contains(section.id))
                        if headed { heading(section, open: open) }
                        if open {
                            ForEach(section.rows) { row in
                                rows(row, showsPlace: !headed)
                                    .padding(.leading, headed ? 18 : 0)
                            }
                        }
                    }
                }
            }
        }
    }

    private func flip(_ id: String) {
        withMotion(.snappy) {
            if flipped.contains(id) { flipped.remove(id) } else { flipped.insert(id) }
        }
    }

    private func heading(_ section: TaskLists.Section, open: Bool) -> some View {
        Button { flip(section.id) } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.caption2.weight(.bold)).foregroundStyle(.secondary).frame(width: 12)
                Text(Vault.title(of: section.path)).foregroundStyle(Palette.aqua)
                if !section.project.isEmpty { Text("› \(section.project)").foregroundStyle(.secondary) }
                Text("\(section.count)")
                    .font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(color)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(color.opacity(0.14), in: Capsule())
                Spacer(minLength: 0)
            }
            .font(.callout.weight(.medium)).lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(section.path)
        .accessibilityLabel("\(Vault.title(of: section.path)), \(section.project), \(Spoken.count(section.count, "task"))")
        .accessibilityValue(open ? "open" : "folded")
        .accessibilityHint(open ? "Folds the project" : "Shows the project's tasks")
    }

    @ViewBuilder
    private func rows(_ row: TaskLists.Row, showsPlace: Bool) -> some View {
        one(row.task, row: row, showsPlace: showsPlace)
        if !row.children.isEmpty {
            let id = "sub\u{1}" + row.id
            // A few sub-tasks are shown; many are one line until asked for.
            let open = (row.children.count <= 3) != flipped.contains(id)
            Button { flip(id) } label: {
                Label(Spoken.count(row.children.count, "sub-task"), systemImage: open ? "chevron.down" : "chevron.right")
                    .font(.caption).foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 26)
            .accessibilityValue(open ? "open" : "folded")
            if open {
                ForEach(row.children) { child in
                    one(child, row: nil, showsPlace: false).padding(.leading, 26)
                }
            }
        }
    }

    private func one(_ task: VaultTask, row: TaskLists.Row?, showsPlace: Bool) -> some View {
        TaskRow(task: task, color: color, row: row, showsPlace: showsPlace, openNote: { model.openLinked($0, from: task.path, store: store) }) {
            model.open(task.path, line: task.task.line, store: store)
        }
        .contextMenu {
            Button("Edit Task…") { model.taskEdit = TaskRef(path: task.path, line: task.task.line) }
            StatusMenu(task: task, model: model)
            Button("Cancel Task…") { model.taskCancel = TaskCancel(task: task) }
            PostponeMenu(task: task)
            Button("Open the Note") { model.open(task.path, line: task.task.line, store: store) }
        }
    }
}

extension WindowModel {
    /// Opens the note a task's `[[Target#Heading]]` names, as the link resolves from the task's own note.
    func openLinked(_ target: String, from source: String, store: VaultStore) {
        let parts = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(parts.first ?? "")
        guard let path = name.isEmpty ? source : store.index.resolve(name, from: source) else {
            store.notice = "No note named \(name) yet."
            return
        }
        open(path, heading: parts.count > 1 ? String(parts[1]) : nil, store: store)
    }
}
