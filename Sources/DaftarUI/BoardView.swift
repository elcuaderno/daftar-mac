import DaftarCore
import SwiftUI

/// ⌘2: the vault's tasks on a board. Columns by status, by day or by file;
/// a card dragged to another status or day column changes its line in the
/// note, as the Tasks plugin would write it.
struct BoardView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    /// The column a drag is over.
    @ViewState private var target: String?
    /// The column a drag is over that takes no drop: it says why.
    @ViewState private var refused: String?
    /// The card that has the keys, by its task's id.
    @FocusState private var focusedCard: String?
    /// The card the keys go to next: its column scrolls to it first, since
    /// a card a lazy column has not built yet cannot take the keys.
    @ViewState private var goal: String?
    /// The card that had the keys last, for Escape in the filter field.
    @ViewState private var lastCard: String?
    /// A card moved by ⇧← or ⇧→: it takes the keys again in its new column once the note is read again.
    @ViewState private var moving: String?
    @FocusState private var filterFocused: Bool
    /// The filtered tasks and the notes that hold tasks, kept until the
    /// vault or a filter changes: a drag over a column or a change of the
    /// grouping draws the board again and must not walk every task again.
    @ViewState private var shownMemo = Memo<ShownKey, [VaultTask]>()
    @ViewState private var filesMemo = Memo<FilesKey, FileMenu>()
    /// The columns and the count of open tasks, kept until the tasks, a
    /// filter, the grouping or the day change: a card dragged over a
    /// column draws the board again, and the columns of 53,000 tasks took
    /// 100 to 370 ms to make.
    @ViewState private var columnsMemo = Memo<ColumnsKey, (columns: [TaskBoard.Column], open: Int)>()

    private struct ShownKey: Equatable {
        var revision: Int
        var file: String?
        var query: String
        /// The task folders the checklist items are told by; none when they are shown.
        var folders: [String] = []
    }

    private struct FilesKey: Equatable {
        var revision: Int
        var folders: [String]
        var statuses: TaskStatuses
    }

    private struct ColumnsKey: Equatable {
        var shown: ShownKey
        var grouping: TaskBoard.Grouping
        var allClosed: Bool
        var today: Day
        var statuses: TaskStatuses
    }

    var body: some View {
        // How the board is grouped and filtered is the model's (`BoardState`):
        // this view goes each time a card's note is opened.
        let board = model.board
        let files = files
        let file = Self.file(board.file, among: files.paths)
        // A note chosen in the filter shows all its boxes: the person asked for that note.
        let shownKey = ShownKey(revision: store.revision, file: file, query: board.query, folders: board.checklists || file != nil ? [] : store.settings.taskFolders)
        let tasks = shownMemo.value(for: shownKey) {
            Self.shown(store.index.tasks, excluded: store.excluded, file: file, query: board.query, folders: shownKey.folders)
        }
        let statuses = store.index.statuses
        let today = Day.today()
        let key = ColumnsKey(shown: shownKey, grouping: board.grouping, allClosed: board.allClosed, today: today, statuses: statuses)
        let (columns, open) = columnsMemo.value(for: key) {
            (TaskBoard.columns(tasks, by: board.grouping, today: today, closedWithin: board.allClosed ? nil : 14, statuses: statuses), tasks.filter { $0.task.isOpen(in: statuses) }.count)
        }
        VStack(spacing: 0) {
            BoardHeader(count: open, files: files, grouping: $model.board.grouping, file: Binding { file } set: { model.board.file = $0 },
                query: $model.board.query, allClosed: $model.board.allClosed, checklists: $model.board.checklists, filterFocus: $filterFocused) {
                // Back to the card that had the keys, or the first one when it is gone.
                let shown = TaskBoard.visible(columns)
                reach(shown.contains { $0.tasks.contains { $0.id == lastCard } } ? lastCard : TaskBoard.step(from: nil, .down, in: shown))
            }
            if columns.allSatisfy(\.tasks.isEmpty) {
                empty(file: file, hidesChecklists: !shownKey.folders.isEmpty)
            } else {
                // An empty column that takes no drop is not drawn: by day that is often Overdue, Slipped and Later.
                lanes(TaskBoard.visible(columns), tasks: tasks)
            }
        }
        .background(Palette.background)
        .onAppear { model.followBoard(of: store) }
        .onChange(of: store.root) { model.followBoard(of: store) }
        .onChange(of: model.board.kept) { model.keepBoard(of: store) }
        .onChange(of: model.boardFind) { filterFocused = true }
        .onChange(of: focusedCard) { if let focusedCard { lastCard = focusedCard } }
        .onChange(of: store.revision) {
            guard let moving else { return }
            self.moving = nil
            reach(moving)
        }
    }

    /// The columns side by side, sharing the window, scrolled sideways to the card the keys go to.
    private func lanes(_ columns: [TaskBoard.Column], tasks: [VaultTask]) -> some View {
        GeometryReader { room in
            let width = Self.columnWidth(in: room.size.width, columns: columns.count)
            ScrollViewReader { scroll in
                BoardScroll(.horizontal) {
                    HStack(alignment: .top, spacing: Self.gap) {
                        ForEach(columns) { column in lane(column, columns: columns, tasks: tasks, width: width) }
                    }
                    .padding(Self.margin)
                }
                .onChange(of: goal) {
                    if let goal, let column = columns.first(where: { $0.tasks.contains { $0.id == goal } }) { scroll.scrollTo(column.id) }
                }
            }
        }
    }

    private func lane(_ column: TaskBoard.Column, columns: [TaskBoard.Column], tasks: [VaultTask], width: CGFloat) -> BoardColumnView {
        BoardColumnView(column: column, tasks: tasks, columns: columns, width: width, model: model, target: $target, refused: $refused, focus: $focusedCard, goal: goal) {
            key($0, on: $1, in: column, columns: columns)
        }
    }

    // MARK: Keys

    /// A key pressed on [task], a card of [column]: the arrows (and h, j,
    /// k, l) go from card to card, ⇧← and ⇧→ move it to the next column
    /// that takes it, as a drop does.
    private func key(_ press: KeyPress, on task: VaultTask, in column: TaskBoard.Column, columns: [TaskBoard.Column]) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]), let direction = Self.direction(of: press) else { return .ignored }
        if press.modifiers.contains(.shift) {
            guard let next = TaskBoard.neighbourDrop(of: column.id, direction, in: columns) else { return .ignored }
            // Only a move that writes now follows its card: one that asks the reason first may be
            // given up, and the next change of the vault would take the keys from where they are.
            if !BoardMoves.asksReason(task, next.drop, statuses: store.index.statuses) { moving = task.id }
            BoardMoves.move(task, to: next.drop, model: model, store: store)
            return .handled
        }
        if let next = TaskBoard.step(from: task.id, direction, in: columns), next != task.id { reach(next) }
        return .handled
    }

    /// The way an arrow key, or one of the reading keys h, j, k and l, goes.
    static func direction(of press: KeyPress) -> TaskBoard.Direction? {
        switch press.key {
        case .upArrow: return .up
        case .downArrow: return .down
        case .leftArrow: return .left
        case .rightArrow: return .right
        default: break
        }
        switch press.characters.lowercased() {
        case "k": return .up
        case "j": return .down
        case "h": return .left
        case "l": return .right
        default: return nil
        }
    }

    /// Gives the card [id] the keys: its column scrolls to it, and the card
    /// is focused a turn later, once the column has built it.
    private func reach(_ id: String?) {
        guard let id else { return }
        goal = id
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                focusedCard = id
                goal = nil
            }
        }
    }

    // MARK: Layout

    static let gap: CGFloat = 14
    static let margin: CGFloat = 16
    static let columnWidths: ClosedRange<CGFloat> = 260...360

    /// How wide a column is when [columns] of them stand in [width]: they
    /// share the window, no narrower than a card reads well at and no wider
    /// than a line of it is easy to follow. More columns than fit scroll.
    static func columnWidth(in width: CGFloat, columns: Int) -> CGFloat {
        guard columns > 0 else { return columnWidths.lowerBound }
        let each = (width - 2 * margin - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return min(max(each.rounded(.down), columnWidths.lowerBound), columnWidths.upperBound)
    }

    // MARK: Nothing to show

    /// What the board says when it has no card, and the one thing that would bring cards back.
    struct EmptyMessage: Equatable {
        enum Action: Equatable { case allNotes, checklists }

        var title: String
        var detail: String
        var action: Action?
    }

    /// Why the board is empty: the words typed match nothing, the chosen
    /// note ([file], its title) has nothing open, only checklist items are
    /// left and they are hidden, or every task is closed; the first-run
    /// text only for a vault with no task at all ([vaultHasTasks]).
    static func emptyMessage(query: String, file: String?, checklistsHidden: Bool, vaultHasTasks: Bool) -> EmptyMessage {
        let query = query.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            if checklistsHidden, file == nil {
                return EmptyMessage(title: "No task matches “\(query)”", detail: "Checklist items do: the boxes with no date in notes outside the task folders.", action: .checklists)
            }
            return EmptyMessage(title: "No task matches “\(query)”", detail: file.map { "In \($0). Clear the filter, or look in all notes." } ?? "Clear the filter to see every task.",
                action: file == nil ? nil : .allNotes)
        }
        if let file { return EmptyMessage(title: "No open tasks in \(file)", detail: "The board is showing this note only.", action: .allNotes) }
        if checklistsHidden {
            return EmptyMessage(title: "No dated tasks", detail: "The boxes with no date in notes outside the task folders are checklists, and are not shown.", action: .checklists)
        }
        if vaultHasTasks { return EmptyMessage(title: "Nothing open", detail: "Every task is done or cancelled.") }
        return EmptyMessage(title: "No tasks", detail: "A task is a line like `- [ ] Call Sara 📅 2026-11-02` in any note.")
    }

    @ViewBuilder private func empty(file: String?, hidesChecklists: Bool) -> some View {
        let board = model.board
        // Asked only of an empty board: whether the checklist items, shown, would fill it.
        let checklists = hidesChecklists && !Self.shown(store.index.tasks, excluded: store.excluded, file: nil, query: board.query).isEmpty
        let message = Self.emptyMessage(query: board.query, file: file.map(Vault.title(of:)), checklistsHidden: checklists, vaultHasTasks: !store.index.tasks.isEmpty)
        ContentUnavailableView {
            Label(message.title, systemImage: "checklist")
        } description: {
            Text(LocalizedStringKey(message.detail))
        } actions: {
            switch message.action {
            case .allNotes: Button("Show All Notes") { model.board.file = nil }
            case .checklists: Button("Show Checklists") { model.board.checklists = true }
            case nil: EmptyView()
            }
        }
    }

    // MARK: Data

    /// The note the board is filtered to: [kept] while it is among [files],
    /// the notes that hold tasks. A kept note that went, or holds no box any
    /// more, filters nothing, and the kept state is left as it is.
    static func file(_ kept: String?, among files: [String]) -> String? {
        kept.flatMap { files.contains($0) ? $0 : nil }
    }

    /// [tasks] without the hidden notes', of [file] when one is chosen, with [query] in their words,
    /// and without the checklist items of notes outside [folders] (`TaskLists.isChecklist`).
    static func shown(_ tasks: [VaultTask], excluded: ExcludedFiles, file: String?, query: String, folders: [String] = []) -> [VaultTask] {
        let needle = Slugs.fold(query.trimmingCharacters(in: .whitespaces))
        // A note is hidden or not once, not once for each of its tasks.
        var hidden: [String: Bool] = [:]
        return tasks.filter { task in
            if let file, task.path != file { return false }
            let out = hidden[task.path] ?? excluded.contains(task.path)
            hidden[task.path] = out
            if out { return false }
            if !folders.isEmpty, TaskLists.isChecklist(task, folders: folders) { return false }
            return needle.isEmpty || Slugs.fold(task.task.text + " " + (task.task.reason ?? "") + " " + task.task.section + " " + task.path).contains(needle)
        }
    }

    /// The notes that hold tasks, for the filter.
    private var files: FileMenu {
        let statuses = store.index.statuses, folders = store.settings.taskFolders
        return filesMemo.value(for: FilesKey(revision: store.revision, folders: folders, statuses: statuses)) {
            Self.fileMenu(store.index.tasks, folders: folders, excluded: store.excluded, statuses: statuses)
        }
    }

    /// The notes of the note filter: the ones whose tasks the board shows
    /// first, each with how many of its tasks are open, and the notes that
    /// hold only checklist items apart, for when Checklists is on.
    struct FileMenu: Equatable {
        struct Row: Equatable, Identifiable {
            var path: String
            var title: String
            /// The open tasks of the note.
            var open: Int
            var id: String { path }
        }

        var primary: [Row] = []
        var other: [Row] = []

        /// Every note that can be chosen.
        var paths: [String] { (primary + other).map(\.path) }
    }

    /// The note filter's rows from [tasks]: a note with a task that is no
    /// checklist item by [folders] (`TaskLists.isChecklist`) is `primary`,
    /// one with only checklist items is `other`; with no folders set every
    /// note is primary. Each by its title, and no hidden note.
    static func fileMenu(_ tasks: [VaultTask], folders: [String], excluded: ExcludedFiles? = nil, statuses: TaskStatuses = .current) -> FileMenu {
        var found: [String: (open: Int, real: Bool)] = [:]
        for task in tasks {
            var note = found[task.path] ?? (0, false)
            if task.task.isOpen(in: statuses) { note.open += 1 }
            if !note.real, folders.isEmpty || !TaskLists.isChecklist(task, folders: folders) { note.real = true }
            found[task.path] = note
        }
        var menu = FileMenu()
        // The titles are worked out before the sort, not in it.
        let rows = found.filter { excluded?.contains($0.key) != true }.map { (row: FileMenu.Row(path: $0.key, title: Vault.title(of: $0.key), open: $0.value.open), real: $0.value.real) }
            .sorted { a, b in
                let order = a.row.title.localizedStandardCompare(b.row.title)
                return order == .orderedSame ? a.row.path < b.row.path : order == .orderedAscending
            }
        for row in rows {
            if row.real { menu.primary.append(row.row) } else { menu.other.append(row.row) }
        }
        return menu
    }

    /// [paths] once each, by their titles: the titles are worked out before the sort, not in it.
    static func files(_ paths: [String]) -> [String] {
        Set(paths).map { (title: Vault.title(of: $0), path: $0) }
            .sorted { a, b in
                let order = a.title.localizedStandardCompare(b.title)
                return order == .orderedSame ? a.path < b.path : order == .orderedAscending
            }
            .map(\.path)
    }
}

