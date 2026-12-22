import AppKit
import DaftarCore
import SwiftUI

/// What a sidebar row stands for.
enum SidebarItem: Hashable {
    /// A place of Now or Work (`docs/specs/redesign.md`, section 3).
    case place(Place)
    /// A view of Tasks, a child row under it.
    case view(TaskView)
    case file(String)
    /// A bookmark: the same file as its row in the tree, a row of its own.
    case bookmark(String)
    /// A tag in the tag list; choosing it lists its notes.
    case tag(String)
}

/// The sidebar, as a Mac app has one: Today at the top, then the vault's
/// folders. Typing in the search field above it lists the hits instead.
struct SidebarView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    /// The window this sidebar is in: Search in Vault focuses its field, not the key window's.
    @ViewState private var host = HostWindow()

    var body: some View {
        // A stack, not a `Group`: a group hands the inset to each list, and the search
        // field was then made again, without the keys, at the first letter typed.
        ZStack {
            if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                FilesList(model: model)
            } else {
                SearchResults(model: model)
            }
        }
        // A bar, not an inset: the list fades under a bar (macOS 26's scroll edge effect), and
        // under an inset its rows were drawn whole, above the field and behind the window's buttons.
        .safeAreaBar(edge: .top, spacing: 0) {
            SidebarSearchField(text: $model.query, prompt: "Search \(store.name)", model: model)
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .background(HostWindowFinder(host: host))
        .onChange(of: model.searchRequests) {
            // The field may not be in the window yet (a sidebar just shown, a window just made): asked again for a second.
            Task {
                for _ in 0..<20 where !SearchField.focus(in: host.window) { try? await Task.sleep(for: .milliseconds(50)) }
            }
        }
    }
}

/// The window a view is in, kept weakly, in a class so that finding it is not a change of the view's state.
@MainActor final class HostWindow {
    weak var window: NSWindow?
}

/// An empty view that tells [host] the window it is put in.
private struct HostWindowFinder: NSViewRepresentable {
    let host: HostWindow

    final class Finder: NSView {
        var host: HostWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            host?.window = window
        }
    }

    func makeNSView(context: Context) -> Finder {
        let view = Finder()
        view.host = host
        return view
    }

    func updateNSView(_ view: Finder, context: Context) {
        view.host = host
        if view.window != nil { host.window = view.window }
    }
}

