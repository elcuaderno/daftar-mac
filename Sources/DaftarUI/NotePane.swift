import AppKit
import DaftarCore
import Observation
import SwiftUI
import WebKit

/// One note pane of a window: the note, in the reader or the editor, and
/// where the pane has been. A window has one, or two after Split Right.
@MainActor @Observable
final class NotePane: Identifiable {
    var request: ReaderRequest? {
        // The note left, and the note shown, are both read as they are now.
        didSet {
            guard oldValue?.path != request?.path else { return }
            if let old = oldValue?.path { places.markRead(old) }
            if let path = request?.path { places.markRead(path) }
        }
    }
    /// The note is open in the editor rather than the reader.
    var editing = false {
        // Back to reading: the reader opens where the editor's cursor was.
        didSet {
            if editing { readerShown = false }
            if oldValue, !editing {
                // A page that never answers does not keep the editor up: the change is made at once then.
                DispatchQueue.main.asyncAfter(deadline: .now() + SoftChange.patience) { [weak self] in
                    if self?.editing == false { self?.readerShown = true }
                }
            }
            guard oldValue, !editing, let line = cursorLine, var next = request else { return }
            next.line = line
            next.heading = nil
            next.generation += 1
            request = next
        }
    }
    /// The reader has drawn the note since the editor was left: until it
    /// has, the editor stays over it, so the page is never seen at the
    /// place it was before the editor opened.
    var readerShown = true

    /// The reader has drawn the note after the editor was left: the editor
    /// goes, and its picture fades out over the page (`SoftChange`).
    func readerCame() {
        guard !readerShown else { return }
        if !editing, let readerView, let editor = SoftChange.editor(over: readerView) { SoftChange.leave(editor) }
        readerShown = true
    }
    /// The source line the reading cursor or the editor's cursor is on, so
    /// the other one opens there.
    @ObservationIgnored var cursorLine: Int? {
        didSet { if let path, let cursorLine { places[path] = cursorLine } }
    }
    /// The window's reading places.
    @ObservationIgnored var places = PlaceBook()
    /// Set to select the text in the reader after a search hit opens.
    var findText: String?
    /// The last Find command for the reader; it grows with each one.
    var readerFind = ReaderFind(action: .none, count: 0)
    /// The line of the heading the reader or the editor's cursor is in, for the outline.
    var section: Int?
    /// Headings renamed in the editor, whose links the pane offers to update.
    var headingOffer: HeadingRename.Change?
    /// Set by a click in the outline: the editor's cursor goes to the line.
    var editorJump: EditorJump?
    /// The reader's page, for read aloud and Export as PDF.
    @ObservationIgnored weak var readerView: WKWebView?
    /// The editor's Neovim while the pane reads, for the next edit.
    @ObservationIgnored let neovim = NeovimKeeper()

    /// Where the pane has been: notes, the home page and, for the pane that
    /// had the focus when one was shown, the window's pages.
    private(set) var history = NavigationHistory<Stop>()

    var path: String? { request?.path }
    /// A picture is a binary file: it has no editor, only the reader's page.
    var canEdit: Bool { path.map { !Vault.isImage($0) } ?? true }
    var canGoBack: Bool { history.canGoBack }
    var canGoForward: Bool { history.canGoForward }

    func open(_ path: String, heading: String? = nil, line: Int? = nil) {
        // A note opens where it was being read, unless a link names a place in it.
        let line = line ?? (heading == nil ? places[path] : nil)
        var next = ReaderRequest(path: path, heading: heading, line: line)
        if let current = request, current.path == path { next.generation = current.generation + 1 }
        history.visit(.note(next))
        request = next
        cursorLine = line
    }

    /// The home page: no note. Back returns to the note that was open.
    func goHome() {
        history.visit(.home)
        guard request != nil else { return }
        request = nil
        editing = false
    }

    /// The note of a new pane: [request], with no history.
    func show(_ request: ReaderRequest) {
        let shown = ReaderRequest(path: request.path, line: places[request.path] ?? request.line)
        self.request = shown
        history = NavigationHistory(.note(shown))
        cursorLine = shown.line
    }

    /// The pane shows the home page and has been nowhere else: a window's first pane.
    func startAtHome() {
        if history.isEmpty { history.visit(.home) }
    }

