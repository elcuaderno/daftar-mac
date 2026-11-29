import DaftarCore
import SwiftUI

/// The bar over the board: how many tasks are open, the grouping, the note
/// filter, what else is shown, and the words to filter by.
struct BoardHeader: View {
    /// The open tasks the filters let through.
    var count: Int
    /// The notes that hold tasks, for the filter.
    var files: [String]
    @Binding var grouping: TaskBoard.Grouping
    @Binding var file: String?
    @Binding var query: String
    @Binding var allClosed: Bool
    @Binding var checklists: Bool
    @Environment(VaultStore.self) private var store

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.split.3x1.fill")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(LinearGradient(colors: [Palette.purple, Palette.accent], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Board").font(.headline)
                    Text("\(count) open \(count == 1 ? "task" : "tasks")").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Group by", selection: $grouping) {
                    Label("Status", systemImage: "circle.dashed").tag(TaskBoard.Grouping.status)
                    Label("Day", systemImage: "calendar").tag(TaskBoard.Grouping.day)
                    Label("File", systemImage: "doc.text").tag(TaskBoard.Grouping.file)
                    Label("Project", systemImage: "number").tag(TaskBoard.Grouping.project)
                }
                .pickerStyle(.segmented).fixedSize().labelsHidden()
                Menu {
                    Button("All Notes") { file = nil }
                    Divider()
                    ForEach(files, id: \.self) { path in
                        Button(Vault.title(of: path)) { file = path }
                    }
                } label: {
                    Label(file.map(Vault.title(of:)) ?? "All Notes", systemImage: "line.3.horizontal.decrease.circle")
                }
                .fixedSize()
                .boardGlass(.regular.interactive(), in: .capsule)
                if !store.settings.taskFolders.isEmpty, file == nil {
                    Toggle(isOn: $checklists) { Label("Checklists", systemImage: "list.bullet.indent") }
                        .toggleStyle(.button)
                        .help("Show the boxes with no date in notes outside \(store.settings.taskFolders.joined(separator: ", ")) too")
                }
                if grouping == .status {
                    Toggle(isOn: $allClosed) { Label("All closed", systemImage: "archivebox") }
                        .toggleStyle(.button)
                        .help("Show every done and cancelled task, not only the last two weeks'")
                }
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Filter", text: $query).textFieldStyle(.plain).frame(width: 150)
                        .accessibilityLabel("Filter tasks")
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .boardGlass(.regular, in: .capsule)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        // The controls ask for more than a narrow window has: they are cut,
        // and the window's minimum size does not grow, which AppKit refuses
        // in the middle of a layout.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}
