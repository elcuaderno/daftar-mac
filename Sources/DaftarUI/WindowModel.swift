import AppKit
import DaftarCore
import Observation
import SwiftUI
import Synchronization
import WebKit

/// What one window is showing, and where it has been.
@MainActor @Observable
final class WindowModel {
    /// What the detail column shows: a page, Today or the board, or else
    /// the note in [request]. A page shown, or put away, is a stop of the
    /// focused pane's history, unless Back or Forward brought it.
    var page: Page? {
        didSet {
            if let view = page?.taskView { taskView = view }
            if page != oldValue, !travelling { focused.visited(page: page) }
        }
    }
    /// Back or Forward is showing a stop: it is not a new one.
    @ObservationIgnored private var travelling = false
    var showsToday: Bool {
        get { page == .today }
        set { page = newValue ? .today : (page == .today ? nil : page) }
    }
    var showsBoard: Bool {
        get { page == .board }
        set { page = newValue ? .board : (page == .board ? nil : page) }
    }
    var showsDrill: Bool {
        get { page == .drill }
        set { page = newValue ? .drill : (page == .drill ? nil : page) }
    }
    var showsJobs: Bool {
        get { page == .jobs }
        set { page = newValue ? .jobs : (page == .jobs ? nil : page) }
    }
    /// How far down the Today page was scrolled, for when it is shown again; never written anywhere.
    @ObservationIgnored var todayScroll: CGFloat = 0
    /// The row of the Today page the keys act on (`TaskLists.Cursor`), and
    /// the place it had among the rows, for when it leaves the page.
    var todaySelected: String?
    @ObservationIgnored var todaySelectedAt = 0
    /// Counts the times the Today page's keys asked for quick add's field
    /// (N), and the times the field gave the keys back to the page (Escape).
    var todayAdd = 0
    var todayKeysBack = 0
    /// A field of the page (quick add's, a tracker's) has the keys: the page's key handler, which hears its keys first, leaves them to it.
    var todayTyping: Bool { !todayFields.isEmpty }
    @ObservationIgnored private var todayFields: Set<String> = []

    /// The field [name] of the Today page has the keys, or gave them back.
    func typing(_ on: Bool, in name: String) {
        if on { todayFields.insert(name) } else { todayFields.remove(name) }
    }
    /// The lists of Today shown whole, `Show all N`: Do today (`doToday`) and the groups of Slipped and waiting (`slipped`, `waiting`). Kept while the app runs.
    var todayWhole: Set<String> = []
    var showsReady: Bool {
        get { page == .ready }
        set { page = newValue ? .ready : (page == .ready ? nil : page) }
    }
    var showsWaiting: Bool {
        get { page == .waiting }
        set { page = newValue ? .waiting : (page == .waiting ? nil : page) }
    }
    /// The Tasks view shown last in the window, for Go to Tasks (⌘4): Ready the first time.
    @ObservationIgnored var taskView: TaskView = .ready
    var showsUpcoming: Bool {
        get { page == .upcoming }
        set { page = newValue ? .upcoming : (page == .upcoming ? nil : page) }
    }
    var showsEpics: Bool {
        get { page == .epics }
        set { page = newValue ? .epics : (page == .epics ? nil : page) }
    }
    /// A page, not a note, is on screen.
    var showsPage: Bool { page != nil }
    /// How the board is grouped and filtered. The model's and not the
    /// board view's, which is made again each time the board is shown.
    var board = BoardState()
    /// The vault [board] was read for, and what its file holds (`followBoard`).
    @ObservationIgnored var boardRoot: URL?
    @ObservationIgnored var boardKept: BoardState?
    /// Asks the board to put the keys in its filter field (⌘F while it is shown).
    var boardFind = 0
    /// The note panes: one, or two side by side after Split Right. The
    /// note, its mode and its history are each pane's own.
    private(set) var panes: [NotePane]
    /// The pane the commands, quick open, the history and the inspector act on.
    private(set) var focused: NotePane
    /// Neovim mode: only one pane edits at a time, so two Neovims never own
    /// the same file. `ContentView` follows the setting.
    @ObservationIgnored var oneEditor = false
    /// The window's tabs, of which this is one.
    @ObservationIgnored weak var tabs: WindowTabs?
    /// The tab's name while it is dragged, to another place or another window.
    @ObservationIgnored let tabID = UUID()
    /// The tab has been in front: its views are in the window from then on
    /// (`TabDetails`). A tab opened again behind the others has none yet.
    var wasShown = false
    /// What had the keys when the tab was left, for when it is shown again.
    @ObservationIgnored weak var responder: NSResponder?
    var isSplit: Bool { panes.count > 1 }

    init() {
        let pane = NotePane()
        // A new window or tab shows the home page: the first stop.
        pane.startAtHome()
        panes = [pane]
        focused = pane
    }

    var request: ReaderRequest? {
        get { focused.request }
        set { focused.request = newValue }
    }
    /// The focused note is open in the editor rather than the reader. A
    /// picture has no editor: it is always read.
    var editing: Bool {
        get { focused.editing && focused.canEdit }
        set { setEditing(newValue, in: focused) }
    }
    /// A picture file is on screen in the focused pane: View › Zoom acts on it.
    var showsImage: Bool { !showsPage && path.map(Vault.isImage) == true }
    /// A note, a base or a canvas is on screen: a file of text, which the
    /// commands that read, find, speak or print a note act on.
    var showsText: Bool { !showsPage && path != nil && !showsImage }