struct FilesList: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    /// The folder a dragged file is over.
    @ViewState private var dropTarget: String?
    /// The row picked last in this list: its note is on screen already, so the list does not scroll to it.
    @ViewState private var picked = PickedRow()
    var body: some View {
        // The list reads `store.sidebar` only: a save that changes nothing it shows does not draw it again.
        let facts = store.sidebar
        // Which folders and sections are open is the vault's kept state, not the view's:
        // a search takes this list away, and the tree comes back as it was left.
        let book = store.treeBook
        let today = Day.today()
        let counts = facts.places(for: model.focus, store: store)
        let rows = store.settings.sidebarRows
        ScrollViewReader { proxy in
            List(selection: selection) {
                SidebarPlaces(model: model, counts: counts)
                let bookmarks = store.bookmarks.entries.filter { $0.folder || facts.files.contains($0.path) }
                if !bookmarks.isEmpty, !rows.hides(.bookmarks) {
                    Section("Bookmarks") {
                        ForEach(bookmarks, id: \.path) { entry in
                            Label {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(entry.title ?? (Vault.isNote(entry.path) ? Vault.title(of: entry.path) : String(entry.path.split(separator: "/").last ?? "")))
                                        .lineLimit(1)
                                    if let group = entry.group {
                                        Text(group).font(.caption2).foregroundStyle(Palette.yellow.opacity(0.8))
                                    }
                                }
                            } icon: {
                                if entry.folder, let logo = store.logo(of: entry.path) {
                                    IconicImage(icon: nil, fallback: "folder.fill", fallbackColor: Palette.accent, logo: logo)
                                } else {
                                    Image(systemName: entry.folder ? "folder.fill" : "star.fill")
                                        .foregroundStyle(entry.folder ? Palette.accent : Palette.yellow)
                                        .frame(width: IconicImage.slot, height: IconicImage.slot)
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityValue(entry.folder ? "Bookmarked folder" : "Bookmark")
                            // A bookmarked folder opens its folder note.
                            .tag(SidebarItem.bookmark(entry.folder ? entry.path + "/" + (entry.path.split(separator: "/").last.map(String.init) ?? "") + ".md" : entry.path))
                            .contextMenu {
                                Button("Remove Bookmark") { store.toggleBookmark(entry.path) }
                            }
                        }
                    }
                }
                // One row for the notes changed since they were read (section 3.6): its page lists them.
                if !rows.hides(.updates) {
                    Section {
                        Label {
                            Text("Updates")
                        } icon: {
                            Image(systemName: SidebarPlaces.symbol(.updates)).foregroundStyle(Palette.aqua)
                                .frame(width: IconicImage.slot, height: IconicImage.slot)
                        }
                        .badge(facts.updated.count)
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(facts.updated.isEmpty ? "" : Spoken.count(facts.updated.count, "note") + " changed since you read them")
                        .help("The notes changed since you last read them")
                        .tag(SidebarItem.place(.updates))
                        .contextMenu {
                            Button("Mark All as Read") { for entry in facts.updated { store.places.markRead(entry.path) } }
                                .disabled(facts.updated.isEmpty)
                            Button("Hide from Sidebar") {
                                store.settings.sidebarHidden = rows.hiding(.updates, true)
                                announce("Updates hidden from the sidebar")
                            }
                        }
                    }
                }
                if !rows.hides(.files) {
                    Section {
                        // The focus narrows the tree to its area's notes (section 6.2), until Show All Files.
                        let narrowed = model.focus != nil && !(model.tabs?.showsAllFiles ?? false)
                        if model.focus != nil {
                            Toggle("Show All Files", isOn: Binding { !narrowed } set: { model.tabs?.showsAllFiles = $0 })
                                .toggleStyle(.checkbox).font(.caption).foregroundStyle(.secondary)
                        }
                        TreeRows(nodes: narrowed ? model.focus.map { facts.tree(within: $0, store: store) } ?? facts.tree : facts.tree,
                                 model: model, dropTarget: $dropTarget, drop: drop)
                        if facts.noNotes {
                            EmptyStateView(state: EmptyStates.noNotes(store.name).writable(!store.readOnly), compact: true) {
                                model.run($0, store: store)
                            }
                            .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(store.name)
                    }
                }
                let tags = facts.tagTree
                if !tags.isEmpty, !rows.hides(.tags) {
                    Section(isExpanded: Binding { book.expansion.tagsOpen(folded: store.settings.tagsFolded) } set: { book.tags = $0 }) {
                        OutlineGroup(tags, children: \.children) { node in
                            let color = Palette.named(NSPalette.tagColor(node.tag))
                            HStack(spacing: 6) {
                                Image(systemName: "number").font(.caption.weight(.bold)).foregroundStyle(color)
                                    .frame(width: IconicImage.slot, height: IconicImage.slot)
                                Text(node.name).foregroundStyle(color).lineLimit(1)
                                Spacer()
                                Text("\(node.count)").font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(color)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(color.opacity(0.15), in: Capsule())
                            }
                            // The colour is the tag's own; the words are what it says.
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("#" + node.tag)
                            .accessibilityValue(Spoken.count(node.count, "note"))
                            .tag(SidebarItem.tag(node.tag))
                            .contextMenu {
                                Button("Rename Tag…") { model.tagRename = TagTarget(tag: node.tag) }
                                Button("Copy Tag") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString("#" + node.tag, forType: .string)
                                }
                            }
                        }
                    } header: {
                        Text("Tags · \(facts.tagCount)")
                    }
                }
            }
            .listStyle(.sidebar)
            // The Delete key sends the note chosen in the list to the Trash (`docs/specs/redesign.md`,
            // 13.6): a single note at once, with Undo; what keeps the question still asks.
            .onDeleteCommand {
                guard model.page == nil, let path = model.path, !store.readOnly else { return }
                model.trash(path, store: store)
            }
            // The sidebar's footer: Settings (section 4.1). A bar, so the list's last rows fade
            // under it: under an inset they were drawn through its label.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .help(CommandTable.mac("app.settings").help)
            }
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            // Past midnight the counts are of yesterday: read again for today when the list is drawn on a new day.
            .task(id: today) { if facts.counts.day != today { facts.recount(store, day: today) } }
            // Apart from the list, so a note opened draws this small view and not the list.
            .background(TreeReveal(model: model, proxy: proxy, picked: picked))
        }
    }

    /// A file or folder dragged onto a folder moves into it, links and all.
    private func drop(_ paths: [String], into node: TreeNode) -> Bool {
        dropTarget = nil
        guard node.isFolder else { return false }
        let files = store.index.files
        let moving = paths.filter { path in
            let parent = path.split(separator: "/").dropLast().joined(separator: "/")
            // Only what is in the vault, and not what moves with its folder.
            let known = files.contains(path) || store.index.emptyFolders.contains(path) || files.contains { $0.hasPrefix(path + "/") }
            return known && parent != node.path && path != node.path && !node.path.hasPrefix(path + "/")
                && !paths.contains { $0 != path && path.hasPrefix($0 + "/") }
        }
        guard !moving.isEmpty else { return false }
        Task {
            for path in moving {
                do {
                    let target = node.path + "/" + String(path.split(separator: "/").last ?? "")
                    _ = try await store.move(path, to: target)
                } catch {
                    store.notice = (error as? VaultMoves.Failure)?.description ?? error.localizedDescription
                }
            }
        }
        return true
    }

    /// Selecting a row opens it; the selection follows the note on screen.
    private var selection: Binding<SidebarItem?> {
        Binding {
            if let page = model.page { return SidebarPlaces.item(of: page) }
            return model.path.map { .file($0) }
        } set: { item in
            // The arrow keys pick a row too: only a click opens or shuts a folder, or the
            // list would fold and unfold under the arrows.
            let type = NSApp.currentEvent?.type
            switch item {
            case .file(let path), .bookmark(let path): picked.path = path != model.path ? path : nil
            default: break
            }
            SidebarChoice.choose(item, clicked: type == .leftMouseDown || type == .leftMouseUp, model: model, store: store)
        }
    }
}

/// The note of the row picked last in the sidebar, in a class so that
/// keeping it is not a change of the view's state.
@MainActor final class PickedRow {
    var path: String?
}

/// What picking a sidebar row does.
@MainActor enum SidebarChoice {
    /// A page, a tag's notes or a note opens. A folder's row carries its
    /// folder note, which opens (and its folder with it, since the tree
    /// follows the note on screen); a folder with no folder note opens or
    /// shuts when it was [clicked].
    static func choose(_ item: SidebarItem?, clicked: Bool, model: WindowModel, store: VaultStore) {
        switch item {
        case .place(let place): SidebarPlaces.open(place, model: model, store: store)
        case .view(let view): model.page = Page(view)
        case .tag(let tag): model.searchTag(tag)
        case .file(let path) where store.index.files.contains(path),
            .bookmark(let path) where store.index.files.contains(path):
            if path != model.path || model.showsPage { model.open(path, store: store) }
            // A click on a folder's name, with its note on screen already, still opens the folder.
            else { store.treeBook.reveal(path) }
        case .file(let path) where clicked && store.folder(path) != nil:
            store.treeBook.toggle(path)
            // New Note goes in the folder chosen last.
            model.selectedFolder = path
        default: break
        }
    }
}