    /// The pane was made on a note or a page and never showed the home page
    /// it started with: Back does not lead there.
    func startHere() {
        if history.entries.first == .home { history.forgetFirst() }
    }

    /// The stop Back leads to is on screen; nil with nowhere to go. A page
    /// is the window's to show (`WindowModel.goBack`).
    @discardableResult func goBack() -> Stop? { history.back().map(arrive) }

    @discardableResult func goForward() -> Stop? { history.forward().map(arrive) }

    /// Straight to a stop of the Back or Forward button's menu, counted
    /// from the nearest one.
    @discardableResult func jump(back place: Int) -> Stop? { history.jump(toBack: place).map(arrive) }

    @discardableResult func jump(forward place: Int) -> Stop? { history.jump(toForward: place).map(arrive) }

    /// The window shows [page], or with nil shows this pane again, by
    /// something other than Back and Forward. A page that is put away over
    /// the note it was opened from is a step back, so Forward shows it again
    /// and the note is not in the history twice.
    func visited(page: Page?) {
        if let page { return history.visit(.page(page)) }
        let under = request.map(Stop.note) ?? .home
        guard history.current != under else { return }
        if history.backList.first == under { history.back() } else { history.visit(under) }
    }

    /// The pane shows [stop], a stop of its history.
    private func arrive(_ stop: Stop) -> Stop {
        switch stop {
        case .note(let note):
            // A note still under the page that goes stays as it is, at its place.
            if request?.path != note.path { request = returning(to: note) }
        case .home:
            if request != nil {
                request = nil
                editing = false
            }
        case .page:
            break
        }
        return stop
    }

    /// A note from the history, at the place it was left.
    private func returning(to request: ReaderRequest) -> ReaderRequest {
        var request = request
        if let place = places[request.path] {
            request.line = place
            request.heading = nil
        }
        cursorLine = request.line
        return request
    }

    /// After files moved: the note on screen and the history follow them.
    func follow(_ moves: [String: String]) {
        func moved(_ request: ReaderRequest) -> ReaderRequest {
            guard let new = moves[request.path] else { return request }
            var next = request
            next.path = new
            return next
        }
        if let request { self.request = moved(request) }
        history.rename { stop in
            if case .note(let note) = stop { .note(moved(note)) } else { stop }
        }
    }

    /// After a delete: a note that is gone is no longer shown, and is no stop.
    func forget(where gone: (String) -> Bool) {
        if let current = request, gone(current.path) {
            request = nil
            editing = false
            // The home page is where the note was.
            if case .note = history.current { history.replace(.home) }
        }
        history.remove { stop in
            if case .note(let note) = stop { gone(note.path) } else { false }
        }
    }
}

/// A place a pane's history leads back to: a note, one of the window's
/// pages, or the home page.
enum Stop: Equatable {
    case note(ReaderRequest)
    case page(Page)
    case home

    /// A note is one stop wherever in it the person was: two requests for
    /// the same file are the same stop.
    static func == (a: Stop, b: Stop) -> Bool {
        switch (a, b) {
        case (.note(let a), .note(let b)): a.path == b.path
        case (.page(let a), .page(let b)): a == b
        case (.home, .home): true
        default: false
        }
    }

    /// What the Back button's menu calls the stop.
    var title: String {
        switch self {
        case .note(let note): Vault.isNote(note.path) ? Vault.title(of: note.path) : String(note.path.split(separator: "/").last ?? "")
        case .page(let page): page.title
        case .home: "Home"
        }
    }

    /// The stop's SF Symbol in that menu.
    var symbol: String {
        switch self {
        case .note(let note): Stop.symbol(of: note.path)
        case .page(let page): page.symbol
        case .home: "house"
        }
    }

    /// A file's symbol by its kind: a note, a base, a canvas, a picture.
    static func symbol(of path: String) -> String {
        Base.isBase(path) ? "tablecells" : Canvas.isCanvas(path) ? "rectangle.on.rectangle" : Vault.isImage(path) ? "photo" : "doc.text"
    }
}

/// The window's note panes: one, or two side by side after View › Split Right.
///
/// Not `HSplitView`: its panes did not fill the window's height, and a pane's
/// size limits changed in a layout pass made AppKit throw and quit the app.
struct NotePanes: View {
    var model: WindowModel
    /// The first pane's share of the width; the divider drags it.
    @ViewState private var fraction = 0.5
    @ViewState private var dragStart: Double?