    /// View › Zoom In, Zoom Out, Zoom to Fit or Actual Size on the picture
    /// on screen: "in", "out", "fit" or "actual".
    func zoomImage(_ command: String) {
        guard showsImage, let view = readerView else { return }
        view.callAsyncJavaScript("return daftar.imageCommand(name)", arguments: ["name": command], in: nil, in: .page)
    }
    /// Go › Link Hints: the reader labels each link on screen with letters,
    /// and the letters typed open it (in a new tab with [newTab]); the
    /// reader's own keys are `f` and `F`. The page takes the keys for them.
    func linkHints(newTab: Bool) {
        guard showsText, !editing, let view = readerView else { return }
        view.window?.makeFirstResponder(view)
        view.callAsyncJavaScript("daftar.linkHints(newTab)", arguments: ["newTab": newTab], in: nil, in: .page)
    }
    /// The source line the focused pane's cursor is on.
    var cursorLine: Int? {
        get { focused.cursorLine }
        set { focused.cursorLine = newValue }
    }
    /// Where each note was being read, for the next time it opens: the
    /// store's, once the window shows (`ContentView`), kept across launches.
    @ObservationIgnored var places = PlaceBook() {
        didSet { for pane in panes { pane.places = places } }
    }
    /// The sidebar's search field; while it holds text the sidebar lists hits.
    var query = "" {
        didSet { if query != oldValue { searchSelected = 0 } }
    }
    /// The row of the sidebar's search the arrow keys chose, counted from the top (`SearchRows`).
    var searchSelected = 0
    /// Grows with each Return in the sidebar's search field: the chosen row opens,
    /// in a new tab when [searchSubmitInTab] (⌘Return).
    var searchSubmit = 0
    @ObservationIgnored var searchSubmitInTab = false
    /// How many rows the search lists now: where the arrow keys stop, and what VoiceOver is told.
    @ObservationIgnored var searchCount = 0
    /// Grows with each Search in Vault command, which puts the cursor in
    /// the sidebar's search field.
    var searchRequests = 0
    var quickOpen = false {
        didSet {
            if quickOpen { quickOpenRequests += 1 } else { stopHoldingKeys() }
        }
    }
    /// Grows with each ⌘P, so a press while the panel is open can refocus it.
    var quickOpenRequests = 0
    /// The switcher's text. It lives here, not in the panel, so the keys
    /// typed before the panel's field has the focus are kept in it.
    var switcherQuery = ""
    /// Return was pressed before the field had the focus.
    var switcherSubmit = false
    @ObservationIgnored var switcherFieldFocused = false
    @ObservationIgnored private var keyMonitor: Any?