extension BoardState {
    /// Where the board's state of the vault at [root] is kept: `board-<hash>.json`
    /// in the app's state folder, by the hash the vault's tabs and reading places have.
    static func file(of root: URL, in directory: URL) -> URL { directory.appending(path: "board-\(VaultTabs.hash(of: root)).json") }
}

extension WindowModel {
    /// The board's state is the open vault's: read from its file when the
    /// model's is another vault's, or none's. The words typed in the filter
    /// are not a vault's and go with it.
    func followBoard(of store: VaultStore) {
        guard boardRoot != store.root else { return }
        boardRoot = store.root
        let read = store.root.map { BoardState.read(from: BoardState.file(of: $0, in: store.settings.stateDirectory)) } ?? BoardState()
        boardKept = read
        board = read
    }

    /// Writes the board's state when it is not what its file holds.
    func keepBoard(of store: VaultStore) {
        guard let root = store.root, root == boardRoot, board.kept != boardKept else { return }
        boardKept = board.kept
        board.write(to: BoardState.file(of: root, in: store.settings.stateDirectory))
    }
}

/// True where the board is drawn for a picture or measured by a test: an
/// off-screen snapshot leaves glass and scroll views white, so the board
/// stands in plain stacks on panel fills there. Only tests set it; the
/// cards, the headers and the spacing are the same views either way.
struct BoardPlainKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var boardPlain: Bool {
        get { self[BoardPlainKey.self] }
        set { self[BoardPlainKey.self] = newValue }
    }
}

/// The board's scroll view, or its content alone in a picture.
struct BoardScroll<Content: View>: View {
    /// How many cards of a column a picture draws: it cannot scroll to the rest.
    static var plainCards: Int { 12 }

    var axes: Axis.Set
    @ViewBuilder var content: Content
    @Environment(\.boardPlain) private var plain

    init(_ axes: Axis.Set, @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.content = content()
    }

    var body: some View {
        if plain {
            // As a scroll view, it takes the room it is given, whatever its content asks for.
            Color.clear.overlay(alignment: .topLeading) { content }.clipped()
        } else {
            ScrollView(axes) { content }
        }
    }
}

/// Glass, or the panel's fill in a picture.
private struct BoardGlass<S: Shape>: ViewModifier {
    var glass: Glass
    var shape: S
    @Environment(\.boardPlain) private var plain

    func body(content: Content) -> some View {
        if plain {
            content.background(Palette.panel, in: shape)
        } else {
            content.glassEffect(glass, in: shape)
        }
    }
}

extension View {
    func boardGlass<S: Shape>(_ glass: Glass, in shape: S) -> some View { modifier(BoardGlass(glass: glass, shape: shape)) }
}