    private static let minWidth = 280.0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            HStack(spacing: 0) {
                ForEach(Array(model.panes.enumerated()), id: \.element.id) { index, pane in
                    if index > 0 { divider(width: width) }
                    NotePaneView(model: model, pane: pane)
                        .frame(width: model.isSplit ? paneWidth(index, of: width) : nil)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func paneWidth(_ index: Int, of width: Double) -> Double {
        let room = max(width - 1, 0)
        let first = room * clamped(fraction, width: room)
        return index == 0 ? first : room - first
    }

    private func clamped(_ value: Double, width: Double) -> Double {
        guard width > 2 * Self.minWidth else { return 0.5 }
        return min(max(value, Self.minWidth / width), 1 - Self.minWidth / width)
    }

    private func divider(width: Double) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in inside ? NSCursor.columnResize.push() : NSCursor.pop() }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let start = dragStart ?? fraction
                                dragStart = start
                                fraction = clamped(start + drag.translation.width / max(width - 1, 1), width: width - 1)
                            }
                            .onEnded { _ in dragStart = nil }
                    )
            }
            .accessibilityHidden(true)
    }
}

/// A pane on screen: the note in the editor or the reader, or the home
/// page when none is open. In a split window, the focused pane has an accent line
/// along its top, and each pane a button to close it.
struct NotePaneView: View {
    var model: WindowModel
    var pane: NotePane
    @Environment(VaultStore.self) private var store

    var body: some View {
        content
            .overlay(alignment: .top) {
                if model.isSplit && model.focused === pane {
                    Rectangle().fill(Palette.accent).frame(height: 2).allowsHitTesting(false)
                }
            }
            // A click anywhere in the pane gives it the focus, before the
            // click itself does anything there.
            .background(PaneClicks { [weak model, weak pane] in
                if let model, let pane { model.focus(pane) }
            })
            .overlay(alignment: .bottom) {
                if let offer = pane.headingOffer {
                    HeadingLinksBanner(change: offer) { pane.headingOffer = nil }.id(offer)
                }
            }
            // A file that is not UTF-8 text has no editor: it would open
            // empty, and the first key would write the file away.
            .onChange(of: pane.editing, initial: true) { _, editing in
                // A read-only vault has no editor: the note stays in the reader.
                if editing, store.readOnly {
                    pane.editing = false
                    store.notice = VaultStore.readOnlyNotice
                    return
                }
                guard editing, pane.canEdit, let path = pane.path, !store.isText(path) else { return }
                pane.editing = false
                store.notice = "\(Vault.title(of: path)) is not UTF-8 text, so it is not opened in the editor."
            }
            // The vault became read-only with the editor open: back to the reader.
            .onChange(of: store.readOnly) { _, readOnly in
                if readOnly, pane.editing { pane.editing = false }
            }
            // The accent line is the focus for the eye; VoiceOver hears it.
            .accessibilityElement(children: .contain)
            .accessibilityLabel(paneName)
    }

    /// "Left pane, focused" in a split window; the note's name otherwise.
    private var paneName: String {
        guard model.isSplit else { return pane.path.map(Vault.title(of:)) ?? "Home" }
        let side = model.panes.first === pane ? "Left pane" : "Right pane"
        return model.focused === pane ? side + ", focused" : side
    }

    private var onClose: (() -> Void)? {
        model.isSplit ? { [weak model, weak pane] in if let model, let pane { model.close(pane) } } : nil
    }

