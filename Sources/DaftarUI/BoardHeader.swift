import DaftarCore
import SwiftUI

/// The bar over the board: how many tasks are open, the grouping, the note
/// filter, what else is shown, and the words to filter by. It stands in
/// the widest of three shapes that fits the window, so a narrow window
/// folds its controls into menus and never cuts one off.
struct BoardHeader: View {
    /// The open tasks the filters let through.
    var count: Int
    /// The notes that hold tasks, for the filter.
    var files: BoardView.FileMenu
    @Binding var grouping: TaskBoard.Grouping
    @Binding var file: String?
    @Binding var query: String
    @Binding var allClosed: Bool
    @Binding var checklists: Bool
    /// The filter field has the keys: ⌘F puts them there.
    var filterFocus: FocusState<Bool>.Binding
    /// Escape in the filter field, after it emptied it: the keys go back to the board.
    var onEscape: () -> Void = {}
    @Environment(VaultStore.self) private var store

    /// How the controls stand, the widest first.
    enum Fit: CaseIterable {
        /// Every control by itself, with its words.
        case full
        /// The grouping as a menu and the switches as icons.
        case compact
        /// The grouping, the filter, and one menu of everything else.
        case menu
    }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                ForEach(Fit.allCases, id: \.self) { row($0) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ shape: Fit) -> some View {
        HStack(spacing: 10) {
            Text(Self.counted(count)).font(.callout.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                .fixedSize(horizontal: shape != .menu, vertical: false)
            Spacer(minLength: 0)
            switch shape {
            case .full:
                groupPicker.pickerStyle(.segmented).fixedSize().labelsHidden()
                noteMenu
                if offersChecklists { checklistsToggle.labelStyle(.titleAndIcon) }
                if offersAllClosed { allClosedToggle.labelStyle(.titleAndIcon) }
                filter
            case .compact:
                groupMenu
                noteMenu
                if offersChecklists { checklistsToggle.labelStyle(.iconOnly) }
                if offersAllClosed { allClosedToggle.labelStyle(.iconOnly) }
                filter
            case .menu:
                groupMenu
                filter
                options
            }
        }
    }

    static func counted(_ count: Int) -> String { "\(count) open \(count == 1 ? "task" : "tasks")" }

    // MARK: Grouping

    private static func name(_ grouping: TaskBoard.Grouping) -> (title: String, symbol: String) {
        switch grouping {
        case .status: ("Status", "circle.dashed")
        case .day: ("Day", "calendar")
        case .file: ("File", "doc.text")
        case .project: ("Project", "number")
        }
    }

    private var groupPicker: some View {
        Picker("Group by", selection: $grouping) {
            ForEach(TaskBoard.Grouping.allCases, id: \.self) { Label(Self.name($0).title, systemImage: Self.name($0).symbol).tag($0) }
        }
    }

    /// The grouping as a menu that says the one in use.
    private var groupMenu: some View {
        Menu {
            groupPicker.pickerStyle(.inline).labelsHidden()
        } label: {
            Label(Self.name(grouping).title, systemImage: Self.name(grouping).symbol).labelStyle(.titleAndIcon)
        }
        .fixedSize()
        .boardGlass(.regular.interactive(), in: .capsule)
        .help("Group by")
        .accessibilityLabel("Group by")
        .accessibilityValue(Self.name(grouping).title)
    }

    // MARK: Notes

    /// The notes whose boxes are checklist items are offered while those are shown, or one of them is chosen.
    private var others: [BoardView.FileMenu.Row] { checklists || files.other.contains { $0.path == file } ? files.other : [] }

    @ViewBuilder private var noteRows: some View {
        Button("All Notes") { file = nil }
        Divider()
        ForEach(files.primary) { note($0) }
        if !others.isEmpty {
            Menu("Other Notes") { ForEach(others) { note($0) } }
        }
    }

    private func note(_ row: BoardView.FileMenu.Row) -> some View {
        Toggle(isOn: Binding { file == row.path } set: { file = $0 ? row.path : nil }) { Text(row.title) }
            .badge(row.open)
    }

    /// The note filter, with a cross that clears a chosen note in one click.
    private var noteMenu: some View {
        HStack(spacing: 2) {
            Menu {
                noteRows
            } label: {
                Label(file.map(Vault.title(of:)) ?? "All Notes", systemImage: "line.3.horizontal.decrease.circle").labelStyle(.titleAndIcon)
            }
            .fixedSize()
            .accessibilityLabel("Notes")
            .accessibilityValue(file.map(Vault.title(of:)) ?? "All Notes")
            if file != nil {
                Button { file = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).padding(.trailing, 7).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show all notes")
                .accessibilityLabel("Show All Notes")
            }
        }
        .boardGlass(.regular.interactive(), in: .capsule)
    }

    // MARK: What else is shown

    private var offersChecklists: Bool { !store.settings.taskFolders.isEmpty && file == nil }
    private var offersAllClosed: Bool { grouping == .status }

    private var checklistsToggle: some View {
        Toggle(isOn: $checklists) { Label("Checklists", systemImage: "list.bullet.indent") }
            .toggleStyle(.button)
            .help("Show the boxes with no date in notes outside \(store.settings.taskFolders.joined(separator: ", ")) too")
    }

    private var allClosedToggle: some View {
        Toggle(isOn: $allClosed) { Label("All closed", systemImage: "archivebox") }
            .toggleStyle(.button)
            .help("Show every done and cancelled task, not only the last two weeks'")
    }

    /// Everything but the grouping and the filter, for a window too narrow for them.
    private var options: some View {
        Menu {
            Menu("Notes") { noteRows }
            if offersChecklists { Toggle("Checklists", systemImage: "list.bullet.indent", isOn: $checklists) }
            if offersAllClosed { Toggle("All Closed", systemImage: "archivebox", isOn: $allClosed) }
        } label: {
            // Filled while a note is chosen: the menu is then hiding a filter.
            Image(systemName: file == nil ? "ellipsis.circle" : "ellipsis.circle.fill")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .boardGlass(.regular.interactive(), in: .capsule)
        .help("View options")
        .accessibilityLabel("View options")
    }

    // MARK: Words

    private var filter: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Filter", text: $query).textFieldStyle(.plain).frame(minWidth: 110, idealWidth: 150, maxWidth: 220)
                .accessibilityLabel("Filter tasks")
                .focused(filterFocus)
                .onExitCommand {
                    query = ""
                    onEscape()
                }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help("Clear the filter")
                    .accessibilityLabel("Clear the filter")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .boardGlass(.regular, in: .capsule)
    }
}
