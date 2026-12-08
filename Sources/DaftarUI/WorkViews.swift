import AppKit
import DaftarCore
import SwiftUI

/// Work items in the app (`docs/specs/work-items.md` in daftar-linux): who a
/// task waits for, what blocks it and its epic on a task row, the task's
/// menu items for its ID and its blockers, "Waiting for" and the blocker
/// picker, the Ready and Waiting lists, the Epics board and an epic's
/// panel above its note.

// MARK: A task row's marks

/// After a task's reason: who it waits for, what blocks it (a button that
/// opens the blocker) and, where views mix epics, its epic as a chip.
struct TaskWorkMarks: View {
    var task: VaultTask
    var showsEpic = true
    /// Opens a task's note at its line; nil leaves the lock a plain mark.
    var open: ((VaultTask) -> Void)?
    @Environment(VaultStore.self) private var store

    var body: some View {
        let work = store.work
        let at = work.find(task.path, line: task.task.line)
        let mark = at.flatMap(work.blockedMark)
        let blocker = at.flatMap { work.blockers($0).first }.map { work.tasks[$0] }
        let epic = showsEpic ? at.flatMap(work.epic) : nil
        if task.task.waiting != nil || mark != nil || epic != nil {
            HStack(spacing: 8) {
                if let waiting = task.task.waiting {
                    Label { Text(TaskRow.plain(waiting)) } icon: { Image(systemName: "person").accessibilityHidden(true) }
                        .subdued()
                        .accessibilityLabel("Waiting for \(TaskRow.plain(waiting))")
                }
                if let mark {
                    let lock = Label { Text(mark) } icon: { Image(systemName: "lock.fill").accessibilityHidden(true) }
                        .foregroundStyle(Palette.accent)
                    if let blocker, let open {
                        Button { open(blocker) } label: { lock }
                            .buttonStyle(.plain)
                            .help("Open what blocks it: \(TaskRow.plain(blocker.task.text))")
                            .accessibilityLabel("Blocked by \(mark)")
                            .accessibilityHint("Opens the blocking task")
                    } else {
                        lock.accessibilityLabel("Blocked by \(mark)")
                    }
                }
                if let epic {
                    Text(epic.name)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Palette.muted.opacity(0.14), in: Capsule())
                        .subdued()
                        .accessibilityLabel("Epic \(epic.name)")
                }
            }
            .font(.caption).lineLimit(1)
        }
    }
}

// MARK: The task's menu

/// The task's menu items of work items: Copy ID or Add ID, and Blocked by….
struct TaskWorkMenu: View {
    var task: VaultTask
    var model: WindowModel
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let id = task.task.id {
            Button("Copy ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(id, forType: .string)
            }
        } else {
            Button("Add ID") { store.addTaskID(task) }.disabled(store.readOnly)
        }
        Button("Blocked by…") { model.blockerPick = BlockerPick(task: task) }.disabled(store.readOnly)
    }
}

// MARK: Asking who

/// A task to set to an `ON_HOLD` status, asked who it waits for first.
struct TaskWaiting: Identifiable {
    var task: VaultTask
    var status: Character
    /// The status was chosen by name (the Status menu), not by a column:
    /// it is the one written, even when the task is on hold already.
    var chosen = false
    var id: String { task.id }

    /// The status Set writes: the one chosen; for a move to the Waiting
    /// column, a task on hold keeps its own status and only who it waits
    /// for changes.
    func written(_ statuses: TaskStatuses) -> Character {
        !chosen && statuses.type(task.task.status) == statuses.type(status) ? task.task.status : status
    }
}

/// Asks who a task waits for before it goes on hold
/// (`docs/specs/work-items.md`, 4.3): one field, Return sets the status
/// (with no one when it is empty), Escape leaves it as it was.
struct WaitingForSheet: View {
    var request: TaskWaiting
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var who = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Waiting for").font(.title3.weight(.semibold))
            Text(TaskRow.plain(request.task.task.text)).subdued().lineLimit(2)
            TextField("Who? (optional)", text: $who)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .accessibilityLabel("Waiting for")
            HStack {
                Spacer()
                Button("Back", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Button("Set") {
                    let status = request.written(store.index.statuses)
                    withMotion(.snappy) { _ = store.setTaskStatus(request.task, to: status, waiting: who) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent).tint(Palette.yellow)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            who = request.task.task.waiting ?? ""
            focused = true
        }
    }
}

// MARK: Picking a blocker

/// A task to give a blocker.
struct BlockerPick: Identifiable {
    var task: VaultTask
    var id: String { task.id }
}

/// Picks the task that [request]'s task waits on; the pick adds the
/// dependency (`docs/specs/work-items.md`, 3.3).
struct BlockerPickerSheet: View {
    var request: BlockerPick
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Blocked by").font(.title3.weight(.semibold))
            Text(TaskRow.plain(request.task.task.text)).subdued().lineLimit(2)
            BlockerList(excluding: request.task.id) { blocker in
                withMotion(.snappy) { _ = store.linkTasks(blocked: request.task, blocker: blocker) }
                dismiss()
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}

/// A search over the text of the open tasks, and the tasks it finds: a
/// click, or Return for the first, picks one.
struct BlockerList: View {
    /// The task that is not offered: the one that would wait.
    var excluding: String?
    var pick: (VaultTask) -> Void
    @Environment(VaultStore.self) private var store
    @ViewState private var query = ""
    @FocusState private var focused: Bool

