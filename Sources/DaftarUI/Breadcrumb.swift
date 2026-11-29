import AppKit
import DaftarCore
import SwiftUI

/// The path of the open note above it: the vault, each folder, the note.
/// A folder opens a menu of what is in it, to go sideways; the note's own
/// crumb has the file commands.
struct Breadcrumb: View {
    var path: String
    @Bindable var model: WindowModel
    /// In a split window: closes this pane.
    var onClose: (() -> Void)?
    @Environment(VaultStore.self) private var store
    @ViewState private var words: Int?

    /// The pointer is over the bar: the word count shows in a narrow pane too.
    @ViewState private var hovered = false
    @ViewState private var width: CGFloat = 0

    /// A pane wider than this has room for the word count all the time.
    static let roomy: CGFloat = 720

    /// The word count as drawn and as said: the words, and the minutes at 220 words a minute.
    static func reading(_ words: Int) -> (drawn: String, said: String) {
        let minutes = max(1, Int((Double(words) / 220).rounded()))
        return ("\(words.formatted()) words · \(minutes) min", "\(words.formatted()) words, \(minutes) minutes to read")
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                BreadcrumbRow(path: path, model: model)
                    .padding(.horizontal, 12)
            }
            if let words, words >= 50 {
                let reading = Self.reading(words)
                // Drawn in a roomy pane, or while the pointer is over the bar; said always, by
                // an element that is there either way.
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(reading.said)
                if hovered || width > Self.roomy {
                    Text(reading.drawn)
                        .font(.caption).faint().lineLimit(1).fixedSize()
                        .padding(.trailing, 10)
                        .help("The words of the note, and how long it takes to read at 220 words a minute")
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            if store.periodic.period(of: path) != nil { periodicControls.padding(.trailing, 10) }
            if let onClose { PaneCloseButton(action: onClose).padding(.trailing, 8) }
        }
        .frame(height: 34)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .motionAnimation(.easeOut(duration: 0.12), value: hovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Path of the note")
        .task(id: "\(path)\u{0}\(store.revision)") {
            // Read and counted off the main thread: a few milliseconds at each save of a long note.
            let file = Vault.isNote(path) ? store.url(of: path) : nil
            let counted = await Task.detached(priority: .userInitiated) {
                file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                    .map { EditorController.words(in: $0 as NSString, range: NSRange(location: 0, length: ($0 as NSString).length)) }
            }.value
            guard !Task.isCancelled else { return }
            words = counted
        }
        .overlay(alignment: .bottom) {
            // A hairline in the system's own separator colour: the bar is over the text being read.
            Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    /// On a periodic note: the nearest earlier and later notes of the
    /// series, and a menu of the current one and the same time in earlier years.
    private var periodicControls: some View {
        let periodic = store.periodic
        let earlier = periodic.nearest(store.index.files, from: path, step: -1)
        let later = periodic.nearest(store.index.files, from: path, step: 1)
        let years = periodic.yearsAgo(store.index.files, from: path)
        return HStack(spacing: 2) {
            Button { if let earlier { model.open(earlier, store: store) } } label: { Image(systemName: "chevron.left") }
                .disabled(earlier == nil)
                .accessibilityLabel(earlier.map { "Previous \(periodic.period.noun): \(Vault.title(of: $0))" } ?? "No earlier note")
                .help(earlier.map { "Previous: \(Vault.title(of: $0)) (⌥⌘←)" } ?? "No earlier note")
            Menu {
                Button(periodic.period.current) { model.openPeriodicNote(store: store) }
                if !years.isEmpty {
                    Section("Earlier years") {
                        ForEach(years, id: \.path) { year in
                            Button("\(year.years == 1 ? "A year ago" : "\(year.years) years ago"): \(Vault.title(of: year.path))") {
                                model.open(year.path, store: store)
                            }
                        }
                    }
                }
            } label: {
                Label(periodic.period.noun, systemImage: "calendar").font(.callout)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            Button { if let later { model.open(later, store: store) } } label: { Image(systemName: "chevron.right") }
                .disabled(later == nil)
                .accessibilityLabel(later.map { "Next \(periodic.period.noun): \(Vault.title(of: $0))" } ?? "No later note")
                .help(later.map { "Next: \(Vault.title(of: $0)) (⌥⌘→)" } ?? "No later note")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Palette.aqua)
    }
}

/// The crumbs themselves, in plain text: the vault, each folder, the note.
/// A view of its own, so a picture of it can be drawn with no scroll view
/// around it, which an off-screen picture leaves blank.
struct BreadcrumbRow: View {
    var path: String
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store

    var body: some View {
        let parts = path.split(separator: "/").map(String.init)
        let folders = (0..<max(parts.count - 1, 0)).map { parts[...$0].joined(separator: "/") }
        HStack(spacing: 2) {
            folderCrumb("", name: store.name)
            ForEach(folders, id: \.self) { folder in
                separator
                folderCrumb(folder, name: String(folder.split(separator: "/").last ?? ""))
            }
            separator
            noteCrumb
        }
    }

    private var separator: some View {
        Image(systemName: "chevron.right").font(.system(size: 8, weight: .regular)).faint()
            .accessibilityHidden(true)
    }

    /// A folder: its name, in grey, and a menu of what it holds. Only a
    /// folder with a logo or an icon of its own (not a rule's, which every
    /// folder beside it has too) shows it; the vault is its name alone.
    private func folderCrumb(_ folder: String, name: String) -> some View {
        Menu {
            let note = folder.isEmpty ? nil : folder + "/" + name + ".md"
            if let note, store.index.files.contains(note) {
                Button { model.open(note, store: store) } label: { Label("Open \(name)", systemImage: "doc.richtext") }
                Divider()
            }
            ForEach(store.folder(folder) ?? [], id: \.path) { node in
                entry(node)
            }
        } label: {
            HStack(spacing: 5) {
                let logo = folder.isEmpty ? nil : store.logo(of: folder)
                let own = folder.isEmpty ? nil : store.iconic.own(folder)
                if logo != nil || own != nil {
                    IconicImage(icon: own, fallback: "folder", fallbackColor: Color(nsColor: .secondaryLabelColor), logo: logo)
                        .frame(width: 14, height: 14)
                }
                Text(name).foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .modifier(CrumbHover())
        .help(folder.isEmpty ? "What is at the top of \(store.name)" : "What is in \(name)")
        .accessibilityLabel(folder.isEmpty ? "Vault \(name)" : "Folder \(name)")
        .accessibilityHint("Shows what is in it")
    }

    /// One row of a folder's menu: a note opens, a folder is a submenu.
    private func entry(_ node: TreeNode) -> AnyView {
        if node.isFolder {
            AnyView(Menu {
                if let note = node.folderNote {
                    Button("Open \(node.name)") { model.open(note, store: store) }
                    Divider()
                }
                ForEach(node.children ?? [], id: \.path) { entry($0) }
            } label: {
                Label(node.name, systemImage: node.logo == nil ? "folder" : "photo")
            })
        } else {
            AnyView(Button {
                model.open(node.path, store: store)
            } label: {
                Label(node.name, systemImage: node.path == path ? "checkmark" : Vault.isNote(node.path) ? "doc.text" : Base.isBase(node.path) ? "tablecells" : Canvas.isCanvas(node.path) ? "rectangle.on.rectangle" : Vault.isImage(node.path) ? "photo" : "paperclip")
            })
        }
    }

    /// The note itself: its icon and its name, semibold, and the commands on the file.
    private var noteCrumb: some View {
        Menu {
            Button("Set Icon…") { model.iconTarget = IconTarget(path: path, folder: false) }
            Button("Rename…") { model.fileAction = .rename(path) }
            Button("Move to…") { model.fileAction = .move(path) }
            Button(store.bookmarks.contains(path) ? "Remove Bookmark" : "Bookmark") { store.toggleBookmark(path) }
            Divider()
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("[[\(Vault.title(of: path))]]", forType: .string)
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            }
            if let url = store.url(of: path) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                if Vault.isImage(path) {
                    Button("Open in Default App") { NSWorkspace.shared.open(url) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                IconicImage(
                    icon: store.iconic.icon(for: path, folder: false),
                    fallback: Stop.symbol(of: path), fallbackColor: Color(nsColor: .secondaryLabelColor))
                    .frame(width: 14, height: 14)
                Text(Vault.isNote(path) ? Vault.title(of: path) : String(path.split(separator: "/").last ?? ""))
                    .fontWeight(.semibold).lineLimit(1)
                if store.bookmarks.contains(path) {
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(Palette.yellow)
                        .transition(.symbolEffect(.appear))
                }
            }
            .font(.callout)
            .foregroundStyle(.primary)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Vault.isNote(path) ? Vault.title(of: path) : String(path.split(separator: "/").last ?? ""))
        .accessibilityValue(store.bookmarks.contains(path) ? "Bookmarked" : "")
        .accessibilityHint("The commands on this note")
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .modifier(CrumbHover())
    }
}

/// A crumb under the pointer has a faint fill, and no other decoration.
private struct CrumbHover: ViewModifier {
    @ViewState private var hovered = false

    func body(content: Content) -> some View {
        content
            .background(hovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
            .onHover { hovered = $0 }
    }
}