    /// ⌘P. The panel is over the window in the next frame (`LauncherLayer`),
    /// and its field takes the keys as it comes. As a sheet it took about
    /// 300 ms to appear; the keys typed in that time went to the window
    /// behind it -- lost in the reader, typed into the note in the editor --
    /// and a fast "kub" was searched as "b". Until the field has the keys
    /// they are still held for it: letters go into its text, Escape closes
    /// it, Return opens the first result once there is one.
    func openSwitcher() {
        if palette { palette = false }
        // ⌘P again while the panel is open starts a new search there, as a
        // fresh panel would; the focus goes back to its field.
        if quickOpen {
            switcherQuery = ""
            quickOpen = true
            return
        }
        switcherQuery = ""
        switcherSubmit = false
        switcherFieldFocused = false
        quickOpen = true
        stopHoldingKeys()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors run on the main thread, with the event loop.
            nonisolated(unsafe) let event = event
            let held = MainActor.assumeIsolated { self?.hold(event) ?? .pass }
            return held == .pass ? event : nil
        }
    }

    enum Held { case pass, kept }

    private func hold(_ event: NSEvent) -> Held {
        guard quickOpen, !switcherFieldFocused else { return .pass }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) { return .pass }
        switch event.keyCode {
        case 53:
            quickOpen = false
        case 36, 76:
            switcherSubmit = true
        case 51:
            if !switcherQuery.isEmpty { switcherQuery.removeLast() }
        default:
            let text = event.characters ?? ""
            // Letters only: arrows and the function keys are in the private area.
            if !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }) {
                switcherQuery += text
            }
        }
        return .kept
    }

    func stopHoldingKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        switcherFieldFocused = false
    }
    /// ⇧⌘P, the command palette, and the commands used last, first.
    var palette = false {
        didSet {
            // One panel: the palette takes Quick Open's place, with a field of its own text.
            guard palette, !oldValue else { return }
            if quickOpen { quickOpen = false }
            switcherQuery = ""
        }
    }
    var recentCommands: [String] = []
    /// The graph of the open note and its neighbours.
    var graph = false
    /// ⌥⌘A: Apple Intelligence on the open note.
    var assistant = false
    /// The open note's history in the vault's repository.
    var history = false
    /// A pull stopped on a conflict: the files to resolve.
    var conflicts = false
    /// The vault's clone could run a program: may git run here?
    var gitTrust = false
    /// "Rename Tag…": the tag whose sheet is open.
    var tagRename: TagTarget?
    /// ⌘/, Help › Keyboard Shortcuts.
    var shortcuts = false
    /// ⌥⌘F, "Replace in Vault…": the folder it opens on.
    var vaultReplace: ReplaceTarget?
    /// "Rename Heading…": the heading whose sheet is open.
    var headingRename: HeadingTarget?
    /// "Set Icon…": the note or folder the icon picker is open on.
    var iconTarget: IconTarget?
    /// ⌃⌘T: the text the system's translation panel shows.
    var translation: String?

    /// The selection in the editor or the reader, or else the whole note,
    /// for the translation panel.
    func translate(store: VaultStore) {
        Task {
            if let selected = await Self.selectedText(), !selected.isEmpty {
                translation = selected
            } else if let path, showsText, let text = store.text(of: path) {
                translation = Self.withoutProperties(text)
            }
        }
    }

    /// A note's text without its properties block.
    static func withoutProperties(_ text: String) -> String {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) else {
            return text
        }
        return String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func selectedText() async -> String? {
        var view = NSApp.keyWindow?.firstResponder as? NSView
        if let text = view as? NSTextView {
            let range = text.selectedRange()
            return range.length > 0 ? (text.string as NSString).substring(with: range) : nil
        }
        while let current = view, !(current is WKWebView) { view = current.superview }
        guard let web = view as? WKWebView else { return nil }
        return try? await web.evaluateJavaScript("getSelection().toString()") as? String
    }
    /// Plan Day's sheet is up (`PlanDaySheet`).
    var planDay = false
    /// The guided review under way (`GuidedReviewView`), kept while a note
    /// opened from it is read; nil once it is finished or left.
    var lateReview: LateReview?
    /// The task whose edit form is open.
    var taskEdit: TaskRef?
    /// The task being cancelled, while its reason is asked for.
    var taskCancel: TaskCancel?
    /// The task going on hold, while who it waits for is asked.
    var taskWaiting: TaskWaiting?
    /// The task whose blocker is being picked.
    var blockerPick: BlockerPick?
    /// Where New Task puts the task, while its form is open.
    var taskNew: NewTask?
    /// The day the Weekly Review page's review is written on (`WeeklyReviewPage`).
    var reviewWeek: Day?
    /// After an extract: puts the new note's link where the selection was.
    @ObservationIgnored var extractReplace: ((String) -> Void)?
    var inspector = true
    /// The inspector as the window shows it: never on a page, and the
    /// person's choice for the notes. SwiftUI writes false when a page hides
    /// it, which is not the person closing it: kept, the inspector stayed
    /// shut on every note after Today, Review Cards or Job Search.
    var inspectorShown: Bool {
        get { inspector && !showsPage }
        set { if !showsPage { inspector = newValue } }
    }
    /// The terminal pane under the note.
    var terminal = false
    /// The Problems panel under the note (⇧⌘M, `ProblemsView.swift`).
    var problems = false
    @ObservationIgnored let terminalSession = TerminalSession()
    /// Set to select the text in the reader after a search hit opens.
    var findText: String? {
        get { focused.findText }
        set { focused.findText = newValue }
    }
    /// The file command whose sheet is open: a new note, a rename, a move.
    var fileAction: FileAction?
    /// The last Find command for the focused reader.
    var readerFind: ReaderFind {
        get { focused.readerFind }
        set { focused.readerFind = newValue }
    }
    /// The line of the heading the focused reader is in, for the outline.
    var section: Int? {
        get { focused.section }
        set { focused.section = newValue }
    }
    /// The focused reader's page, for read aloud and Export as PDF.
    var readerView: WKWebView? { focused.readerView }

    private(set) var recent: [String] = []

    var path: String? { request?.path }
    var canGoBack: Bool { focused.canGoBack }
    var canGoForward: Bool { focused.canGoForward }

    /// Opens a note in the focused pane, or in [pane].
    func open(_ path: String, heading: String? = nil, line: Int? = nil, in pane: NotePane? = nil, store: VaultStore) {
        guard Vault.opensInApp(path) else {
            if let url = store.url(of: path) { NSWorkspace.shared.openOutside(url) }
            return
        }
        (pane ?? focused).open(path, heading: heading, line: line)
        page = nil
        selectedFolder = nil
        recent.removeAll { $0 == path }
        recent.insert(path, at: 0)
        if recent.count > 30 { recent.removeLast() }
    }

    /// Move Note to Trash…, the tree's Move to Trash… and its Delete key
    /// (`docs/specs/redesign.md`, 13.6): a single note goes at once, with
    /// Undo; a folder, a file over 16 MB or a symbolic link keeps the question.
    func trash(_ path: String, store: VaultStore) {
        guard !store.readOnly else {
            store.notice = VaultStore.readOnlyNotice
            return
        }
        let file = store.url(of: path)
        let values = file.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]) }
        guard store.index.files.contains(path), values?.isSymbolicLink != true, (values?.fileSize ?? 0) <= TrashUndo.largest else {
            fileAction = .delete(path)
            return
        }
        Task {
            do {
                try await store.trashUndoably(path)
            } catch {
                store.report(error.localizedDescription, .failure)
            }
        }
    }

    /// The vault's `.daftar.toml` in the editor of the focused pane, at
    /// [line] when given: Open .daftar.toml of Settings and of an empty
    /// state. It is no note, so it is opened here and not by `open`, which
    /// shows any file but a note's in Finder.
    func openSettingsFile(line: Int? = nil, store: VaultStore) {
        guard store.hasSettingsFile else { return }
        focused.open(".daftar.toml", line: line)
        page = nil
        selectedFolder = nil
        editing = !store.readOnly
    }

    /// The open note read aloud, or the voice stopped.
    func readAloud() {
        guard let path, showsText, let view = readerView else { return }
        if editing { editing = false }
        ReadAloud.shared.toggle(path, in: view)
    }

    /// ⌥⇧⌘E: the open note as an A4 PDF, made by `daftar-cli export`, where
    /// the person chooses. The editor saves first, as the command reads the file.
    /// The panel asks for a table of contents and a landscape page, set from
    /// `export.contents` and `export.landscape`, and keeps the choice there.
    func exportPDF(store: VaultStore) {
        guard let path, showsText, Vault.isNote(path), let vault = store.root,
            let window = readerView?.window ?? NSApp.keyWindow
        else { return }
        guard let cli = PDFExport.cli() else {
            store.notice = "Export as PDF runs daftar-cli, which is neither beside Daftar nor on $PATH: brew install elcuaderno/tap/daftar-cli."
            return
        }
        let settings = store.settings
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = Vault.title(of: path) + ".pdf"
        let contents = NSButton(checkboxWithTitle: "Table of contents", target: nil, action: nil)
        contents.state = settings.exportContents ? .on : .off
        contents.toolTip = "The headings, each with its page, before the note"
        let landscape = NSButton(checkboxWithTitle: "Landscape", target: nil, action: nil)
        landscape.state = settings.exportLandscape ? .on : .off
        landscape.toolTip = "The page on its side, for a screen or a projector"
        let options = NSStackView(views: [contents, landscape])
        options.orientation = .horizontal
        options.spacing = 20
        options.edgeInsets = NSEdgeInsets(top: 8, left: 20, bottom: 8, right: 20)
        panel.accessoryView = options
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let output = panel.url else { return }
            let chosen = PDFExport.Options(contents: contents.state == .on, landscape: landscape.state == .on)
            if settings.exportContents != chosen.contents { settings.exportContents = chosen.contents }
            if settings.exportLandscape != chosen.landscape { settings.exportLandscape = chosen.landscape }
            Task { @MainActor in
                await store.flushEditors()
                if let failure = await PDFExport.run(cli: cli, vault: vault, note: path, output: output, options: chosen) {
                    store.notice = failure
                } else {
                    store.notice = "Saved \(output.lastPathComponent)."
                }
            }
        }
    }

    /// The periodic note of [day]'s period, made when it is not there yet.
    /// The open note's tasks sorted as the vault's Task Sorter plugin does:
    /// in the editor as a step to undo, else in the file.
    func sortTasks(store: VaultStore) {
        guard let path, showsText else { return }
        if editing {
            NSApp.sendAction(#selector(NoteTextView.sortTasks(_:)), to: nil, from: nil)
        } else if !store.sortTasks(path) {
            store.notice = "The tasks are in order already."
        }
    }

    /// New Task's form: for the note on screen, in the section the cursor
    /// is in; with no note, for the scratchpad when it is there. [text]
    /// fills the form's text (New Daftar Task from another app).
    func newTask(store: VaultStore, text: String = "") {
        // A new task is a write: a read-only vault says why there is no form.
        guard !store.readOnly else { return store.notice = VaultStore.readOnlyNotice }
        if let path, showsText, Vault.isNote(path) {
            let headings = Sections.headings(in: store.text(of: path) ?? "")
            let heading = cursorLine.flatMap { Sections.heading(at: $0, in: headings) }.map { headings[$0].line }
            taskNew = NewTask(path: path, headingLine: heading, text: text)
        } else {
            let scratchpad = store.scratchpadPath
            let found = store.index.files.first { Slugs.fold($0) == Slugs.fold(scratchpad) }
            taskNew = NewTask(path: found ?? "", headingLine: nil, text: text)
        }
    }

    func openPeriodicNote(for day: Day = .today(), store: VaultStore) {
        do {
            open(try store.periodicNote(for: day), store: store)
        } catch {
            store.notice = (error as? VaultMoves.Failure)?.description ?? error.localizedDescription
        }
    }

    /// ⌥⌘S: the scratchpad, the vault's one inbox note, made when it is not
    /// there yet, in the editor with the cursor at its end. Opening it
    /// writes nothing into it.
    func openScratchpad(store: VaultStore) {
        do {
            let path = try store.scratchpad()
            let last = (store.text(of: path) ?? "").utf8.count { $0 == 10 }
            open(path, line: last, store: store)
            // A read-only vault's scratchpad is read, not written.
            if !store.readOnly { editing = true }
        } catch {
            store.notice = "The scratchpad could not be made: " + ((error as? VaultMoves.Failure)?.description ?? error.localizedDescription)
        }
    }

    /// The periodic note nearest to the open one in the direction of [step], when there is one.
    func periodicNeighbour(_ step: Int, store: VaultStore) -> String? {
        guard !showsPage, let path else { return nil }
        return store.periodic.nearest(store.index.files, from: path, step: step)
    }

    func goBack() { show(focused.goBack()) }

    func goForward() { show(focused.goForward()) }

    /// The stops Back and Forward lead to, the nearest first, for the
    /// toolbar buttons' menus.
    var backStops: [Stop] { focused.history.backList }
    var forwardStops: [Stop] { focused.history.forwardList }

    /// Straight to a stop of [backStops] or [forwardStops].
    func jump(back place: Int) { show(focused.jump(back: place)) }

    func jump(forward place: Int) { show(focused.jump(forward: place)) }

    /// The stop the focused pane went to: its page, or the pane itself.
    private func show(_ stop: Stop?) {
        guard let stop else { return }
        travelling = true
        defer { travelling = false }
        if case .page(let page) = stop { self.page = page } else { page = nil }
    }

    /// The tab was made on a note or a page and shown only then: the home
    /// page it started with is no stop of its history.
    func startHere() { focused.startHere() }

    /// The home page in the focused pane, in place of a note or a page.
    func goHome() {
        focused.goHome()
        page = nil
    }

    /// The focused pane already shows the home page.
    var showsHome: Bool { !showsPage && path == nil }

    // MARK: Split

    /// The pane that has the focus from now on.
    func focus(_ pane: NotePane) {
        guard focused !== pane, panes.contains(where: { $0 === pane }) else { return }
        focused = pane
    }

    /// The pane beside [pane], when the window is split.
    func other(than pane: NotePane) -> NotePane? { panes.first { $0 !== pane } }

    /// View › Split Right: a second pane beside the focused one, on the same
    /// note in the reader, with the focus; or, when split, back to one pane.
    func toggleSplit() {
        if isSplit { closeSplit() } else { split() }
    }

    @discardableResult func split() -> NotePane {
        if let other = other(than: focused) { return other }
        let pane = NotePane()
        pane.places = places
        if let request = focused.request { pane.show(request) } else { pane.startAtHome() }
        // A page is put away in the pane it was opened in, before the focus goes.
        page = nil
        panes.append(pane)
        focused = pane
        return pane
    }

    /// One pane again: the focused one stays, with its note and history.
    func closeSplit() {
        panes = [focused]
    }

    /// Closes [pane]'s side of the split; the other one stays.
    func close(_ pane: NotePane) {
        guard isSplit else { return }
        panes.removeAll { $0 === pane }
        focused = panes[0]
    }

    /// ⌥-click: a link opens in the other pane, which a split makes when
    /// there is none. The focus stays where the click was.
    func openInOtherPane(_ path: String, heading: String? = nil, from pane: NotePane? = nil, store: VaultStore) {
        let from = pane ?? focused
        let target = other(than: from) ?? {
            let made = split()
            focused = from
            return made
        }()
        open(path, heading: heading, in: target, store: store)
    }

    /// Reader or editor in [pane]. In Neovim mode a pane that starts editing
    /// sends the other one back to the reader.
    func setEditing(_ editing: Bool, in pane: NotePane) {
        if editing, !pane.canEdit { return }
        if editing, oneEditor {
            for other in panes where other !== pane && other.editing { other.editing = false }
        }
        pane.editing = editing
    }

    /// `daftar://open?path=Folder/Note.md[&line=12][&mode=edit]`, which the
    /// notifications use, `daftar://open?path=<place>` (`docs/specs/redesign.md`,
    /// 3.7: `today`, `upcoming`, `tasks`, `board`, `review-cards`, the old
    /// `jobs` and `drill` too), `daftar://terminal`, and
    /// `daftar://new-task?text=…` (New Daftar Task from another app), which only fills the form.
    func handle(_ url: URL, store: VaultStore) {
        guard url.scheme == "daftar" else { return }
        if url.host == "terminal" {
            terminal = true
            return
        }
        if let text = SendToDaftar.newTaskText(url) {
            newTask(store: store, text: text)
            return
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard url.host == "open", let path = items.first(where: { $0.name == "path" })?.value else { return }
        if let place = Destination(id: path) {
            open(place, store: store)
            return
        }
        // A word with no `.` or `/` that is no file of the vault names a place no app has.
        if !path.contains("."), !path.contains("/"), !store.index.files.contains(path) {
            store.notice = Destination.unknown(path)
            return
        }
        // `&line=12`, zero-based as the index counts: the task a row of the menu bar was.
        open(path, line: items.first { $0.name == "line" }?.value.flatMap(Int.init), store: store)
        editing = items.contains { $0.name == "mode" && $0.value == "edit" }
    }

    /// A place, as its key, its sidebar row and its link open it. A place the
    /// Mac has not built yet opens Today and says so.
    func open(_ place: Destination, store: VaultStore) {
        guard place.isBuilt(on: .mac, CommandTable.shipped) else {
            page = .today
            store.notice = place.notBuilt(app: "macOS")
            return
        }
        switch place {
        case .tasks: page = Page(taskView)
        case .weeklyReview: openWeeklyReview(store: store)
        default: if let page = Page(place) { self.page = page }
        }
    }

    func searchTag(_ tag: String) {
        query = "#" + tag
    }

    /// Edit › Find: the editor's own find bar, or the reader's; on the board, its filter field.
    func find(_ action: NSTextFinder.Action) {
        if showsBoard {
            if action == .showFindInterface { boardFind += 1 }
            return
        }
        guard showsText else { return }
        if editing {
            let item = NSMenuItem()
            item.tag = action.rawValue
            NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: item)
        } else {
            let kind: ReaderFind.Action = switch action {
            case .nextMatch: .next
            case .previousMatch: .previous
            default: .open
            }
            readerFind = ReaderFind(action: kind, count: readerFind.count + 1)
        }
    }

    /// The folder chosen last in the sidebar's tree, until a note is opened.
    var selectedFolder: String?
    /// The folder a new note goes in (`docs/specs/redesign.md`, 10.1): the
    /// folder chosen in the tree, else the open note's, else the vault's root.
    var currentFolder: String {
        if let selectedFolder { return selectedFolder }
        guard let path, !showsPage else { return "" }
        return path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// After files moved: the note on screen, the history and the recent
    /// list follow them.
    func follow(_ moves: [String: String]) {
        for pane in panes { pane.follow(moves) }
        recent = recent.map { moves[$0] ?? $0 }
    }

    /// A move or a delete, made in this window or another one.
    func follow(_ change: VaultChange) {
        switch change {
        case .moved(let moves, _): follow(moves)
        case .deleted(let path): forget(path)
        }
    }

    /// After a delete: a note that is gone is no longer shown.
    func forget(_ path: String) {
        let gone = { (other: String) in other == path || other.hasPrefix(path + "/") }
        for pane in panes { pane.forget(where: gone) }
        recent.removeAll(where: gone)
    }
}

/// A Find command for the page.
struct ReaderFind: Equatable {
    enum Action: String { case none, open, next, previous }
    var action: Action
    var count: Int
}

/// A tag to rename, everywhere in the vault.
struct TagTarget: Identifiable, Equatable {
    var tag: String
    var id: String { tag }
}

/// Where "Replace in Vault" looks first: a folder, or "" for the whole vault.
struct ReplaceTarget: Identifiable, Equatable {
    var folder: String
    var id: String { folder }
}

/// A file command, and the file or folder it acts on.
enum FileAction: Identifiable, Equatable {
    /// A new note in [folder], named [name] and starting with [text] when they are not empty.
    case newNote(folder: String, name: String = "", text: String = "")
    case newFolder(parent: String)
    case rename(String)
    case move(String)
    case delete(String)
    /// The editor's selection, to become a note of its own.
    case extract(folder: String, text: String)

    var id: String {
        switch self {
        case .newNote(let folder, let name, let text): "note:\(folder):\(name):\(text.hashValue)"
        case .newFolder(let parent): "folder:" + parent
        case .rename(let path): "rename:" + path
        case .move(let path): "move:" + path
        case .delete(let path): "delete:" + path
        case .extract(let folder, let text): "extract:\(folder):\(text.hashValue)"
        }
    }
}

/// The colours of Daftar on the phone, by naz's and Daylight's: the chosen palettes change them (`NSPalette.choose`).
enum Palette {
    static let accent = color(dark: 0xFFB040, light: 0xA85200)
    static let link = color(dark: 0x80E5FF, light: 0x00707A)
    static let red = color(dark: 0xFF7088, light: 0xC01030)
    static let blue = color(dark: 0x40D0FF, light: 0x0070A0)
    static let green = color(dark: 0x20FFA0, light: 0x0A7A48)
    static let muted = color(dark: 0xA8A8A0, light: 0x6A6A62)
    static let yellow = color(dark: 0xF0E890, light: 0x8A6A00)
    static let mint = color(dark: 0xB8FFD0, light: 0x0A7A48)
    static let purple = color(dark: 0xF0A0F0, light: 0x8040A0)
    static let pink = color(dark: 0xFF69B4, light: 0xB02A70)
    static let chartreuse = color(dark: 0xA0FF40, light: 0x5A7A00)
    static let background = color(dark: 0x323232, light: 0xFAF9F5)
    static let panel = color(dark: 0x282826, light: 0xEFEDE6)
    /// Secondary text: the muted grey, a tone darker on light, so it reads
    /// at 4.5:1 or more on the paper, the panels and the window
    /// (`ContrastTests`); the system's `.secondary` was 3.9:1 on light.
    static let secondaryText = Color(nsColor: NSPalette.secondaryText)
    /// A hint that may fade (a key's legend, a folder beside a name): 3:1 or
    /// more, where the system's `.tertiary` was under 2:1.
    static let faintText = Color(nsColor: NSPalette.faintText)
    /// What is drawn on a fill of the palette (`NSPalette.onFill`).
    static let onFill = Color(nsColor: NSPalette.onFill)

    static let aqua = color(dark: 0x80E5FF, light: 0x00707A)

    /// A colour of the palette by name, as `NSPalette.named` has them.
    static func named(_ name: String) -> Color { Color(nsColor: NSPalette.named(name)) }

    /// The heading colours of the reader, for the outline.
    static func heading(_ level: Int) -> Color { Color(nsColor: NSPalette.heading(level)) }

    private static func color(dark: UInt32, light: UInt32) -> Color { Color(nsColor: NSPalette.dynamic(dark: dark, light: light)) }
}

/// The same palette for AppKit: the editor's text attributes. The markdown
/// roles are naz's `@markup.*` groups (`Markup.kt` on the phone).
enum NSPalette {
    static let text = dynamic(dark: 0xF5F5F0, light: 0x2A2A28)
    /// The marks of the markup, a rule, a strike line: under 3:1, so never for words.
    static let faint = dynamic(Grey.faint)
    /// A closed task's drawn box, the reader's `--done-color`. Its words are
    /// in `secondaryText`: on dark this grey is under 3:1.
    static let done = dynamic(dark: 0x707080, light: 0x6A6A62)
    static let muted = dynamic(dark: 0xA8A8A0, light: 0x6A6A62)
    static let secondaryText = dynamic(Grey.secondaryText)
    static let faintText = dynamic(Grey.faintText)
    /// Words and symbols on a fill of any colour of the palette: the dark
    /// theme's colours are light, so white did not read on them.
    static let onFill = dynamic(dark: 0x282826, light: 0xFFFFFF)
    static let background = dynamic(dark: 0x323232, light: 0xFAF9F5)
    static let panel = dynamic(dark: 0x282826, light: 0xEFEDE6)
    static let accent = dynamic(dark: 0xFFB040, light: 0xA85200)
    /// The cursor: the text's own colour, as Neovim's reverse video has it,
    /// so that it is like none of the colours of the markup and of code.
    static let cursor = text
    static let heading1 = dynamic(dark: 0xFFE0A0, light: 0xA85200)
    static let strong = dynamic(dark: 0xFFB070, light: 0xA85200)
    static let italic = dynamic(dark: 0xB8FFD0, light: 0x0A7A48)
    static let raw = dynamic(dark: 0xFFD850, light: 0x8A6A00)
    static let link = dynamic(dark: 0x80E5FF, light: 0x00707A)
    static let quote = dynamic(dark: 0xFFB040, light: 0xA85200)
    static let blue = dynamic(dark: 0x40D0FF, light: 0x0070A0)
    static let purple = dynamic(dark: 0xF0A0F0, light: 0x8040A0)
    static let highlightBackground = dynamic(dark: 0xF0E890, light: 0x8A6A00)
    static let highlightText = dynamic(dark: 0x323232, light: 0xFAF9F5)
    static let red = dynamic(dark: 0xFF7088, light: 0xC01030)
    static let selection = dynamic(dark: 0x4A4A4A, light: 0xD8D5CC)
    static let pink = dynamic(dark: 0xFF69B4, light: 0xB02A70)
    /// `**` and `*` on a highlight: the text colour, dimmed.
    static let markOnHighlight = dynamic(dark: 0xF5F5F0, light: 0x2A2A28, alpha: 0.4)
    static let chartreuse = dynamic(dark: 0xA0FF40, light: 0x5A7A00)
    static let green = dynamic(dark: 0x20FFA0, light: 0x0A7A48)
    static let vividYellow = dynamic(dark: 0xFFE040, light: 0x8A6A00)
    static let yellow = dynamic(dark: 0xF0E890, light: 0x8A6A00)
    static let mint = dynamic(dark: 0xB8FFD0, light: 0x0A7A48)
    static let warmGrey = dynamic(dark: 0xB09070, light: 0x7A5A3A)

    /// The colours of code, the reader's `--code-…`: one object each, so an
    /// editor can see that a letter has its colour already.
    static func code(_ role: CodeColours.Role) -> NSColor { codeRoles[role] ?? text }
    private static let codeRoles: [CodeColours.Role: NSColor] = [
        .keyword: dynamic(dark: 0x80E5FF, light: 0x00707A), .string: dynamic(dark: 0xA0FF40, light: 0x527000),
        .literal: dynamic(dark: 0xF0A0F0, light: 0x8040A0), .comment: dynamic(dark: 0xA8A8A0, light: 0x6A6A62),
        .key: dynamic(dark: 0xFFB040, light: 0xA85200), .punctuation: dynamic(dark: 0xD0D0D0, light: 0x6A6A62),
        .deletion: dynamic(dark: 0xFF7088, light: 0xC01030),
    ]

    /// The colours of the palette as pairs, so a tint can be made of each.
    private static let pairs: [String: (UInt32, UInt32)] = [
        "orange": (0xFFB040, 0xA85200), "aqua": (0x80E5FF, 0x00707A), "pink": (0xFF69B4, 0xB02A70),
        "purple": (0xF0A0F0, 0x8040A0), "chartreuse": (0xA0FF40, 0x5A7A00), "blue": (0x40D0FF, 0x0070A0),
        "green": (0x20FFA0, 0x0A7A48), "vividYellow": (0xFFE040, 0x8A6A00), "red": (0xFF7088, 0xC01030),
        "yellow": (0xF0E890, 0x8A6A00), "mint": (0xB8FFD0, 0x0A7A48), "warmGrey": (0xB09070, 0x7A5A3A),
        "grey": (0xA8A8A0, 0x6A6A62),
    ]

    static func named(_ name: String, alpha: CGFloat = 1) -> NSColor {
        let pair = pairs[name] ?? pairs["orange"]!
        return dynamic(dark: pair.0, light: pair.1, alpha: alpha)
    }

    /// A tag's colour: the same one the reader gives it (`hue` in reader.js).
    static func tagColor(_ tag: String) -> String {
        let order = ["orange", "aqua", "pink", "purple", "chartreuse", "blue", "green", "vividYellow", "red"]
        var hash: UInt32 = 0
        for scalar in tag.unicodeScalars { hash = hash &* 31 &+ scalar.value }
        return order[Int(hash % UInt32(order.count))]
    }

    /// A highlight's colour from the circle at its start, as Obsidian has it.
    static func highlightColor(_ emoji: String) -> String {
        ["🔴": "red", "🟠": "orange", "🟡": "vividYellow", "🟢": "green", "🔵": "blue", "🟣": "purple"][emoji] ?? "vividYellow"
    }

    /// A callout kind's colour, as the reader has it.
    static func calloutColor(_ kind: String) -> String {
        switch kind.lowercased() {
        case "warning", "caution", "attention": "orange"
        case "danger", "error", "bug", "failure", "fail", "missing": "red"
        case "success", "check", "done": "green"
        case "tip", "hint", "important": "chartreuse"
        case "todo": "vividYellow"
        case "question", "help", "faq": "yellow"
        case "abstract", "summary", "tldr": "mint"
        case "example": "purple"
        case "quote", "cite": "warmGrey"
        case "figure": "pink"
        case "read": "aqua"
        default: "blue"
        }
    }

    /// A code block's language colour, as the reader has it.
    static func languageColor(_ language: String) -> String {
        switch language.lowercased() {
        case "go", "dockerfile": "aqua"
        case "python", "py", "javascript", "js": "vividYellow"
        case "bash", "sh", "shell", "zsh", "fish": "chartreuse"
        case "yaml", "yml", "toml", "css": "pink"
        case "sql", "hcl", "terraform", "kotlin": "purple"
        case "c", "cpp", "typescript", "ts", "powershell", "lua", "nix": "blue"
        case "java", "ruby": "red"
        case "diff": "green"
        case "markdown", "md", "text", "": "grey"
        default: "orange"
        }
    }

    /// The title and the first level have a colour; the levels under it are
    /// in the text's, and the sixth in the grey that still reads.
    static func heading(_ level: Int) -> NSColor {
        switch level {
        case 1: heading1
        case 2...5: text
        default: muted
        }
    }

    /// The chosen palettes (`appearance.dark_palette`, `appearance.light_palette`), each
    /// by its place in its `allCases`. Set on the main thread by
    /// `AppSettings.applyPalette`, read when a colour is drawn, on any thread.
    private static let darkChoice = Atomic(0), lightChoice = Atomic(0)

    /// Takes the palettes; false when they are the ones in use.
    static func choose(light: AppSettings.LightPalette, dark: AppSettings.DarkPalette) -> Bool {
        let light = AppSettings.LightPalette.allCases.firstIndex(of: light)!, dark = AppSettings.DarkPalette.allCases.firstIndex(of: dark)!
        let wasLight = lightChoice.exchange(light, ordering: .relaxed), wasDark = darkChoice.exchange(dark, ordering: .relaxed)
        return wasLight != light || wasDark != dark
    }

    /// The themes this build carries: `Resources/palettes.json`.
    static let table: PaletteTable = {
        guard let folder = Resources.folder, let data = try? Data(contentsOf: folder.appending(path: "Resources/palettes.json")),
            let table = try? PaletteTable(json: data)
        else { preconditionFailure("Resources/palettes.json is not in the app's bundle") }
        return table
    }()

    /// The theme over the base palette; nil for Daylight, naz and naz soft.
    static func theme(light: AppSettings.LightPalette, dark: AppSettings.DarkPalette, isDark: Bool) -> PaletteTable.Theme? {
        isDark ? darkThemes[AppSettings.DarkPalette.allCases.firstIndex(of: dark)!] : lightThemes[AppSettings.LightPalette.allCases.firstIndex(of: light)!]
    }
    private static let darkThemes = AppSettings.DarkPalette.allCases.map { table.dark[$0.rawValue] }
    private static let lightThemes = AppSettings.LightPalette.allCases.map { table.light[$0.rawValue] }
    private static let softChoice = AppSettings.DarkPalette.allCases.firstIndex(of: .soft)!

    /// A colour of naz as the chosen dark palette has it, and one of Daylight as the light one has it.
    private static func inDark(_ value: UInt32) -> UInt32 {
        let choice = darkChoice.load(ordering: .relaxed)
        return choice == softChoice ? SoftPalette.soften(value) : darkThemes[choice]?.color(value) ?? value
    }
    private static func inLight(_ value: UInt32) -> UInt32 { lightThemes[lightChoice.load(ordering: .relaxed)]?.color(value) ?? value }

    /// A grey, and a stronger one for Increase Contrast.
    struct Grey {
        var dark: UInt32, light: UInt32, strongDark: UInt32, strongLight: UInt32

        static let faint = Grey(dark: 0x707080, light: 0x9A9A92, strongDark: 0xA0A0AC, strongLight: 0x6A6A62)
        static let secondaryText = Grey(dark: 0xA8A8A0, light: 0x64645D, strongDark: 0xD8D8D0, strongLight: 0x3E3E3A)
        static let faintText = Grey(dark: 0x8E8E9C, light: 0x7E7E76, strongDark: 0xA8A8A0, strongLight: 0x64645D)

        func value(in appearance: NSAppearance.Name?) -> UInt32 {
            switch appearance {
            case .darkAqua: NSPalette.inDark(dark)
            case .accessibilityHighContrastDarkAqua: strongDark
            case .accessibilityHighContrastAqua: strongLight
            default: NSPalette.inLight(light)
            }
        }
    }

    static func dynamic(_ grey: Grey) -> NSColor {
        NSColor(name: nil) { appearance in
            rgb(grey.value(in: appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])), alpha: 1)
        }
    }

    static func dynamic(dark: UInt32, light: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return rgb(isDark ? inDark(dark) : inLight(light), alpha: alpha)
        }
    }

    static func rgb(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }
}