    /// The most rows the list shows.
    static let rows = 40

    var body: some View {
        let found = matches
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search the open tasks", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .accessibilityLabel("Search the open tasks")
                .onSubmit { if let first = found.first { pick(first) } }
            List(found) { task in
                Button { pick(task) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TaskRow.plain(task.task.text)).lineLimit(2)
                        Text(Vault.title(of: task.path) + (task.task.section.isEmpty ? "" : " › \(task.task.section)"))
                            .font(.caption).subdued()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 300)
        }
        .onAppear { focused = true }
    }

    private var matches: [VaultTask] {
        let work = store.work
        let needle = Slugs.fold(query.trimmingCharacters(in: .whitespaces))
        var out: [VaultTask] = []
        for i in work.tasks.indices where work.isOpen(i) && work.tasks[i].id != excluding {
            let task = work.tasks[i]
            if needle.isEmpty || Slugs.fold(task.task.text).contains(needle) { out.append(task) }
            if out.count == Self.rows { break }
        }
        return out
    }
}

// MARK: Ready and Waiting

/// Ready (⌘5) and Waiting (⌘6), beside Today (`docs/specs/work-items.md`, 6):
/// the tasks to do now, by note and heading, and the tasks waiting on
/// someone, by who.
struct WorkListView: View {
    enum Kind { case ready, waiting }

    var kind: Kind
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store

    /// A group of the list: a card with its tasks.
    struct ListGroup {
        var title: String
        var subtitle: String?
        var tasks: [VaultTask]
    }

    /// What the groups are made from: the vault's revision, the day and the focus.
    struct GroupsKey: Equatable {
        var revision: Int
        var day: Day
        var focus: AreaScope?
        var areas: Areas
    }

    /// The groups, kept until the vault, the day or the focus changes: worked
    /// out at each drawing, a list of 5,000 tasks cost 85 ms of the main thread
    /// a time in a debug build.
    @ViewState private var groupsMemo = Memo<GroupsKey, [ListGroup]>()

    private func groups(_ work: WorkItems, today: Day) -> [ListGroup] {
        let focus = model.focus
        return groupsMemo.value(for: GroupsKey(revision: store.revision, day: today, focus: focus, areas: store.areas)) {
            // The focus narrows the lists to its area's notes; what blocks a task is still read from every note.
            let keep = { (path: String) in store.holds(path, in: focus) }
            return switch kind {
            case .ready:
                work.ready(today: today, within: keep).map { ListGroup(title: Vault.title(of: $0.path), subtitle: $0.heading.isEmpty ? nil : $0.heading, tasks: $0.tasks.map { work.tasks[$0] }) }
            case .waiting:
                work.waiting(within: keep).map { ListGroup(title: $0.who, subtitle: nil, tasks: $0.tasks.map { work.tasks[$0] }) }
            }
        }
    }

