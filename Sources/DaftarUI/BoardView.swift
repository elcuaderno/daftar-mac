import DaftarCore
import SwiftUI

/// ⌘2: the vault's tasks on a board. Columns by status, by day or by file;
/// a card dragged to another status or day column changes its line in the
/// note, as the Tasks plugin would write it.
struct BoardView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    @ViewState private var grouping = TaskBoard.Grouping.status
    @ViewState private var file: String?
    @ViewState private var query = ""
    @ViewState private var allClosed = false
    /// The boxes with no date in notes outside `tasks.folders`: left out until asked for.
    @ViewState private var checklists = false
    @ViewState private var target: String?
    /// The filtered tasks and the notes that hold tasks, kept until the
    /// vault or a filter changes: a drag over a column or a change of the
    /// grouping draws the board again and must not walk every task again.
    @ViewState private var shownMemo = Memo<ShownKey, [VaultTask]>()
    @ViewState private var filesMemo = Memo<Int, [String]>()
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

    private struct ColumnsKey: Equatable {
        var shown: ShownKey
        var grouping: TaskBoard.Grouping
        var allClosed: Bool
        var today: Day
        var statuses: TaskStatuses
    }

    var body: some View {
        let tasks = shown
        let statuses = store.index.statuses
        let today = Day.today()
        let key = ColumnsKey(shown: shownKey, grouping: grouping, allClosed: allClosed, today: today, statuses: statuses)
        let (columns, open) = columnsMemo.value(for: key) {
            (TaskBoard.columns(tasks, by: grouping, today: today, closedWithin: allClosed ? nil : 14, statuses: statuses), tasks.filter { $0.task.isOpen(in: statuses) }.count)
        }
        VStack(spacing: 0) {
            BoardHeader(count: open, files: files, grouping: $grouping, file: $file, query: $query, allClosed: $allClosed, checklists: $checklists)
            if columns.allSatisfy(\.tasks.isEmpty) {
                ContentUnavailableView {
                    Label(query.isEmpty ? "No tasks" : "No task matches “\(query)”", systemImage: "checklist")
                } description: {
                    Text("A task is a line like `- [ ] Call Sara 📅 2026-11-02` in any note.")
                }
            } else {
                BoardScroll(.horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(columns) { BoardColumnView(column: $0, tasks: tasks, grouping: grouping, model: model, target: $target) }
                    }
                    .padding(16)
                }
            }
        }
        .background(Palette.background)
    }

    // MARK: Data

    /// The tasks the filters let through.
    private var shown: [VaultTask] {
        let key = shownKey
        return shownMemo.value(for: key) {
            Self.shown(store.index.tasks, excluded: store.excluded, file: file, query: query, folders: key.folders)
        }
    }

    /// A note chosen in the filter shows all its boxes: the person asked for that note.
    private var shownKey: ShownKey {
        ShownKey(revision: store.revision, file: file, query: query, folders: checklists || file != nil ? [] : store.settings.taskFolders)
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
    private var files: [String] {
        filesMemo.value(for: store.revision) { Self.files(store.index.tasks.map(\.path)) }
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