/// A page the detail column shows in place of a note. Its raw value is kept
/// in `tabs-<hash>.json`, so `drill` and `jobs` stay as they were written.
enum Page: String, Hashable {
    case today, board
    /// The next seven days (`UpcomingView`).
    case upcoming
    /// Review Cards: the drill cards due (`DrillView`).
    case drill
    /// The job search's board (`JobBoardView`).
    case jobs
    /// The tasks to do now and the tasks waiting on someone (`WorkListView`).
    case ready, waiting
    /// The epics on a board (`EpicsBoardView`).
    case epics
    /// The inbox note's items (`InboxView`).
    case inbox
    /// This week's review and the Review Cards that are due (`ReviewView`).
    case review
    /// The notes changed since they were last read (`UpdatesView`).
    case updates
    /// A week's review, the note or its preview (`WeeklyReviewPage`).
    case weeklyReview
    /// The day's logs (`TrackersView`).
    case trackers
    /// What expires and what comes each year (`DatesAheadView`).
    case datesAhead = "dates-ahead"
    /// The shopping list (`ShoppingListView`).
    case shopping
    /// Review Late Tasks: one at a time, then the week ahead (`GuidedReviewView`).
    case lateReview = "review-late"

    /// The page a place opens, when it is a page.
    init?(_ destination: Destination) {
        switch destination {
        case .inbox: self = .inbox
        case .review: self = .review
        case .updates: self = .updates
        case .today: self = .today
        case .upcoming: self = .upcoming
        case .ready: self = .ready
        case .waiting: self = .waiting
        case .board: self = .board
        case .epics: self = .epics
        case .jobSearch: self = .jobs
        case .reviewCards: self = .drill
        case .trackers: self = .trackers
        case .datesAhead: self = .datesAhead
        case .shopping: self = .shopping
        default: return nil
        }
    }