/// A row of the tree by its path, of a type of its own: a bookmark and an
/// updated note are rows of the same path in the same list, and the list
/// scrolls to the one in the tree.
struct TreeRowID: Hashable {
    var path: String
}

extension TreeNode {
    fileprivate var row: TreeRowID { TreeRowID(path: path) }
}

/// The rows of one folder of the tree, and under each open folder its own.
/// What `OutlineGroup` draws, with the open folders kept by the store
/// (`TreeBook`) instead of inside SwiftUI: a folder's rows are made only
/// while it is open.
private struct TreeRows: View {
    var nodes: [TreeNode]
    var model: WindowModel
    @Binding var dropTarget: String?
    var drop: ([String], TreeNode) -> Bool
    @Environment(VaultStore.self) private var store

    var body: some View {
        ForEach(nodes, id: \.row) { node in
            if let children = node.children {
                DisclosureGroup(isExpanded: store.treeBook.binding(node.path)) {
                    TreeRows(nodes: children, model: model, dropTarget: $dropTarget, drop: drop)
                } label: {
                    row(node)
                }
            } else {
                row(node)
            }
        }
    }

    private func row(_ node: TreeNode) -> some View {
        FileRow(node: node, dropTarget: dropTarget == node.path)
            .tag(SidebarItem.file(node.folderNote ?? node.path))
            .contextMenu { FileMenu(path: node.folderNote ?? node.path, folder: node.isFolder ? node.path : nil, model: model) }
            .draggable(node.path)
            .dropDestination(for: String.self) { paths, _ in
                drop(paths, node)
            } isTargeted: { over in
                if over, node.isFolder { dropTarget = node.path } else if dropTarget == node.path { dropTarget = nil }
            }
    }
}

/// Keeps the tree on the note on screen: its folders open, and its row in
/// view. A note opened with Quick Open, a link or Back is otherwise picked
/// in a row nobody sees. Draws nothing.
private struct TreeReveal: View {
    var model: WindowModel
    var proxy: ScrollViewProxy
    var picked: PickedRow
    @Environment(VaultStore.self) private var store

    var body: some View {
        Color.clear
            .onChange(of: model.path, initial: true) { reveal() }
            // Another tab's note of the same path, and a vault that has just been read.
            .onChange(of: ObjectIdentifier(model)) { reveal() }
            .onChange(of: store.loading) { reveal() }
    }

    private func reveal() {
        guard let path = model.path, !store.loading else { return }
        let opened = store.treeBook.reveal(path)
        // A row just clicked is in view where it was clicked: a bookmark's
        // click must not take the list away to the tree.
        let clicked = picked.path == path
        picked.path = nil
        guard !clicked else { return }
        // The rows of a folder just opened are in the list a turn later.
        // A folder note is its folder's row.
        let row = TreeRowID(path: TreeExpansion.row(of: path))
        if opened {
            DispatchQueue.main.async { withMotion { proxy.scrollTo(row) } }
        } else {
            withMotion { proxy.scrollTo(row) }
        }
    }
}

struct FileRow: View {
    var node: TreeNode
    var dropTarget = false
    @Environment(VaultStore.self) private var store

    var body: some View {
        let icon = store.iconic.icon(for: node.path, folder: node.isFolder)
        Label {
            HStack(spacing: 4) {
                Text(node.name).foregroundStyle(Vault.opensInApp(node.path) || node.isFolder ? .primary : .secondary)
                if !node.isFolder, store.sidebar.updatedPaths.contains(node.path) {
                    Circle().fill(Palette.aqua).frame(width: 6, height: 6)
                        .help("Changed since you last read it")
                        .accessibilityHidden(true)
                }
            }
        } icon: {
            if node.isFolder {
                IconicImage(
                    icon: icon, fallback: node.folderNote != nil ? "folder.fill" : "folder", fallbackColor: Palette.accent,
                    logo: node.logo)
            } else if Vault.isNote(node.path) {
                IconicImage(icon: icon, fallback: "doc.text", fallbackColor: Palette.muted)
            } else {
                IconicImage(icon: icon, fallback: attachmentSymbol, fallbackColor: Palette.purple)
            }
        }
        .padding(.vertical, dropTarget ? 2 : 0)
        .background(dropTarget ? Palette.accent.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.name)
        .accessibilityValue(kind)
    }

    /// What the icon says: a folder, a note, or the kind of file, and the
    /// aqua dot of a note changed since it was read.
    private var kind: String {
        if node.isFolder { return node.folderNote != nil ? "Folder with a folder note" : "Folder" }
        let what = Vault.isNote(node.path) ? "Note" : Vault.isImage(node.path) ? "Picture" : Vault.opensInApp(node.path) ? "File" : "File, opens in another app"
        return store.sidebar.updatedPaths.contains(node.path) ? what + ", changed since you last read it" : what
    }

    private var attachmentSymbol: String {
        if Vault.isImage(node.path) { return "photo" }
        return switch node.path.split(separator: ".").last?.lowercased() {
        case "pdf": "doc.richtext"
        case "base": "tablecells"
        case "canvas": "rectangle.on.rectangle"
        default: "paperclip"
        }
    }
}

/// The right-click menu of a file or folder.
struct FileMenu: View {
    var path: String
    var folder: String?
    var model: WindowModel
    @Environment(VaultStore.self) private var store