    var body: some View {
        let work = store.work
        let focus = model.focus
        let today = Day.today()
        let groups = groups(work, today: today)
        let count = groups.reduce(0) { $0 + $1.tasks.count }
        ScrollView {
            // Lazy: a vault of 3,000 notes has 2,000 cards on Ready, and every
            // one was made and laid out before the page showed (5 s in a debug build).
            LazyVStack(alignment: .leading, spacing: Metrics.pageSpacing) {
                if groups.isEmpty {
                    let whole = kind == .ready ? !work.ready(today: today).isEmpty : !work.waiting().isEmpty
                    if let focus, whole {
                        EmptyStateView(state: EmptyStates.narrowed(store.name(of: focus), icon: kind == .ready ? "ready" : "waiting")) { model.run($0, store: store) }
                    } else {
                        EmptyStateView(state: empty(work).writable(!store.readOnly)) { model.run($0, store: store) }
                    }
                }
                ForEach(groups.indices, id: \.self) { at in
                    let group = groups[at]
                    Card(title: group.subtitle.map { "\(group.title) › \($0)" } ?? group.title,
                         symbol: kind == .ready ? "doc.text" : "person", color: color, count: group.tasks.count) {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(group.tasks) { task in
                                TaskRow(task: task, color: color, openTask: openTask) { openTask(task) }
                                    .contextMenu { TaskRowMenu(task: task, model: model) }
                            }
                        }
                    }
                }
            }
            .pageColumn(pinned: true)
        }
        .pinnedPageHeader {
            PageHeaderView(
                title: kind == .ready ? "Ready" : "Waiting",
                summary: PageHeader.summary(kind == .ready
                    ? .ready(tasks: count, notes: Set(groups.flatMap { $0.tasks.map(\.path) }).count)
                    : .waiting(tasks: count, people: groups.filter { $0.title != "Someone" }.count)),
                help: kind == .ready
                    ? "The open tasks to do now: not on hold, not blocked, and not started or scheduled later"
                    : "The open tasks waiting on someone: on hold, or with a person to wait for",
                focus: model)
        }
    }

    private var color: Color { kind == .ready ? Palette.green : Palette.yellow }

    /// The page with no task, in the spec's words.
    private func empty(_ work: WorkItems) -> EmptyState {
        switch kind {
        case .ready: EmptyStates.ready(work, today: .today())
        case .waiting: EmptyStates.waiting(onHold: work.statuses.first(.onHold)?.symbol)
        }
    }

    private func openTask(_ task: VaultTask) { model.open(task.path, line: task.task.line, store: store) }
}

// MARK: The Epics board

