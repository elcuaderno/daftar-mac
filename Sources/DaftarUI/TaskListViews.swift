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
    /// What the buttons at the row's end do; nil for a row with none.
    var actions: Actions?
    /// The buttons shown without the pointer on the row: a picture's way to see them.
    var showsActions = false
    /// The row the page's keys act on.
    var selected = false
    /// Its epic's chip, where the view mixes epics.
    var showsEpic = true
    /// Opens another task's note at its line: what the blocked mark opens.
    var openTask: ((VaultTask) -> Void)?
    /// The mark before its text on Today's Do today: `3d late` in red, or the purple half circle.
    var mark: TaskLists.DoToday?
    var open: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.colorSchemeContrast) private var contrast
    /// The row's own flag, not `hoverHighlight`'s: the buttons at its end come with it.
    @ViewState private var hovered = false

    /// The quick actions of a row: the day it is for moved to today or to
    /// tomorrow, and its form. One that is nil has no button.
    struct Actions {
        var today: (() -> Void)?
        var tomorrow: (() -> Void)?
        var edit: (() -> Void)?

        /// The actions of [task] in a window: a task already for today has
        /// no Today, one for tomorrow no Tomorrow, and a read-only vault none.
        @MainActor
        init(_ task: VaultTask, model: WindowModel, store: VaultStore, today: Day = .today()) {
            guard !store.readOnly else { return }
            let day = task.task.day.flatMap(Day.init)
            if day != today { self.today = { store.setDay(of: task, to: today) } }
            if day != today.adding(days: 1) { tomorrow = { store.setDay(of: task, to: today.adding(days: 1)) } }
            edit = { model.taskEdit = TaskRef(path: task.path, line: task.task.line) }
        }
    }

    /// The side of the square the tick answers on: the glyph alone was too small to hit.
    static let hit: CGFloat = 22

    /// A sentence longer than this is cut to two lines, with a way to read all of it.
    static let long = 110

    var body: some View {
        let text = task.task.text
        let rtl = TextDirection.startsRtl(text)
        // Kept by the store: a lazy row scrolled away and made again still shows its whole sentence.
        let whole = store.todayFolds.folds.showsWhole(task.id)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
            } label: {
                // The phone's squares: open, and in progress with a dot.
                Image(systemName: store.index.statuses.type(task.task.status) == .inProgress ? "square.inset.filled" : "square")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(minWidth: Self.hit, minHeight: Self.hit)
                    .contentShape(Rectangle())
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
                            if let late = mark?.mark {
                                Text(late).font(.caption.weight(.semibold)).foregroundStyle(Palette.red)
                                    .accessibilityLabel(late.replacingOccurrences(of: "d late", with: " days late"))
                            } else if mark == .inProgress {
                                Image(systemName: "circle.lefthalf.filled").font(.caption).foregroundStyle(Palette.purple)
                                    .accessibilityLabel("In progress")
                            }
                            Text(Self.styled(text))
                                .lineLimit(whole ? nil : 2)
                                .multilineTextAlignment(rtl ? .trailing : .leading)
                                .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                            TaskStatusBadge(status: task.task.status)
                        }
                        if let reason = task.task.reason { TaskReasonLabel(reason: reason) }
                        TaskWorkMarks(task: task, showsEpic: showsEpic, open: openTask)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The row's name replaces its children's: who it waits for, its blocker and its epic are said in it.
                .accessibilityLabel(store.work.spoken(task, showsEpic: showsEpic, today: .today()))
                .accessibilityHint("Opens the note at the task")
                // VoiceOver has the actions always: it has no pointer to bring the buttons up.
                .accessibilityActions {
                    if let openTask, let blocker = store.work.firstBlocker(task) { Button("Open Blocker") { openTask(blocker) } }
                    if let today = actions?.today { Button("Do Today", action: today) }
                    if let tomorrow = actions?.tomorrow { Button("Do Tomorrow", action: tomorrow) }
                    if let edit = actions?.edit { Button("Edit Task", action: edit) }
                }
                meta
                links
            }
        }
        .padding(.horizontal, Self.wash).padding(.vertical, 3)
        .background(color.opacity(selected ? 0.2 : HoverStyle.opacity(hovering: hovered, contrast: contrast == .increased)), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(color.opacity(selected ? 0.55 : 0)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(alignment: .topTrailing) {
            if let actions, hovered || showsActions { buttons(actions) }
        }
        // The wash is wider than the row: the text stays where the card's other lines are.
        .padding(.horizontal, -Self.wash)
        .onHover { hovered = $0 }
    }

    static let wash: CGFloat = 6

    /// The buttons over the row's end, on a ground of their own so the
    /// sentence under them does not show through.
    private func buttons(_ actions: Actions) -> some View {
        HStack(spacing: 2) {
            if let today = actions.today { button("Do Today", "sun.max", today) }
            if let tomorrow = actions.tomorrow { button("Do Tomorrow", "sunrise", tomorrow) }
            if let edit = actions.edit { button("Edit Task…", "pencil", edit) }
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(Palette.background, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(color.opacity(0.35)))
        .padding(3)
        // The row's own element says these as its actions.
        .accessibilityHidden(true)
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout.weight(.medium))
                .foregroundStyle(color)
                .frame(width: Self.hit, height: Self.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private var meta: some View {
        let whole = store.todayFolds.folds.showsWhole(task.id)
        return HStack(spacing: 5) {
            if showsPlace {
                Text(Vault.title(of: task.path)).foregroundStyle(Palette.aqua)
                if !task.task.group.isEmpty { Text("› \(task.task.group)").subdued() }
            }
            // The heading under the project, which the project's own heading does not say.
            if task.task.section != task.task.group, !task.task.section.isEmpty {
                Text("› \(task.task.section)").subdued()
            }
            if let parent = row?.parent {
                Label(Self.plain(parent), systemImage: "arrow.turn.down.right")
                    .subdued()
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
                Button { store.todayFolds.flipWhole(task.id) } label: {
                    Image(systemName: whole ? "chevron.up" : "ellipsis")
                }
                .buttonStyle(.plain).subdued()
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
            case .strikethrough: part.inlinePresentationIntent = .strikethrough
            case .tag: part.swiftUI.foregroundColor = Palette.purple
            case .link, .web: part.swiftUI.foregroundColor = Palette.link
            }
            out += part
        }
        return out
    }
}

/// A task's days as words next to today, each in the colour of what it
/// means: a due day that passed is red, a plan that slipped is yellow. A
/// task that repeats by the Jalali calendar says its days as Jalali days,
/// `۱۲ دی ۱۴۰۵` (`docs/specs/jalali-dates-on-tasks.md` in daftar-linux).
struct TaskDayPills: View {
    var task: ParsedTask
    var today: Day = .today()
    /// A closed task's days say nothing urgent.
    var closed = false
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        if let due = task.due { pill(due, due: true) }
        if let scheduled = task.scheduled, scheduled != task.due { pill(scheduled, due: false) }
    }

    private func pill(_ text: String, due: Bool) -> some View {
        let day = Day(text)
        let color = Self.color(day, due: due, today: today, closed: closed)
        let jalali = task.repeatsByJalali ? day.map(Jalali.date) : nil
        let said = jalali ?? day.map { RelativeDay.label($0, today: today, due: due && !closed) } ?? text
        return Label {
            // The Jalali day is right to left: its own run, so the day stays on the right of the month.
            Text(said).environment(\.layoutDirection, jalali == nil ? direction : .rightToLeft)
        } icon: {
            Image(systemName: due ? "calendar" : "hourglass")
        }
        .foregroundStyle(color)
        .padding(.horizontal, 5)
        .background(color.opacity(0.13), in: Capsule())
        .fixedSize()
        .help("\(due ? "Due" : "Scheduled") \(text)")
        // As the reader's chip: the tooltip and the spoken label keep the Gregorian day.
        .accessibilityLabel("\(due ? "due" : "scheduled") \(jalali == nil ? said : text)")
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
    /// The task whose buttons show with no pointer on it: a picture's way to see them.
    var shownActions: String?
    /// The project whose New Task button shows with no pointer on it: a picture's way to see it.
    var shownAdd: String?
    /// The mark of each task by its id: Do today's `3d late` and half circle.
    var marks: [String: TaskLists.DoToday] = [:]
    /// The id its folds and the keys' places are kept by, when not its title (`doToday`).
    var card: String?
    /// The tasks kept back after [tasks], which `Show all N` (calling [showAll]) brings: Do today's.
    var hidden = 0
    var showAll: (() -> Void)?
    /// A button at the end of its header: Slipped's Review.
    var action: CardAction?
    private var cardID: String { card ?? title }
    @Environment(VaultStore.self) private var store
    /// The project heading under the pointer, which shows its New Task button.
    @ViewState private var hoveredSection: String?

    var body: some View {
        if !tasks.isEmpty {
            let sections = store.taskSections(tasks)
            let headed = TodayFolds.isHeaded(count: tasks.count, sections: sections.count)
            // The folds are the store's, kept for the vault: this view goes each time a note is opened.
            let kept = store.todayFolds.folds
            Card(title: title, symbol: symbol, color: color, count: tasks.count + hidden, action: action) {
                if let note { Text(note).font(.caption).subdued() }
                // Lazy: only the rows on screen are made. Two hundred overdue
                // tasks made the page 135 MB the first time it showed.
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(sections) { section in
                        let open = kept.isOpen(card: cardID, section: section.id, count: tasks.count, sections: sections.count, folds: folds)
                        if headed { heading(section, open: open) }
                        if open {
                            ForEach(section.rows) { row in
                                rows(row, showsPlace: !headed)
                                    .padding(.leading, headed ? 18 : 0)
                            }
                        }
                    }
                }
                if hidden > 0, let showAll {
                    Button("Show all \(tasks.count + hidden)") { withMotion(.snappy) { showAll() } }
                        .buttonStyle(.link).font(.callout)
                        .accessibilityHint("Shows the other \(Spoken.count(hidden, "task"))")
                }
            }
        }
    }

    private func flip(_ id: String) {
        withMotion(.snappy) { store.todayFolds.flip(id) }
    }

    private func heading(_ section: TaskLists.Section, open: Bool) -> some View {
        let fold = TodayFolds.id(card: cardID, section: section.id)
        // The heading the page's keys stand on.
        let chosen = model.todaySelected == fold
        return Button { flip(fold) } label: { headingLabel(section, open: open) }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { addButton(section) }
        .onHover { inside in
            if inside { hoveredSection = section.id } else if hoveredSection == section.id { hoveredSection = nil }
        }
        .padding(.horizontal, TaskRow.wash).padding(.vertical, 3)
        .background(color.opacity(chosen ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(color.opacity(chosen ? 0.55 : 0)))
        .padding(.horizontal, -TaskRow.wash).padding(.vertical, -3)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .id(fold)
        .help(section.path)
        .accessibilityLabel("\(Vault.title(of: section.path)), \(section.project), \(Spoken.count(section.count, "task"))")
        .accessibilityValue(open ? "open" : "folded")
        .accessibilityHint(open ? "Folds the project" : "Shows the project's tasks")
        .accessibilityActions {
            if !section.project.isEmpty { Button("New Task in \(section.project)") { add(in: section) } }
        }
    }

    /// A project's heading: its fold, its note, its project and how many tasks it has.
    private func headingLabel(_ section: TaskLists.Section, open: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(.caption2.weight(.bold)).subdued().frame(width: 12)
            Text(Vault.title(of: section.path)).foregroundStyle(Palette.aqua)
            if !section.project.isEmpty { Text("› \(section.project)").subdued() }
            Text("\(section.count)")
                .font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(color)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(color.opacity(0.14), in: Capsule())
            Spacer(minLength: 0)
        }
        .font(.callout.weight(.medium)).lineLimit(1)
        .contentShape(Rectangle())
    }

    /// The + at the end of a project's heading, under the pointer or picked by the keys.
    @ViewBuilder private func addButton(_ section: TaskLists.Section) -> some View {
        let shown: Bool = !section.project.isEmpty && (hoveredSection == section.id || shownAdd == section.id)
        if shown {
            Button { add(in: section) } label: {
                Image(systemName: "plus").font(.caption.weight(.bold)).foregroundStyle(color)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New task in \(section.project)")
            .accessibilityLabel("New task in \(section.project)")
        }
    }

    private func add(in section: TaskLists.Section) {
        if let new = Self.newTask(in: section, store: store) { model.taskNew = new }
    }

    /// New Task's form for the end of [section]'s project in its note, the
    /// heading found by line (`TaskLists.headingLine`); nil, with the reason
    /// in the notice, in a read-only vault or when the heading is gone.
    static func newTask(in section: TaskLists.Section, store: VaultStore) -> NewTask? {
        guard !store.readOnly else {
            store.notice = VaultStore.readOnlyNotice
            return nil
        }
        let headings = Sections.headings(in: store.text(of: section.path) ?? "")
        guard let line = TaskLists.headingLine(of: section, in: headings) else {
            store.notice = "\(section.project) is no longer a heading of \(Vault.title(of: section.path))."
            return nil
        }
        return NewTask(path: section.path, headingLine: line)
    }

    @ViewBuilder
    private func rows(_ row: TaskLists.Row, showsPlace: Bool) -> some View {
        one(row.task, row: row, showsPlace: showsPlace)
        if !row.children.isEmpty {
            let id = TodayFolds.id(card: cardID, row: row.id)
            // A few sub-tasks are shown; many are one line until asked for.
            let open = store.todayFolds.folds.showsSubTasks(card: cardID, row: row.id, children: row.children.count)
            Button { flip(id) } label: {
                Label(Spoken.count(row.children.count, "sub-task"), systemImage: open ? "chevron.down" : "chevron.right")
                    .font(.caption).subdued()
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
        let place = TaskLists.Cursor.id(card: cardID, task: task.id)
        return TaskRow(
            task: task, color: color, row: row, showsPlace: showsPlace, openNote: { model.openLinked($0, from: task.path, store: store) },
            actions: TaskRow.Actions(task, model: model, store: store), showsActions: shownActions == task.id,
            selected: model.todaySelected == place, openTask: { model.open($0.path, line: $0.task.line, store: store) }, mark: marks[task.id]
        ) {
            model.open(task.path, line: task.task.line, store: store)
        }
        // What the keys' selection is brought into view by.
        .id(place)
        .contextMenu { TaskRowMenu(task: task, model: model) }
    }
}

/// What a right click on a task offers, wherever the task is drawn: a row of
/// Today, a box of the timeline, a row of the menu bar. With no window
/// ([model] nil, the menu bar) it has what needs no sheet and no note pane:
/// the days and the statuses that ask for no reason.
struct TaskRowMenu: View {
    var task: VaultTask
    var model: WindowModel?
    @Environment(VaultStore.self) private var store

    var body: some View {
        let today = Day.today()
        let day = task.task.day.flatMap(Day.init)
        if let model {
            Button("Edit Task…") { model.taskEdit = TaskRef(path: task.path, line: task.task.line) }
        }
        StatusMenu(task: task, model: model)
        if let model {
            Button("Cancel Task…") { model.taskCancel = TaskCancel(task: task) }
            TaskWorkMenu(task: task, model: model)
        }
        if task.task.isOpen {
            Divider()
            if day != today { Button("Do Today") { store.setDay(of: task, to: today) } }
            if day != today.adding(days: 1) { Button("Do Tomorrow") { store.setDay(of: task, to: today.adding(days: 1)) } }
            PostponeMenu(task: task)
            if TaskTime.parse(task.task.text) != nil {
                Button("Clear Time") { store.clearTime(task) }
            }
        }
        if let model {
            Divider()
            Button("Open the Note") { model.open(task.path, line: task.task.line, store: store) }
        }
    }
}

extension VaultStore {
    /// The day [task] is filed by, its due day or else its scheduled one,
    /// set to [day]: a plan stays a plan and a deadline a deadline
    /// (`TaskBoard.Drop.due`). The line is read again at the write.
    func setDay(of task: VaultTask, to day: Day) {
        withMotion(.snappy) { _ = moveTask(task, to: .due(day.description)) }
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