    var body: some View {
        if Vault.opensInApp(path), store.index.files.contains(path) {
            Button(store.bookmarks.contains(path) ? "Remove Bookmark" : "Bookmark") { store.toggleBookmark(path) }
            Button("Open in New Tab") { model.openTab(path, store: store) }
            Button("Open in Obsidian") { openInObsidian(path, store: store) }
            Divider()
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("[[\(Vault.title(of: path))]]", forType: .string)
            }
        }
        if let url = store.url(of: folder ?? path) {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            if folder == nil, Vault.isImage(path) {
                Button("Open in Default App") { NSWorkspace.shared.openOutside(url) }
            }
            if Vault.opensInApp(path) || folder == nil {
                ShareLink(item: url)
            }
        }
        Divider()
        let item = folder ?? path
        let parent = folder ?? path.split(separator: "/").dropLast().joined(separator: "/")
        // What writes is off in a read-only vault, not hidden.
        Group {
            Button("New Note") { model.fileAction = .newNote(folder: parent) }
            Button("New Folder…") { model.fileAction = .newFolder(parent: parent) }
            Divider()
            Button("Set Icon…") { model.iconTarget = IconTarget(path: item, folder: folder != nil || !store.index.files.contains(item)) }
            Button("Rename…") { model.fileAction = .rename(item) }
            Button("Move to…") { model.fileAction = .move(item) }
            if let folder {
                Button("Replace in Folder…") { model.vaultReplace = ReplaceTarget(folder: folder) }
            }
            Divider()
            Button("Move to Trash…", role: .destructive) { model.trash(item, store: store) }
        }
        .disabled(store.readOnly)
    }
}