    /// The Tasks view the page is, when it is one.
    var taskView: TaskView? {
        switch self {
        case .ready: .ready
        case .waiting: .waiting
        case .board: .board
        case .epics: .epics
        default: nil
        }
    }

    init(_ view: TaskView) {
        switch view {
        case .ready: self = .ready
        case .waiting: self = .waiting
        case .board: self = .board
        case .epics: self = .epics
        }
    }

    /// The page's name, as its tab, its header and the sidebar have it.
    var title: String {
        switch self {
        case .today: "Today"
        case .board: "Board"
        case .upcoming: "Upcoming"
        case .drill: "Review Cards"
        case .jobs: "Job Search"
        case .ready: "Ready"
        case .waiting: "Waiting"
        case .epics: "Epics"
        case .inbox: "Inbox"
        case .review: "Review"
        case .updates: "Updates"
        case .weeklyReview: "Weekly Review"
        case .trackers: "Trackers"
        case .datesAhead: "Dates Ahead"
        case .shopping: "Shopping List"
        case .lateReview: "Review Late Tasks"
        }
    }

    /// The page's SF Symbol, the icon table's (`docs/specs/redesign.md`, 11.3).
    var symbol: String {
        switch self {
        case .today: "checkmark.circle"
        case .board: "checklist"
        case .upcoming: "calendar"
        case .drill: "rectangle.on.rectangle.angled"
        case .jobs: "briefcase"
        case .ready: "checkmark.seal"
        case .waiting: "person.crop.circle.badge.clock"
        case .epics: "flag.2.crossed"
        case .inbox: "tray"
        case .review: "rectangle.on.rectangle.angled"
        case .updates: "sparkles"
        case .weeklyReview: "calendar.badge.checkmark"
        case .trackers: "chart.line.uptrend.xyaxis"
        case .datesAhead: "calendar.badge.exclamationmark"
        case .shopping: "cart"
        case .lateReview: "hourglass"
        }
    }
}