/// ⇧⌘E: the epics as cards in columns by their `status`, the closed
/// statuses folded into one column at the end (`docs/specs/work-items.md`,
/// 5.4). A card dropped on another column writes its note's `status`, and
/// nothing else.
struct EpicsBoardView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    @ViewState private var showsClosed = false
    @ViewState private var target: String?

    var body: some View {
        let work = store.work
        let focus = model.focus
        let board = work.board { store.holds($0, in: focus) }
        let epics = work.epics.values.filter { store.holds($0.path, in: focus) }
        VStack(spacing: 0) {
            header(epics)
            if let focus, epics.isEmpty, !work.epics.isEmpty {
                EmptyStateView(state: EmptyStates.narrowed(store.name(of: focus), icon: "epics")) { model.run($0, store: store) }
            } else if work.epics.isEmpty {
                let state = EmptyStates.noEpics(folder: model.currentFolder, firstStatus: work.settings.epicStatuses.first ?? "backlog")
                EmptyStateView(state: state.writable(!store.readOnly)) { model.run($0, store: store) }
            } else if epics.allSatisfy(\.closed), !showsClosed {
                EmptyStateView(state: EmptyStates.epicsClosed(epics.count)) { action in
                    if action == .showClosed { withMotion(.snappy) { showsClosed = true } }
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(board.columns) { column($0, statuses: work.settings.epicStatuses) }
                        if showsClosed {
                            ForEach(board.closed) { column($0, statuses: work.settings.epicStatuses) }
                        } else if !board.closed.isEmpty {
                            closedSummary(board.closed)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background)
    }

    private func header(_ epics: [Epic]) -> some View {
        let closed = epics.filter(\.closed).count
        return PageHeaderView(title: "Epics", summary: PageHeader.summary(.epics(open: epics.count - closed, closed: closed)), focus: model) {
            Toggle(isOn: Binding(get: { showsClosed }, set: { on in withMotion(.snappy) { showsClosed = on } })) {
                Label("Closed", systemImage: "archivebox")
            }
            .toggleStyle(.button)
            .help("Show a column for each closed status, not one folded column")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func column(_ column: EpicColumn, statuses: [String]) -> some View {
        let color = Self.color(column.status, in: statuses)
        let lit = target == column.status
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9).accessibilityHidden(true)
                Text(column.status.capitalized).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(column.cards.count)").font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(color.opacity(0.18), in: Capsule())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(column.status.capitalized), \(Spoken.count(column.cards.count, "epic"))")
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glassEffect(.regular.tint(color.opacity(0.22)), in: .rect(cornerRadius: 12))
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(column.cards) { card($0, color: color, statuses: statuses) }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
        }
        .padding(8)
        .frame(width: 280)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(color.opacity(lit ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color.opacity(lit ? 0.8 : 0), lineWidth: 2))
        .motionAnimation(.snappy, value: lit)
        .dropDestination(for: String.self) { paths, _ in drop(paths, on: column.status) } isTargeted: { over in
            if over { target = column.status } else if target == column.status { target = nil }
        }
    }

    /// The closed statuses folded: a row for each with its count, each a
    /// place to drop a card on; a click unfolds them into columns.
    private func closedSummary(_ columns: [EpicColumn]) -> some View {
        let count = columns.reduce(0) { $0 + $1.cards.count }
        return VStack(alignment: .leading, spacing: 10) {
            Button { withMotion(.snappy) { showsClosed = true } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "archivebox.fill").foregroundStyle(Palette.muted).accessibilityHidden(true)
                    Text("Closed").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(count)").font(.caption.monospacedDigit().weight(.semibold))
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).subdued().accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Closed, \(Spoken.count(count, "epic"))")
            .accessibilityHint("Shows a column for each closed status")
            .help("Show a column for each closed status")
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glassEffect(.regular.tint(Palette.muted.opacity(0.22)), in: .rect(cornerRadius: 12))
            ForEach(columns) { column in
                let lit = target == column.status
                HStack {
                    Text(column.status.capitalized)
                    Spacer()
                    Text("\(column.cards.count)").monospacedDigit().subdued()
                }
                .font(.callout)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Palette.muted.opacity(lit ? 0.22 : 0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.muted.opacity(lit ? 0.8 : 0), lineWidth: 2))
                .motionAnimation(.snappy, value: lit)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(column.status.capitalized), \(Spoken.count(column.cards.count, "epic"))")
                .dropDestination(for: String.self) { paths, _ in drop(paths, on: column.status) } isTargeted: { over in
                    if over { target = column.status } else if target == column.status { target = nil }
                }
            }
        }
        .padding(8)
        .frame(width: 200)
        .background(Palette.muted.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func card(_ card: EpicCard, color: Color, statuses: [String]) -> some View {
        EpicCardView(card: card, color: color, logo: Self.logo(of: card.epic.path, folder: store.logo(of:)))
            .onTapGesture { model.open(card.epic.path, store: store) }
            .focusable(interactions: .activate)
            .onKeyPress(.return) {
                model.open(card.epic.path, store: store)
                return .handled
            }
            .accessibilityAction(.default) { model.open(card.epic.path, store: store) }
            .accessibilityActions {
                ForEach(statuses.filter { $0 != card.epic.status }, id: \.self) { status in
                    Button("Move to \(status.capitalized)") { move(card.epic, to: status) }
                }
            }
            .draggable(card.epic.path) {
                Text(card.epic.name).font(.headline).padding(10).frame(width: 220, alignment: .leading)
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11))
            }
            .contextMenu {
                Button("Open \(card.epic.name)") { model.open(card.epic.path, store: store) }
                Divider()
                Menu("Move to") {
                    ForEach(statuses.filter { $0 != card.epic.status }, id: \.self) { status in
                        Button(status.capitalized) { move(card.epic, to: status) }
                    }
                }
            }
    }

    private func drop(_ paths: [String], on status: String) -> Bool {
        target = nil
        var moved = false
        for path in paths {
            guard let epic = store.work.epics[path], epic.status != status else { continue }
            move(epic, to: status)
            moved = true
        }
        return moved
    }

    /// Writes the status; the board reads the vault again when the file
    /// watcher sees the write. The move is said once it is written.
    private func move(_ epic: Epic, to status: String) {
        store.setEpicStatus(epic, to: status) { announce(Self.moved(epic, to: status)) }
    }

    static func moved(_ epic: Epic, to status: String) -> String { "\(epic.name) moved to \(status.capitalized)" }

    /// The logo of the epic's folder or the nearest folder above it with one,
    /// as the Job Board draws a company's. [folder] gives a folder's logo:
    /// the store's, kept until the files change, so a redraw (each hover
    /// of a drag) does not read every file's name for each card again.
    static func logo(of path: String, folder logo: (String) -> String?) -> String? {
        var parts = path.split(separator: "/").dropLast()
        while !parts.isEmpty {
            if let found = logo(parts.joined(separator: "/")) { return found }
            parts = parts.dropLast()
        }
        return nil
    }

    /// An open status's colour by its place among the statuses; a closed one is muted.
    static func color(_ status: String, in statuses: [String]) -> Color {
        let colors = [Palette.muted, Palette.blue, Palette.accent, Palette.green, Palette.red]
        return colors[(statuses.firstIndex(of: status) ?? 0) % colors.count]
    }
}

/// One epic on the board: its logo and name, its context, its target day
/// (red once passed while it is open), its progress, and how many of its
/// tasks are blocked and waiting. For VoiceOver it is one element.
struct EpicCardView: View {
    var card: EpicCard
    var color: Color
    var logo: String?