/// Full-text search, and `#tag` for the notes that carry a tag.
struct SearchResults: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    @ViewState private var hits: [SearchIndex.Hit] = []
    /// The query [hits] are for: the list never shows another one's.
    @ViewState private var searchedFor: String?
    /// Notes by name, as ⌘P finds them, at once on each key.
    @ViewState private var names: [String] = []
    /// Notes by meaning, by `daftar-cli`, a moment after the last key.
    @ViewState private var meaning = MeaningQuery()

    private var searched: Bool { searchedFor == model.query }
    /// `N more in other areas` was chosen: the focus no longer narrows this search.
    @ViewState private var widened = false

    /// The hits in the text the list shows: under a focus, its area's notes
    /// only (`docs/specs/redesign.md`, 6.2), until `N more in other areas`.
    private var shownHits: [SearchIndex.Hit] {
        guard searched else { return [] }
        guard let focus = model.focus, !widened else { return hits }
        return hits.filter { store.holds($0.path, in: focus) }
    }

    /// Every row the list shows, from top to bottom: what the arrow keys in the search field walk.
    private var rows: [SearchRows.Row] {
        SearchRows.flatten(names: names, text: shownHits.map(\.path), meaning: meaningHits)
    }

    /// The hits by meaning the list shows now: none while it looks, downloads or says why not.
    private var meaningHits: [Meaning.Hit] {
        guard showsMeaning, meaning.failure == nil, MeaningService.shared.build?.downloading != true else { return [] }
        guard let focus = model.focus, !widened else { return meaningRows.shown }
        return meaningRows.shown.filter { store.holds($0.path, in: focus) }
    }

    private var meaningRows: MeaningRows {
        let listed = Set(names).union(searched ? hits.map(\.path) : [])
        return MeaningRows(query: meaning, key: model.query.trimmingCharacters(in: .whitespaces),
            leaving: { listed.contains($0) || store.excluded.contains($0) },
            empty: "Nothing more by meaning.") { hit in
            open(SearchRows.Row(kind: .meaning, path: hit.path, line: hit.zeroBasedLine))
        }
    }

    /// The row the keys chose is the list's selection, drawn as the list draws one. A row
    /// is known by its note's path, which each list's `ForEach` has as its id and which is
    /// in one list only. A click opens a row by its button; the arrow keys in the list
    /// itself only choose.
    private var chosen: Binding<String?> {
        Binding {
            let rows = rows
            return rows.isEmpty ? nil : rows[SearchRows.clamped(model.searchSelected, count: rows.count)].path
        } set: { path in
            if let place = rows.firstIndex(where: { $0.path == path }) { model.searchSelected = place }
        }
    }

    /// Opens [row] as a click on it does: a hit in the text marks the word in the note,
    /// and one by meaning opens at its section. In a new tab for ⌘Return.
    private func open(_ row: SearchRows.Row, newTab: Bool = false) {
        if let place = rows.firstIndex(of: row) { model.searchSelected = place }
        if newTab { return model.openTab(row.path, store: store) }
        if row.kind == .text { model.findText = firstWord }
        model.open(row.path, line: row.line, store: store)
    }

    var body: some View {
        let count = rows.count
        ScrollViewReader { proxy in
            list
                .onChange(of: count, initial: true) {
                    model.searchCount = count
                    // The lists fill at their own pace: the row chosen may be gone.
                    let kept = SearchRows.clamped(model.searchSelected, count: count)
                    if kept != model.searchSelected { model.searchSelected = kept }
                }
                .onDisappear { model.searchCount = 0 }
                .onChange(of: model.searchSelected) {
                    let rows = rows
                    guard rows.indices.contains(model.searchSelected) else { return }
                    proxy.scrollTo(rows[model.searchSelected].path)
                }
                // Return in the search field: the row chosen, of the rows shown now.
                .onChange(of: model.searchSubmit) {
                    let rows = rows
                    guard !rows.isEmpty else { return }
                    open(rows[SearchRows.clamped(model.searchSelected, count: rows.count)], newTab: model.searchSubmitInTab)
                }
        }
    }

    private var list: some View {
        List(selection: chosen) {
            if !names.isEmpty {
                Section("Notes") {
                    ForEach(names, id: \.self) { path in
                        Button {
                            open(SearchRows.Row(kind: .name, path: path))
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: Base.isBase(path) ? "tablecells" : "doc.text").foregroundStyle(Base.isBase(path) ? Palette.green : Palette.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(Vault.title(of: path)).font(.headline).lineLimit(1)
                                    Text(path.split(separator: "/").dropLast().joined(separator: " › "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            // A deprecated concept is dimmed, and said so.
                            .opacity(store.isDeprecated(path) ? 0.5 : 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Vault.title(of: path) + (store.isDeprecated(path) ? ", deprecated" : ""))
                        .accessibilityValue(path.split(separator: "/").dropLast().joined(separator: ", "))
                        .contextMenu { FileMenu(path: path, model: model) }
                    }
                }
            }
            let shown = shownHits
            Section(searched ? "In the text · \(shown.count == 100 ? "100+" : String(shown.count))" : "Searching the text…") {
                ForEach(shown, id: \.path) { hit in
                    Button {
                        open(SearchRows.Row(kind: .text, path: hit.path))
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Vault.title(of: hit.path)).font(.headline)
                            if !hit.snippet.isEmpty {
                                Text(highlighted(hit.snippet)).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                            }
                            Text(hit.path.split(separator: "/").dropLast().joined(separator: " › "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .opacity(store.isDeprecated(hit.path) ? 0.5 : 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Vault.title(of: hit.path))
                    .accessibilityValue(hit.snippet.replacingOccurrences(of: "\u{1}", with: "").replacingOccurrences(of: "\u{2}", with: ""))
                    .contextMenu { FileMenu(path: hit.path, model: model) }
                }
                if searched, hits.count > shown.count {
                    Button("\(hits.count - shown.count) more in other areas") { widened = true }
                        .buttonStyle(.link).font(.callout)
                        .help("Shows the notes the focus leaves out")
                }
            }
            if showsMeaning {
                Section {
                    meaningRows
                } header: {
                    SectionTitle(title: "By meaning", count: 0, color: Palette.purple)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            // With search by meaning on, its rows are under the words' already.
            if searched && hits.isEmpty && names.isEmpty && !showsMeaning {
                EmptyStateView(state: EmptyStates.search(model.query, meaning: false).writable(!store.readOnly)) { model.run($0, store: store) }
            }
        }
        .onAppear {
            findNames()
            meaning.search(model.query, store: store)
        }
        .onChange(of: model.query) {
            widened = false
            findNames()
            meaning.search(model.query, store: store)
        }
        .onChange(of: model.focus) { widened = false }
        // The model just downloaded, or the setting turned on: ask again.
        .onChange(of: MeaningService.shared.generation) { meaning.search(model.query, store: store, delay: .zero) }
        .onChange(of: store.settings.meaningSearch) { meaning.search(model.query, store: store, delay: .zero) }
        .task(id: "\(model.query)|\(store.revision)") { await run() }
    }

    /// The section by meaning, for words, with the setting on.
    private var showsMeaning: Bool {
        let query = model.query.trimmingCharacters(in: .whitespaces)
        return store.settings.meaningSearch && !query.isEmpty && !query.hasPrefix("#")
    }

    private var firstWord: String? {
        let word = model.query.split(separator: " ").first.map(String.init)?.trimmingCharacters(in: CharacterSet(charactersIn: "\"#"))
        return word?.isEmpty == false ? word : nil
    }

    /// The notes whose name, aliases or folders hold the words: what a
    /// person typing a note's name is looking for, first.
    private func findNames() {
        let query = model.query.trimmingCharacters(in: .whitespaces)
        names = query.isEmpty || query.hasPrefix("#") ? [] : store.quickOpen(query, recent: model.recent, limit: 8)
    }

    private func run() async {
        let asked = model.query
        let query = model.query.trimmingCharacters(in: .whitespaces)
        if query.hasPrefix("#"), !query.contains(" ") {
            // Every note's tags, folded: off the main thread, as the full-text search is.
            let tag = Slugs.fold(String(query.dropFirst()))
            let index = store.index, excluded = store.excluded
            let found = await Task.detached(priority: .userInitiated) {
                index.notes.values
                    .filter { $0.parsed.tags.contains { Slugs.fold($0) == tag || Slugs.fold($0).hasPrefix(tag + "/") } }
                    .filter { !excluded.contains($0.path) }
                    .map { SearchIndex.Hit(path: $0.path, snippet: "") }
                    .sorted { $0.path < $1.path }
            }.value
            guard !Task.isCancelled, asked == model.query else { return }
            hits = found
            searchedFor = asked
            return
        }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let search = store.search
        let excluded = store.excluded
        let shown = Set(names)
        let found = await Task.detached { search.search(query).filter { !excluded.contains($0.path) && !shown.contains($0.path) } }.value
        guard !Task.isCancelled, asked == model.query else { return }
        hits = found
        searchedFor = asked
    }

    /// FTS5 marks each match between `\u{1}` and `\u{2}`.
    private func highlighted(_ snippet: String) -> AttributedString {
        var out = AttributedString()
        var bold = false
        var chunk = ""
        func emit() {
            var part = AttributedString(chunk.replacingOccurrences(of: "\n", with: " "))
            if bold {
                part.foregroundColor = Palette.accent
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            out += part
            chunk = ""
        }
        for ch in snippet {
            if ch == "\u{1}" || ch == "\u{2}" {
                emit()
                bold = ch == "\u{1}"
            } else {
                chunk.append(ch)
            }
        }
        emit()
        return out
    }
}

/// The note's outline, its backlinks, its unlinked mentions and its tags.
struct InspectorView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    /// Found again for each note and each change to the vault, off the main thread.
    @ViewState private var found = Found()
    /// What was found for the notes shown last. A tab shown again, or a note
    /// gone back to, has its links, places and mentions at its first
    /// drawing: found again each time, they came one after the other and
    /// each one drew the whole inspector again, 30 ms of every switch of tabs.
    @ViewState private var cache = InspectorCache()

    /// What the inspector finds for a note off the main thread: where its
    /// links go, the addresses it names and the notes that name it without
    /// a link. Worked out in `body`, the links of a note with three hundred
    /// took 25 ms at each drawing.
    struct Facts {
        var outgoing: [OutgoingLink] = []
        var places: [Detected.Item] = []
        var mentions: [MentionHit] = []
        /// The mentions are in: until then the section says it is looking.
        var complete = false
    }

    /// The facts being found, and the note they are of.
    struct Found {
        var path = ""
        var facts = Facts()
    }

    struct OutgoingLink: Hashable, Sendable {
        var target: String
        var path: String?
        var embed: Bool
    }

    nonisolated static func outgoingLinks(of path: String, in index: VaultIndex) -> [OutgoingLink] {
        guard let note = index.notes[path] else { return [] }
        var seen = Set<String>()
        return note.parsed.links.compactMap { link in
            guard !link.target.isEmpty, seen.insert(link.target).inserted else { return nil }
            let found = index.resolve(link, from: path)
            guard found != path else { return nil }
            return OutgoingLink(target: link.target, path: found, embed: link.embed)
        }
    }

    var body: some View {
        if !model.showsPage, let path = model.path, let note = store.index.notes[path] {
            // The vault's as it is, else the ones being found, else the last ones known.
            let facts = cache.facts(of: path, at: store.revision) ?? (found.path == path ? found.facts : cache.last(of: path) ?? Facts())
            // The notes nearest this one in meaning, by `daftar-cli related`: each note's own
            // list, so a note gone back to has it already and is not asked about again.
            let related = cache.related(to: path)
            InspectorList {
                // A concept (a note with a `type`): its kind, its trust and whether it is stale.
                if let concept = store.index.concept(of: path) {
                    ConceptSection(model: model, path: path, concept: concept)
                }
                if !note.parsed.headings.isEmpty {
                    OutlineSection(model: model, path: path, headings: note.parsed.headings)
                }
                let backlinks = (store.index.backlinks[path] ?? []).filter { !store.excluded.contains($0.source) }
                Section {
                    if backlinks.isEmpty {
                        Text("No note links here.").foregroundStyle(.secondary)
                    }
                    ForEach(backlinks, id: \.self) { link in
                        Button {
                            model.open(link.source, line: link.line, store: store)
                        } label: {
                            LinkRow(path: link.source, symbol: "arrow.turn.down.right", color: Palette.aqua)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Links to this note")
                    }
                } header: {
                    InspectorHeader { SectionTitle(title: "Backlinks", count: backlinks.count, color: Palette.aqua) }
                }
                Section {
                    if !facts.complete {
                        Text("Looking…").foregroundStyle(.secondary)
                    } else if facts.mentions.isEmpty {
                        Text("No note names this one without a link.").foregroundStyle(.secondary)
                    }
                    ForEach(facts.mentions, id: \.self) { item in
                        MentionRow(source: item.source, mention: item.mention) {
                            model.open(item.source, line: item.mention.line, store: store)
                        } link: {
                            store.link(item.mention, in: item.source, to: path)
                        }
                    }
                } header: {
                    InspectorHeader { SectionTitle(title: "Unlinked mentions", count: facts.mentions.count, color: Palette.purple) }
                }
                if store.settings.meaningSearch {
                    Section {
                        MeaningRows(query: related, key: path, leaving: { $0 == path || store.excluded.contains($0) },
                            empty: "No note is near this one in meaning.") { hit in
                            model.open(hit.path, line: hit.zeroBasedLine, store: store)
                        }
                    } header: {
                        InspectorHeader { SectionTitle(title: "Related notes", count: 0, color: Palette.purple) }
                    }
                }
                let outgoing = facts.outgoing
                if !outgoing.isEmpty {
                    Section {
                        ForEach(outgoing, id: \.target) { link in
                            if let found = link.path {
                                Button { model.open(found, store: store) } label: {
                                    LinkRow(path: found, symbol: link.embed ? "photo" : "arrow.up.right", color: link.embed ? Palette.pink : Palette.accent)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint(link.embed ? "Embedded in this note" : "Linked from this note")
                            } else {
                                Label(link.target, systemImage: "link.badge.plus")
                                    .foregroundStyle(Palette.red.opacity(0.85))
                                    .lineLimit(1)
                                    .help("Not in the vault yet")
                                    .accessibilityElement(children: .combine)
                                    .accessibilityValue("Not in the vault yet")
                            }
                        }
                    } header: {
                        InspectorHeader { SectionTitle(title: "Outgoing links", count: outgoing.count, color: Palette.accent) }
                    }
                }
                let places = facts.places
                if !places.isEmpty {
                    Section {
                        ForEach(places, id: \.self) { place in
                            Button { Detected.open(kind: place.kind.rawValue, value: place.value) } label: {
                                Label(place.value, systemImage: "mappin.and.ellipse")
                                    .foregroundStyle(.primary).lineLimit(2)
                            }
                            .buttonStyle(.plain)
                            .help("Show in Maps")
                        }
                    } header: {
                        InspectorHeader { SectionTitle(title: "Places in this note", count: places.count, color: Palette.green) }
                    }
                }
                if !note.parsed.tags.isEmpty {
                    Section {
                        FlowTags(tags: note.parsed.tags) { model.searchTag($0) }
                    } header: {
                        InspectorHeader { SectionTitle(title: "Tags", count: note.parsed.tags.count, color: Palette.pink) }
                    }
                }
            }
            // Another vault's note of the same path has facts of its own.
            .onChange(of: store.root) { cache.reset() }
            .task(id: "\(path)\u{0}\(store.revision)") {
                let revision = store.revision
                // Found already, for the vault as it is: a tab shown again.
                guard cache.facts(of: path, at: revision) == nil else { return related.relate(path, store: store) }
                // Each save while typing changes the vault: wait for a pause
                // before looking again, but not for a note just opened.
                if cache.last(of: path) != nil { try? await Task.sleep(for: .milliseconds(600)) }
                guard !Task.isCancelled else { return }
                related.relate(path, store: store)
                // The links first: they are in the index already.
                let index = store.index
                var facts = Facts()
                facts.outgoing = await Task.detached(priority: .userInitiated) { InspectorView.outgoingLinks(of: path, in: index) }.value
                guard !Task.isCancelled else { return }
                // Shown at once for a note seen for the first time; one that
                // has older facts keeps them until the new ones are whole.
                if cache.last(of: path) == nil { found = Found(path: path, facts: facts) }
                // The data detector takes about 100 ms on a long note: not on the main thread.
                let file = store.url(of: path)
                facts.places = await Task.detached(priority: .userInitiated) {
                    let text = file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                    return Detected.find(in: text).filter { $0.kind == .address }
                }.value
                guard !Task.isCancelled else { return }
                facts.mentions = await store.unlinkedMentions(of: path)
                guard !Task.isCancelled else { return }
                facts.complete = true
                cache.keep(facts, of: path, at: revision)
                found = Found(path: path, facts: facts)
            }
            // The index was built again, or the setting turned on.
            .onChange(of: MeaningService.shared.generation) { related.relate(path, store: store) }
            .onChange(of: store.settings.meaningSearch) { related.relate(path, store: store) }
        } else if !model.showsPage, let path = model.path, Vault.isImage(path) {
            // A picture has no outline: the notes that show it or link to it.
            let backlinks = (store.index.backlinks[path] ?? []).filter { !store.excluded.contains($0.source) }
            InspectorList {
                Section {
                    if backlinks.isEmpty {
                        Text("No note shows or links to this picture.").foregroundStyle(.secondary)
                    }
                    ForEach(backlinks, id: \.self) { link in
                        Button {
                            model.open(link.source, line: link.line, store: store)
                        } label: {
                            LinkRow(path: link.source, symbol: "arrow.turn.down.right", color: Palette.aqua)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows or links to this picture")
                    }
                } header: {
                    InspectorHeader { SectionTitle(title: "Backlinks", count: backlinks.count, color: Palette.aqua) }
                }
            }
        } else {
            ContentUnavailableView("No note", systemImage: "sidebar.right", description: Text("Open a note to see its outline and backlinks."))
        }
    }
}

/// The inspector's rows: a scrolling stack that makes only the rows on
/// screen, all in the inspector's own SwiftUI view. Not a `List`: a list's
/// row is an AppKit row with a hosting view of its own, sized by Auto
/// Layout, and each note opened or tab shown took the last note's rows out
/// and made the new one's -- most of what was left of a switch of tabs.
struct InspectorList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) { content }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A section's name in the inspector, set off from the rows above it.
struct InspectorHeader<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.subheadline.weight(.semibold))
            .padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the inspector found for the notes shown last, by note, with the
/// vault's revision it was found at.
@MainActor
final class InspectorCache {
    private var entries: [String: (revision: Int, facts: InspectorView.Facts)] = [:]
    private var order: [String] = []
    private let limit = 24

    /// The facts of [path] when they were found at [revision] of the vault.
    func facts(of path: String, at revision: Int) -> InspectorView.Facts? {
        entries[path].flatMap { $0.revision == revision ? $0.facts : nil }
    }

    /// The facts of [path] found last, at any revision: shown while the new ones are found.
    func last(of path: String) -> InspectorView.Facts? { entries[path]?.facts }

    private var queries: [String: MeaningQuery] = [:]
    private var asked: [String] = []

    /// Nothing known: the vault changed.
    func reset() {
        entries = [:]
        order = []
        queries = [:]
        asked = []
    }

    /// The list of the notes related to [path], made when it is first asked for.
    func related(to path: String) -> MeaningQuery {
        if let query = queries[path] { return query }
        let query = MeaningQuery()
        queries[path] = query
        asked.append(path)
        while asked.count > limit { queries[asked.removeFirst()] = nil }
        return query
    }

    func keep(_ facts: InspectorView.Facts, of path: String, at revision: Int) {
        entries[path] = (revision, facts)
        order.removeAll { $0 == path }
        order.append(path)
        while order.count > limit { entries[order.removeFirst()] = nil }
    }
}

struct FlowTags: View {
    var tags: [String]
    var action: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                // The tag's own colour, the same in the reader and the editor.
                let color = Palette.named(NSPalette.tagColor(tag))
                Button("#" + tag) { action(tag) }
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .foregroundStyle(color)
                    .background(color.opacity(0.15), in: Capsule(style: .circular))
                    .overlay(Capsule(style: .circular).strokeBorder(color.opacity(0.3)))
            }
        }
    }
}

/// A section's name in its colour, with a count.
struct SectionTitle: View {
    var title: String
    var count: Int
    var color: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(color)
            if count > 0 {
                Text("\(count)").font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(color)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(color.opacity(0.15), in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A note in a list of links: its name, its folder, a coloured mark.
/// An unlinked mention: the note it is in, the line around it with the
/// name in bold, and a button that makes it a link.
struct MentionRow: View {
    var source: String
    var mention: UnlinkedMentions.Mention
    var open: () -> Void
    var link: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    LinkRow(path: source, symbol: "text.quote", color: Palette.purple)
                    Text(excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        .multilineTextAlignment(TextDirection.startsRtl(mention.excerpt) ? .trailing : .leading)
                        .frame(maxWidth: .infinity, alignment: TextDirection.startsRtl(mention.excerpt) ? .trailing : .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button("Link", action: link)
                .buttonStyle(.bordered).controlSize(.small)
                .help("Make “\(mention.text)” a link to this note")
                .accessibilityLabel("Link “\(mention.text)” in \(Vault.title(of: source))")
        }
    }

    private var excerpt: AttributedString {
        let text = mention.excerpt as NSString
        let range = mention.excerptRange
        guard NSMaxRange(range) <= text.length else { return AttributedString(mention.excerpt) }
        var name = AttributedString(text.substring(with: range))
        name.inlinePresentationIntent = .stronglyEmphasized
        name.foregroundColor = Palette.purple
        return AttributedString(text.substring(to: range.location)) + name + AttributedString(text.substring(from: NSMaxRange(range)))
    }
}

struct LinkRow: View {
    var path: String
    var symbol: String
    var color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(Vault.isNote(path) ? Vault.title(of: path) : String(path.split(separator: "/").last ?? "")).lineLimit(1)
                let folder = path.split(separator: "/").dropLast().joined(separator: " › ")
                if !folder.isEmpty {
                    Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

@MainActor
func openInObsidian(_ path: String, store: VaultStore) {
    guard let file = store.url(of: path) else { return }
    var components = URLComponents()
    components.scheme = "obsidian"
    components.host = "open"
    components.queryItems = [URLQueryItem(name: "path", value: file.path)]
    if let url = components.url { NSWorkspace.shared.open(url) }
}

/// The search field at the top of the sidebar: AppKit's own field, in the
/// sidebar's view. Not `.searchable(placement: .sidebar)`: that field is an
/// item of the window's toolbar to SwiftUI, and with it SwiftUI took every
/// toolbar item out and made it again, hosting views and all, each time the
/// window became or stopped being the one in front -- 47 ms of every switch
/// of tabs, and as much of a new tab.
///
/// The results under it are reached from the field: Down and Up choose a
/// row, Return opens it (⌘Return in a new tab), and Escape, once the field
/// is empty, gives the keys back to the note.
struct SidebarSearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    var model: WindowModel

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, model: model) }

    /// AppKit's search field, which tells VoiceOver how many results there are and which keys reach them.
    final class Field: NSSearchField {
        weak var model: WindowModel?

        override func accessibilityHelp() -> String? {
            guard let model, !stringValue.trimmingCharacters(in: .whitespaces).isEmpty else { return "Type to search the notes' names and text." }
            guard model.searchCount > 0 else { return "No results yet." }
            return Spoken.count(model.searchCount, "result") + ". Up and Down Arrow choose, Return opens, Command Return opens in a new tab, Escape clears."
        }
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = Field()
        field.model = model
        field.delegate = context.coordinator
        // The clear button and Escape empty the field without a text change: the action says so.
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        field.controlSize = .extraLarge
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.model = model
        (field as? Field)?.model = model
        if field.stringValue != text { field.stringValue = text }
        if field.placeholderString != prompt {
            field.placeholderString = prompt
            field.setAccessibilityLabel(prompt)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        var model: WindowModel

        init(text: Binding<String>, model: WindowModel) {
            self.text = text
            self.model = model
        }

        /// The keys of the results list, taken from the field's editor. Every other
        /// command is the field's own (false): the editing keys, the clear button, and
        /// anything an input method is still composing.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            let event = NSApp.currentEvent
            let commandReturn = event?.type == .keyDown && (event?.keyCode == 36 || event?.keyCode == 76)
                && event?.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) == true
            return take(selector, in: control, commandReturn: commandReturn)
        }

        /// [selector] as a key of the results; false when it is the field's own.
        /// ⌘Return has no command of its own: AppKit sends `noop:` for it.
        func take(_ selector: Selector, in control: NSControl, commandReturn: Bool = false) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
                // With no row the arrows are the field's, which move the cursor in its text.
                guard model.searchCount > 0 else { return false }
                let step = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
                let next = SearchRows.moved(model.searchSelected, by: step, count: model.searchCount)
                if next != model.searchSelected { model.searchSelected = next }
                return true
            case #selector(NSResponder.insertNewline(_:)):
                return submit(newTab: commandReturn, from: control)
            case NSSelectorFromString("noop:") where commandReturn:
                return submit(newTab: true, from: control)
            case #selector(NSResponder.cancelOperation(_:)):
                // With text, Escape is the field's: it empties it. Empty, the keys go back to the note.
                guard control.stringValue.isEmpty else { return false }
                model.giveKeysToNote(in: control.window)
                return true
            default:
                return false
            }
        }

        private func submit(newTab: Bool, from control: NSControl) -> Bool {
            guard model.searchCount > 0 else { return false }
            model.searchSubmitInTab = newTab
            model.searchSubmit += 1
            // The note that opens is read with the keys; a new tab takes them itself.
            if !newTab { model.giveKeysToNote(in: control.window) }
            return true
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { searched(field) }
        }

        @objc func searched(_ field: NSSearchField) {
            if text.wrappedValue != field.stringValue { text.wrappedValue = field.stringValue }
        }
    }
}

extension WindowModel {
    /// The keys leave the sidebar's search field for the note in the focused pane:
    /// its editor while it edits, else its page. With neither (the home page, Today)
    /// nothing has them, and the page that comes takes them.
    func giveKeysToNote(in window: NSWindow?) {
        guard let window else { return }
        func text(in view: NSView) -> NSTextView? { view as? NSTextView ?? view.subviews.lazy.compactMap(text).first }
        let pane = focused
        if !showsPage, let page = pane.readerView, page.window === window {
            if pane.editing, let editor = SoftChange.editor(over: page).flatMap(text) {
                window.makeFirstResponder(editor)
            } else {
                window.makeFirstResponder(page)
            }
        } else {
            window.makeFirstResponder(nil)
        }
    }
}

/// Search in Vault finds the sidebar's `NSSearchField` in the window asked
/// and makes it the first responder.
@MainActor enum SearchField {
    /// In [window], the sidebar's own: the command acts on a window's model,
    /// which is the last Daftar window in front even while Settings or a
    /// panel is the key window, and with two windows open the key one is
    /// not always the one asked.
    /// False when the window has no search field (yet).
    @discardableResult static func focus(in window: NSWindow? = nil) -> Bool {
        let window = window ?? NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.tabbingIdentifier == "daftar.main" }
        guard let window, let root = window.contentView?.superview, let field = find(in: root) else { return false }
        return window.makeFirstResponder(field)
    }

    private static func find(in view: NSView) -> NSSearchField? {
        if let field = view as? NSSearchField { return field }
        for child in view.subviews { if let field = find(in: child) { return field } }
        return nil
    }
}