    /// The editor over the reader: the reader stays loaded under it, so
    /// going back to reading is a redraw, not a new page.
    @ViewBuilder private var content: some View {
        let editable = pane.path.map { pane.canEdit && store.isText($0) && !store.readOnly } ?? false
        let editing = editable && pane.editing
        // Just back from the editor: it covers the page until the page has drawn the note.
        let covered = editable && (pane.editing || !pane.readerShown)
        if pane.request != nil {
            ZStack {
                reader(paused: editing)
                    // One line above a deprecated or stale concept's text, and an epic's panel, in the reader only.
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if !covered, let path = pane.path {
                            VStack(spacing: 0) {
                                ConceptLine(path: path) { model.open($0, in: pane, store: store) }
                                EpicPanel(path: path, model: model)
                            }
                        }
                    }
                    .coveredReader(covered)
                    .allowsHitTesting(!covered)
                    .accessibilityHidden(covered)
                // The editor fades in over the page, and has the keys from the start; it leaves at once,
                // with its picture fading over the page that has drawn (`NotePane.readerCame`).
                if covered, let path = pane.path {
                    editor(path).allowsHitTesting(editing).transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .motionAnimation(.easeInOut(duration: SoftChange.duration), value: covered)
        } else {
            HomeView(model: model, pane: pane, compact: model.isSplit)
            .overlay(alignment: .topTrailing) {
                if let onClose { PaneCloseButton(action: onClose).padding(8) }
            }
        }
    }

    @ViewBuilder private func editor(_ path: String) -> some View {
            EditorView(path: path, store: store, line: pane.cursorLine, onCursor: { line in
                pane.cursorLine = line
                // The outline marks the section the cursor is in.
                let headings = store.index.notes[path]?.parsed.headings ?? []
                pane.section = Sections.heading(at: line, in: headings).map { headings[$0].line }
            }, onExtract: { text, replace in
                model.focus(pane)
                model.extractReplace = replace
                model.fileAction = .extract(folder: model.currentFolder, text: text)
            }, onHeadingsRenamed: { pane.headingOffer = $0 }, jump: pane.editorJump, onQuit: { pane.editing = false },
                onOpen: { model.open($0, in: pane, store: store) }, problems: store.checks.marks(for: path), keeper: pane.neovim)
            .safeAreaInset(edge: .top, spacing: 0) { PropertiesView(path: path) }
            .safeAreaInset(edge: .top, spacing: 0) { Breadcrumb(path: path, model: model, onClose: onClose) }
    }

    @ViewBuilder private func reader(paused: Bool) -> some View {
            ReaderView(
                request: pane.request, store: store, revision: store.revision,
                onOpen: { path, anchor, newWindow in
                    if newWindow {
                        model.openTab(path, store: store)
                    } else {
                        model.open(path, heading: anchor, in: pane, store: store)
                    }
                },
                onOpenBeside: { path, anchor in model.openInOtherPane(path, heading: anchor, from: pane, store: store) },
                onOpenTask: { path, line in model.open(path, line: line, in: pane, store: store) },
                onTag: { model.searchTag($0) },
                onEditTask: { model.taskEdit = TaskRef(path: $0, line: $1) },
                onOpenLine: { path, line in model.open(path, line: line, in: pane, store: store) },
                onCreate: { target, from in
                    do {
                        let path = try store.createNote(forLink: target, from: from)
                        model.open(path, in: pane, store: store)
                        model.setEditing(true, in: pane)
                    } catch {
                        store.notice = (error as? VaultMoves.Failure)?.description ?? error.localizedDescription
                    }
                },
                findText: pane.findText,
                findCommand: pane.readerFind,
                // The page under the editor is not where the person is.
                onCursor: { if !pane.editing { pane.cursorLine = $0 } },
                onEdit: { line in
                    pane.cursorLine = line
                    model.focus(pane)
                    model.setEditing(true, in: pane)
                },
                onSection: { if !pane.editing { pane.section = $0 } },
                onView: { pane.readerView = $0 },
                active: !paused,
                onShown: { pane.readerCame() },
                shown: model.isShown)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let path = pane.path { Breadcrumb(path: path, model: model, onClose: onClose) }
            }
    }
}

/// The small button that closes one pane of a split window.
struct PaneCloseButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Close this pane (\(CommandTable.mac("view.split").key))")
            .accessibilityLabel("Close Pane")
    }
}

/// Calls [action] when a mouse button goes down inside this view's frame.
/// The view lies behind a pane, so the reader's web view and the editor
/// keep their clicks; a local monitor sees each click first.
struct PaneClicks: NSViewRepresentable {
    /// The buttons it hears: all of them, or only some.
    var buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    var action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.action = action
        context.coordinator.start(buttons)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { context.coordinator.action = action }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        var action: () -> Void = {}
        private var monitor: Any?

        func start(_ buttons: NSEvent.EventTypeMask) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
                // Local monitors run on the main thread, with the event loop.
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.clicked(event) }
                return event
            }
        }

        func clicked(_ event: NSEvent) {
            guard let view, let window = view.window, event.window === window else { return }
            if view.bounds.contains(view.convert(event.locationInWindow, from: nil)) { action() }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