    var body: some View {
        let epic = card.epic, progress = card.progress
        let late = !epic.closed && epic.target.map { $0 < Day.today() } == true
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 9) {
                if let logo { CompanyLogo(path: logo, size: 24) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(epic.name).font(.headline).lineLimit(2)
                    if !epic.context.isEmpty || epic.tag != nil {
                        Text([epic.context, epic.tag].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).subdued().lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if let target = epic.target {
                Label(target.description, systemImage: "flag.checkered")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(late ? Palette.red : Palette.green)
            }
            if let ratio = progress.ratio {
                HStack(spacing: 6) {
                    ProgressView(value: ratio).tint(color)
                    Text("\(progress.done)/\(progress.total)").font(.caption.monospacedDigit()).subdued()
                }
            }
            if progress.blocked > 0 || progress.waiting > 0 {
                HStack(spacing: 8) {
                    if progress.blocked > 0 { Label("\(progress.blocked) blocked", systemImage: "lock.fill").foregroundStyle(Palette.accent) }
                    if progress.waiting > 0 { Label("\(progress.waiting) waiting", systemImage: "person").foregroundStyle(Palette.yellow) }
                }
                .font(.caption)
            }
        }
        .padding(10)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 11).fill(color).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 11))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(late: late))
        .accessibilityAddTraits(.isButton)
        .help(epic.path)
    }

    private func spoken(late: Bool) -> String {
        let epic = card.epic, progress = card.progress
        var parts = [epic.name, epic.status]
        if !epic.context.isEmpty { parts.append("in \(epic.context)") }
        if let target = epic.target { parts.append("target \(target)\(late ? ", passed" : "")") }
        if progress.total > 0 { parts.append("\(progress.done) of \(progress.total) done") }
        if progress.blocked > 0 { parts.append("\(progress.blocked) blocked") }
        if progress.waiting > 0 { parts.append("\(progress.waiting) waiting") }
        return parts.joined(separator: ", ")
    }
}

// MARK: The epic's panel

/// Above an epic note in the reader (`docs/specs/work-items.md`, 5.5): its
/// summary line, and under it its open tasks as task rows, by the note that
/// holds them. Folded to its first line by a disclosure, remembered for
/// each note for the session.
struct EpicPanel: View {
    var path: String
    var model: WindowModel
    @Environment(VaultStore.self) private var store
    /// The epics whose panel is folded, for the session.
    @MainActor static var folded: Set<String> = []
    @ViewState private var open = true

    var body: some View {
        // Only an epic note works the vault's tasks out.
        if let note = store.index.notes[path], Epic.isEpic(note.parsed.properties), let card = store.work.card(path) {
            let work = store.work
            let tasks = work.epicTasks(path).filter(work.isOpen).map { work.tasks[$0] }
            let notes = Dictionary(grouping: tasks, by: \.path).sorted { $0.key < $1.key }
            VStack(alignment: .leading, spacing: 8) {
                DisclosureGroup(isExpanded: Binding(get: { open }, set: { now in
                    withMotion(.snappy) { open = now }
                    if now { Self.folded.remove(path) } else { Self.folded.insert(path) }
                })) {
                    // The panel is an inset over the reader: past [listHeight] its rows
                    // scroll, so an epic with many tasks leaves the note room on screen.
                    ViewThatFits(in: .vertical) {
                        list(notes, empty: tasks.isEmpty)
                        ScrollView { list(notes, empty: tasks.isEmpty) }
                    }
                    .frame(maxHeight: Self.listHeight)
                    .padding(.top, 6)
                } label: {
                    Label(card.summary, systemImage: "flag.2.crossed").font(.callout.weight(.semibold)).foregroundStyle(Palette.purple)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.purple.opacity(0.06))
            .onAppear { open = !Self.folded.contains(path) }
            .onChange(of: path) { _, now in open = !Self.folded.contains(now) }
        }
    }

    /// The most height the open tasks take before they scroll.
    static let listHeight: CGFloat = 240

    private func list(_ notes: [(key: String, value: [VaultTask])], empty: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if empty { Text("No open tasks.").subdued() }
            ForEach(notes, id: \.key) { note, tasks in
                Text(Vault.title(of: note)).font(.caption.weight(.semibold)).foregroundStyle(Palette.aqua)
                ForEach(tasks) { task in
                    TaskRow(task: task, showsEpic: false, openTask: openTask) { openTask(task) }
                        .contextMenu { TaskRowMenu(task: task, model: model) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openTask(_ task: VaultTask) { model.open(task.path, line: task.task.line, store: store) }
}
