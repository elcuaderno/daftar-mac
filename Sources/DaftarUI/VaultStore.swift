import AppKit
import DaftarCore
import Foundation
import Observation

/// The open vault: its index, kept in step with the files, and the edits and
/// syncs the app makes to it. One per app; each window reads it.
@MainActor @Observable
final class VaultStore {
    private(set) var root: URL?
    private(set) var index = VaultIndex() {
        didSet {
            indexGeneration += 1
            // The rules given only a symbol (a tick, `isOpen`) follow the open vault's statuses.
            if index.statuses != oldValue.statuses { TaskStatuses.current = index.statuses }
        }
    }
    /// Grows with every change to the index, so a slow update can tell that
    /// the index moved on while it read the files.
    @ObservationIgnored private(set) var indexGeneration = 0
    /// The Iconic plugin's icons and colours for the tree.
    private(set) var iconic = Iconic()
    /// The vault says its notes open with their sections folded (`reader.folded` in `.daftar.toml`).
    private(set) var vaultFolds = false
    /// A note opens with its sections folded: the app's setting, or the vault's word.
    var foldsSections: Bool {
        switch settings.foldSections {
        case .always: true
        case .never: false
        case .vault: vaultFolds
        }
    }

    /// Whether the note at [path] opens folded: as `foldsSections`, with the
    /// nearest folder's `folded` over the vault's `reader.folded`.
    func foldsSections(_ path: String) -> Bool {
        guard settings.foldSections == .vault else { return foldsSections }
        return settings.folderRules.rule(for: path).folded ?? vaultFolds
    }
    /// Obsidian's excluded files and the files for AI agents (`files.hidden`):
    /// what the lists leave out, always, as Spotlight does.
    private(set) var hidden = ExcludedFiles()
    /// What the tree, search, the switcher and the graph leave out now:
    /// [hidden], or nothing while Show Hidden Files is on.
    private(set) var excluded = ExcludedFiles()
    /// Obsidian's bookmarks, the same file both apps read and write.
    private(set) var bookmarks = Bookmarks()
    /// The Daily notes plugin's series, which may be of weeks or months.
    private(set) var periodic = PeriodicNotes(DailyNotes())
    /// The Templates plugin's folder and formats.
    private(set) var templates = Templates()
    /// The Beautitab plugin's settings, for the home page.
    private(set) var beautitab = Beautitab()
    /// The drill cards and their reviews, read off the main thread (`DrillDeck`).
    let drill = DrillDeck()
    private(set) var loading = false
    /// Grows each time the index changes, so a view can follow it cheaply.
    private(set) var revision = 0
    /// Paths that changed in the last update, for a reader showing one of them.
    private(set) var lastChanged: Set<String> = []

    private(set) var syncing = false
    private(set) var lastSync: Date?
    private(set) var syncError: String?
    private(set) var isRepository = false
    /// What the vault's clone has that could run a program, while the
    /// person has not said yes to it (`GitTrust`): no git runs here until
    /// then, and [isRepository] is false.
    private(set) var gitWaits: [GitTrust.Item] = [] {
        didSet {
            guard let root else { return }
            DaftarCLI.withoutGit.withLock { if gitWaits.isEmpty { _ = $0.remove(root.path) } else { $0.insert(root.path) } }
        }
    }
    /// The question about [gitWaits] is open, for the window in front to show.
    var gitAsked = false
    @ObservationIgnored private var gitTrust: GitTrust.Book?
    /// The branch and how it stands, refreshed after each sync and file change.
    private(set) var gitStatus: Git.Status?
    /// A pull's rebase stopped on a conflict and is still open, or the
    /// changes a pull kept aside did not fit ([unstashing]). No sync runs
    /// until the person resolves it or aborts it.
    private(set) var rebasing = false
    /// The stop is not a rebase: the pull is done, and the changes not yet
    /// committed left conflict marks. There is nothing to abort.
    private(set) var unstashing = false
    /// The files the open rebase stopped on.
    private(set) var conflicts: [Git.Conflicted] = []
    /// Grows each time a sync finds the rebase open, so the window in front
    /// shows the conflicts.
    private(set) var conflictStops = 0

    /// The vault is a read-only clone on this computer (`daftar.readonly`
    /// in the clone's own git config): the app pulls and never writes.
    private(set) var readOnly = false
    /// What the vault says about itself in its `.daftar.toml`.
    private(set) var vaultSettings = VaultSettings()
    /// Nothing here sends a note's text to a model: the vault refuses
    /// agents in a read-only clone (`agents.read_only_clones = false`).
    var refusesAgents: Bool { vaultSettings.refusesAgents(readOnly: readOnly) }
    static let agentsRefused = "This vault is not open to agents in a read-only clone (agents.read_only_clones in .daftar.toml)."
    static let readOnlyNotice = "This vault is read-only."
    /// The remote refused the last push because this computer's key cannot
    /// write: the notice and the sync menu offer to make the vault read-only.
    private(set) var pushRefused = false

    /// A message the window shows once, then clears: an edit that failed,
    /// or one that was made and can be taken back. Set as a plain text,
    /// its kind is read from its words (`NoticeKind.read`) and it offers
    /// nothing; `report` names both. The same text set again keeps the kind
    /// and the offer it has.
    var notice: String? {
        didSet {
            if notice != nil { noticeCount += 1 }
            guard notice != oldValue else { return }
            noticeKind = NoticeKind.read(notice)
            noticeOffer = nil
        }
    }
    /// Whether the notice says something, something done, or something not done.
    private(set) var noticeKind = NoticeKind.info
    /// What the notice offers to do, beside saying something.
    var noticeOffer: NoticeOffer?
    /// Grows with each notice, so the same words said twice are shown for
    /// their whole time again.
    private(set) var noticeCount = 0

    enum NoticeOffer: Equatable {
        /// After a push the remote refused for a read-only key.
        case makeReadOnly
        /// After an edit made outside an editor: `undoLastEdit`.
        case undo

        /// How long such a notice is given (`NoticeKind.seconds`).
        var weight: NoticeKind.Offer { self == .undo ? .undo : .choice }
    }

    /// Says [text] as a notice of [kind], with what it offers.
    func report(_ text: String, _ kind: NoticeKind, offer: NoticeOffer? = nil) {
        notice = text
        noticeKind = kind
        noticeOffer = offer
    }

    /// The edits made outside an editor that can still be taken back, the
    /// last one last: `undoLastEdit` takes that one. Emptied when the vault
    /// is left.
    private(set) var undoable: [Undoable] = []
    /// When the last of them was made: the menu bar offers its Undo for a while.
    private(set) var undoableSince: Date?
    /// No more edits than this are kept to take back.
    static let undoDepth = 30

    /// The open vault's full-text search, made anew for each vault opened:
    /// an index still being built for the one before fills its own, which
    /// nothing reads.
    @ObservationIgnored private(set) var search = SearchIndex()
    private var watcher: FileWatcher?
    private var pending: Set<String> = []
    private var flush: Task<Void, Never>?
    private var autoSync: Task<Void, Never>?
    private var syncSoon: Task<Void, Never>?

    let settings: AppSettings
    /// Each open editor's save, which a rename, a move or a delete waits for,
    /// so no editor writes the old file again after it is gone.
    @ObservationIgnored var flushers: [ObjectIdentifier: () async -> Void] = [:]
    /// Each window and editor that shows a note, told when a file moves or
    /// goes, so none of them writes the old path again.
    @ObservationIgnored var followers: [ObjectIdentifier: (VaultChange) -> Void] = [:]
    /// Where each note was being read, for every window.
    @ObservationIgnored let places = PlaceBook()
    /// What is folded on the Today page, for this vault (`TodayFoldBook`).
    let todayFolds = TodayFoldBook()
    /// The note to read tonight, and how often another was asked for.
    let tonight = TonightBook()
    /// The focus kept for the vault's next launch (`FocusBook`).
    let focusBook = FocusBook()
    /// The job search's notes, for the index they were found in (`jobNotes`).
    @ObservationIgnored var jobNotesMemo: (generation: Int, notes: JobNotes)?
    /// The `🆔` of every open task, for each version of the index (`openTaskIDs`).
    @ObservationIgnored var openIDsMemo: (generation: Int, ids: Set<String>)?
    /// Which folders of the sidebar's tree are open, for every window.
    @ObservationIgnored let treeBook = TreeBook()
    /// How the views of this vault were left (the inspector, a panel's filter), kept across launches.
    @ObservationIgnored let viewMemory = ViewMemoryStore()
    /// The audit's findings, its fixes, and format on save (`daftar-cli`).
    let checks = VaultChecks()
    /// What the sidebar's list shows, set only when it changes.
    @ObservationIgnored private(set) lazy var sidebar = SidebarFacts(store: self)

    init(settings: AppSettings = .shared, openVault: Bool = true) {
        self.settings = settings
        checks.store = self
        settings.vaultWriter = { [weak self] key, value in self?.writeVaultSetting(key, value) }
        // A vault whose folder is not there (a disk that is not connected) is not
        // opened as an empty one: the window says so and offers the others (`WelcomeView`).
        if openVault, let path = settings.vaultPath, WelcomeView.folderExists(path) { open(URL(filePath: path)) }
        // `git config daftar.readonly` in a shell changes no file of the
        // vault: the switch is read again when the app comes to the front.
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.refreshReadOnly() }
        }
    }

    @ObservationIgnored private var activation: (any NSObjectProtocol)?

    /// The vault's git, with the vault's own author for a clone that names none.
    private func clone(_ root: URL) -> Git { Git(root: root, author: settings.vaultAuthor) }

    /// Reads the vault's `.daftar.toml`: what it says about itself, and the
    /// app's settings it carries, which win over the computer's.
    private func readVaultSettings(_ root: URL) {
        vaultSettings = VaultSettings.read(root: root)
        vaultFolds = vaultSettings.folded
        tellWritable()
        settings.follow(vault: vaultSettings.text, root: root)
    }

    /// Whether the clone is read-only now, as its git config says. The
    /// answer is kept until that file changes, so asking is cheap.
    func refreshReadOnly() {
        let now = root.map { (isRepository || !gitWaits.isEmpty) && VaultEdits.isReadOnly($0) } ?? false
        if now != readOnly { readOnly = now }
        if now, pushRefused { pushRefused = false }
        tellWritable()
    }

    /// Whether a setting changed in the app may go to the vault's
    /// `.daftar.toml`: not in a read-only clone, and only in a repository
    /// or a folder that has the file already.
    private func tellWritable() {
        let writable = root.map { root in
            !readOnly && !VaultEdits.isReadOnly(root)
                && (isRepository || FileManager.default.fileExists(atPath: root.appending(path: VaultSettings.file).path))
        } ?? false
        if settings.vaultWritable != writable { settings.vaultWritable = writable }
    }

    /// One key of the vault's `.daftar.toml` set to [value], on its own
    /// line: the file is read again first, every other line stays byte for
    /// byte, and the write is the store's own, so the watcher and the next
    /// sync see it. The file's new text; nil when it was not written (a
    /// read-only clone, a file that does not read as text).
    func writeVaultSetting(_ key: String, _ value: ConfigFile.Value) -> String? {
        guard let root else { return nil }
        do {
            try refuseReadOnly()
            let file = root.appending(path: VaultSettings.file)
            var config = ConfigFile(text: "")
            if FileManager.default.fileExists(atPath: file.path) {
                // A file that is there and is not text is never written over.
                guard let disk = try? String(contentsOf: file, encoding: .utf8) else { return nil }
                config = ConfigFile(text: disk)
            }
            config.set(key, value)
            try Data(config.text.utf8).write(to: file, options: .atomic)
            // What it says about itself is read from the same text.
            vaultSettings = VaultSettings(text: config.text)
            vaultFolds = vaultSettings.folded
            tellWritable()
            requestSync()
            return config.text
        } catch {
            return nil
        }
    }

    /// Throws `VaultEdits.Failure.readOnly` in a read-only clone, before
    /// anything is read or written. Every write of the store asks first.
    func refuseReadOnly() throws {
        guard let root else { return }
        do {
            try VaultEdits.refuseReadOnly(root)
        } catch {
            if !readOnly { readOnly = true }
            throw error
        }
    }

    /// False, with the notice, in a read-only clone.
    private func writable() -> Bool {
        do {
            try refuseReadOnly()
            return true
        } catch {
            report(Self.readOnlyNotice, .failure)
            return false
        }
    }

    var name: String { root?.lastPathComponent ?? "Daftar" }

    /// Opens the vault at [url]: at a start at once, and from another
    /// vault by the one path of a change (`change(to:)`).
    func open(_ url: URL) {
        guard root != nil else {
            switchTo(url)
            // A vault chosen in a window that is open already: the launch's tabs are asked for now, not by a later window.
            restoreTabs()
            return
        }
        Task { await change(to: url) }
    }

    /// Each plain editor's word on whether it holds text that is not on disk.
    @ObservationIgnored var unsaved: [ObjectIdentifier: () -> Bool] = [:]
    /// Every window, the one the person is in first: a change of vault
    /// keeps and opens again that one's tabs, and the others show the home
    /// page. A test gives its own.
    @ObservationIgnored var windows: () -> [WindowTabs] = { WindowTabs.forChange }
    /// The launch's first window has not taken the last launch's tabs yet (`restoreTabs`).
    @ObservationIgnored var restores = true
    /// Quit began and the tabs were written for the next launch (`keepTabs`).
    @ObservationIgnored var quit = false
    /// A change of vault is under way; a second one waits its turn by being refused.
    private(set) var changing = false

    /// The vaults of the list as they are shown: the name, the folder, the
    /// one in use, and whether the folder is there.
    struct ListedVault: Identifiable, Equatable {
        var id: String { path }
        var name: String
        /// As the list writes it.
        var folder: String
        var path: String
        var inUse: Bool
        var missing: Bool
    }

    var listedVaults: [ListedVault] {
        let list = settings.vaults
        return list.folders.map { folder in
            let path = list.path(of: folder)
            var isDirectory: ObjCBool = false
            let there = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            return ListedVault(name: list.name(of: folder), folder: folder, path: path, inUse: root?.path == path, missing: !there)
        }
    }

    /// Changes to the vault at [url], in the running app: a vault of the
    /// list, or a new one, by one path. The editors save first, and a save
    /// that fails stops the change. A sync that runs finishes first. The
    /// tabs of the vault being left are kept and the new vault's are
    /// opened again. Everything is read again for the new folder, and
    /// nothing of the vault before is left. False, with a notice, when the
    /// vault stays.
    @discardableResult
    func change(to url: URL) async -> Bool {
        let url = url.standardizedFileURL
        if url.path == root?.path { return true }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            report("\(url.lastPathComponent) is not there: \((url.path as NSString).abbreviatingWithTildeInPath). The vault was not changed.", .failure)
            return false
        }
        guard !changing else { return false }
        changing = true
        defer { changing = false }
        // 1. The editors save first: what could not be saved stays in its editor, and the vault stays.
        await flushEditors()
        if unsaved.values.contains(where: { $0() }) {
            report("A note could not be saved, so the vault was not changed. Save it, or copy its text, first.", .failure)
            return false
        }
        // A note typed in is formatted as when it is left, while its vault is still open.
        await checks.formatOpenNotes()
        // 2. A sync that is running finishes first, and the person is told the change waits for it.
        if syncing { notice = "The vault changes when the sync is done." }
        while syncing { try? await Task.sleep(for: .milliseconds(50)) }
        guard let old = root else {
            switchTo(url)
            // The launch's vault: a window that is open already shows the tabs it had at the last quit.
            restoreTabs()
            return true
        }
        // 3. The tabs of the vault being left are kept: those of the window the person is in.
        let windows = windows()
        if let front = windows.first { VaultTabs.write(front.kept, of: old, in: settings.stateDirectory) }
        // What is read aloud is the vault before's note.
        ReadAloud.shared.stop()
        // 4, 5 and 6. Everything is read again, `vault` is written, and nothing of the vault before is left.
        switchTo(url)
        // The tabs the new vault had, each at its reading place; the home page the first time.
        // Every window changes: the others show the home page in one tab.
        let kept = VaultTabs.read(url, in: settings.stateDirectory)
        for (place, window) in windows.enumerated() { window.show(place == 0 ? kept : nil, store: self) }
        return true
    }

    /// Forget Vault: [folder] leaves the list, no file is touched. The vault in use is refused.
    func forgetVault(_ folder: String) {
        do {
            try settings.forgetVault(folder)
        } catch {
            report(error.localizedDescription, .failure)
        }
    }

    /// What the vault before left in the store: its index and search, its
    /// git state, its findings, its caches. A change of vault starts clean.
    private func leave() {
        flush?.cancel()
        flush = nil
        pending = []
        autoSync?.cancel()
        autoSync = nil
        syncSoon?.cancel()
        syncSoon = nil
        prewarming?.cancel()
        Logo.shared.forget(index.files)
        index = VaultIndex()
        TaskStatuses.current = index.statuses
        lastChanged = []
        textual = [:]
        logos = ([], [:])
        treed = nil
        candidates = nil
        folded = FoldedCandidates()
        calendarMemo = nil
        taskGroupsMemo = []
        aheadMemo = nil
        datesMemo = nil
        lateMemo = nil
        trackerMemo = nil
        isRepository = false
        gitWaits = []
        gitAsked = false
        gitStatus = nil
        rebasing = false
        unstashing = false
        conflicts = []
        syncError = nil
        lastSync = nil
        readOnly = false
        pushRefused = false
        noticeOffer = nil
        undoable = []
        undoableSince = nil
        rescanAgain = false
        treeBook.leave()
        checks.left()
        todayFolds.left()
        focusBook.left()
        tonight.left()
        revision += 1
    }

    private func switchTo(_ url: URL) {
        let url = url.standardizedFileURL
        if root != nil { leave() }
        root = url
        // Before the vault is written to the list: the ones on it are the ones known.
        readGitTrust()
        // Only a new vault is written: the file may say `~/org` for this one.
        if settings.vaultPath.map({ URL(filePath: $0).standardizedFileURL.path }) != url.path { settings.vaultPath = url.path }
        iconic = Iconic.load(url)
        // Before the hidden files and everything else that reads a setting.
        readVaultSettings(url)
        // Known at once, not after git answers: the answer is kept for the clone's config file.
        readOnly = VaultEdits.isReadOnly(url)
        pushRefused = false
        loadHidden(url)
        bookmarks = Bookmarks.load(url)
        periodic = PeriodicNotes(DailyNotes.read(root: url))
        templates = Templates.read(root: url)
        beautitab = Beautitab.read(root: url)
        places.load(root: url, directory: settings.stateDirectory)
        todayFolds.load(root: url, directory: settings.stateDirectory)
        focusBook.load(root: url, directory: settings.stateDirectory)
        tonight.load(root: url, directory: settings.stateDirectory)
        todayFolds.listed = { [weak self] in self?.todayFoldIds }
        treeBook.load(root: url, directory: settings.stateDirectory)
        viewMemory.load(root: url, directory: settings.stateDirectory)
        loading = true
        watcher = FileWatcher(root: url) { [weak self] paths in
            Task { @MainActor in self?.changed(paths) }
        } rescan: { [weak self] in
            Task { @MainActor in self?.rescan() }
        }
        search = SearchIndex()
        let search = self.search
        Task.detached(priority: .userInitiated) {
            let index = Vault.index(url, search: search)
            await MainActor.run {
                guard self.root == url else { return }
                self.index = index
                self.treeBook.prune(to: TreeExpansion.folders(in: index.tree))
                self.loading = false
                self.revision += 1
                self.lastChanged = []
                self.prewarmCandidates()
                self.checks.opened(url)
            }
        }
        Task { await startGit(url) }
    }

    /// The vault's git, when it is a repository the person trusts: what was
    /// left open, the pull at launch, the status and the automatic sync.
    private func startGit(_ url: URL) async {
        // The answer is of this vault: after a change of vault it is not the open one's.
        let repository = await Git(root: url).isRepository()
        guard root == url else { return }
        guard repository else { return tellWritable() }
        guard await trustsGit(url), root == url else { return }
        isRepository = true
        tellWritable()
        refreshReadOnly()
        if readOnly {
            // A read-only clone only fast-forwards; what another tool
            // left open in it is the person's to mend in a shell.
            if settings.pullOnLaunch { await run(checked: true) { _ = try await self.clone(url).pullOnly() } }
        } else {
            let stop = try? await Git(root: url).openStop()
            guard root == url else { return }
            if stop != nil {
                // A rebase left open, by Daftar or in a terminal, is shown, not pulled over.
                await refreshConflicts(show: true)
            } else if settings.pullOnLaunch {
                await run(checked: true) { try await self.clone(url).pull() }
            }
        }
        guard root == url else { return }
        await refreshStatus()
        scheduleAutoSync()
    }

    // MARK: Whether git may run here

    /// Reads what the person answered for each vault, once. The vaults the
    /// app knew before it asked are trusted.
    private func readGitTrust() {
        guard gitTrust == nil else { return }
        let vaults = settings.vaults
        keepGitTrust(GitTrust.Book.read(in: settings.stateDirectory, known: vaults.folders.map(vaults.path(of:))))
    }

    private func keepGitTrust(_ book: GitTrust.Book) {
        guard book != gitTrust else { return }
        gitTrust = book
        book.write(in: settings.stateDirectory)
    }

    /// Whether git may run in the vault at [url]: its clone is read again,
    /// and what the person has not seen opens the question. A no turns the
    /// vault's git off.
    private func trustsGit(_ url: URL) async -> Bool {
        let items = await GitTrust.read(Git(root: url))
        guard root == url, var book = gitTrust else { return false }
        let answer = items.map { book.answer(for: $0, of: url.path) } ?? .refused
        keepGitTrust(book)
        if answer == .trusted {
            gitWaits = []
            return true
        }
        autoSync?.cancel()
        syncSoon?.cancel()
        isRepository = false
        gitStatus = nil
        gitWaits = items ?? []
        refreshReadOnly()
        if answer == .ask { gitAsked = true }
        return false
    }

    /// The person's answer to the question about [gitWaits]. Yes starts the
    /// vault's git; no is kept too, and Settings asks again.
    func answerGit(_ yes: Bool) async {
        gitAsked = false
        guard let root, !gitWaits.isEmpty, var book = gitTrust else { return }
        if yes { book.accept(gitWaits, of: root.path) } else { book.refuse(gitWaits, of: root.path) }
        keepGitTrust(book)
        if yes { await startGit(root) }
    }

    /// What the app itself wrote in the clone's config on the person's word
    /// is not asked about: the items whose key starts with one of [keys].
    private func trustOwn(_ keys: [String]) async {
        guard let root, let items = await GitTrust.read(Git(root: root)), root == self.root, var book = gitTrust else { return }
        let own = items.filter { item in keys.contains { item.key.hasPrefix($0) } }
        guard !own.isEmpty else { return }
        // The answer first: a vault known from before accepts all it has.
        _ = book.answer(for: items, of: root.path)
        book.accept(own, of: root.path)
        keepGitTrust(book)
    }

    private func loadHidden(_ url: URL) {
        hiddenRevision += 1
        hidden = ExcludedFiles.load(url, names: settings.hiddenNames)
        excluded = settings.showHidden ? ExcludedFiles() : hidden
    }

    /// Reads the excluded and hidden files again, after `files.hidden` or
    /// `files.show_hidden` changed; every list follows the new revision.
    func refreshHidden() {
        guard let root else { return }
        loadHidden(root)
        revision += 1
    }

    /// The file tree, without the excluded files, made again only when the
    /// files or what is excluded changed.
    var tree: [TreeNode] {
        if excluded.isEmpty { return index.tree }
        if let treed, treed.files == index.files, treed.empty == index.emptyFolders, treed.revision == hiddenRevision { return treed.tree }
        let tree = excluded.tree(of: index.files, emptyFolders: index.emptyFolders)
        treed = (index.files, index.emptyFolders, hiddenRevision, tree)
        return tree
    }

    @ObservationIgnored private var treed: (files: Set<String>, empty: Set<String>, revision: Int, tree: [TreeNode])?
    @ObservationIgnored private var hiddenRevision = 0

    /// The logo of the folder at [path] (`Vault.logo`), kept until the files
    /// change: each look reads every file's name, and the breadcrumb asks
    /// for each of its folders at every drawing.
    func logo(of folder: String) -> String? {
        if logos.files != index.files { logos = (index.files, [:]) }
        if let known = logos.found[folder] { return known }
        let found = Vault.logo(of: folder, in: index.files)
        logos.found[folder] = .some(found)
        return found
    }

    @ObservationIgnored private var logos: (files: Set<String>, found: [String: String?]) = ([], [:])

    /// The folder at [path] in the shown tree; "" is the vault itself.
    func folder(_ path: String) -> [TreeNode]? { Vault.folder(path, in: tree) }

    /// For tests: the vault indexed before this returns, with no watcher and
    /// no git, and trusted as a vault known from before.
    func openSynchronously(_ url: URL) {
        root = url.standardizedFileURL
        loadHidden(url)
        bookmarks = Bookmarks.load(url)
        periodic = PeriodicNotes(DailyNotes.read(root: url))
        templates = Templates.read(root: url)
        beautitab = Beautitab.read(root: url)
        readVaultSettings(url)
        places.load(root: url, directory: settings.stateDirectory)
        todayFolds.load(root: url, directory: settings.stateDirectory)
        focusBook.load(root: url, directory: settings.stateDirectory)
        tonight.load(root: url, directory: settings.stateDirectory)
        todayFolds.listed = { [weak self] in self?.todayFoldIds }
        treeBook.load(root: url, directory: settings.stateDirectory)
        viewMemory.load(root: url, directory: settings.stateDirectory)
        search = SearchIndex()
        index = Vault.index(url, search: search)
        treeBook.prune(to: TreeExpansion.folders(in: index.tree))
        isRepository = FileManager.default.fileExists(atPath: url.appending(path: ".git").path)
        gitTrust = GitTrust.Book(known: [url.standardizedFileURL.path])
        refreshReadOnly()
        revision += 1
    }

    /// Reads the Beautitab settings again: the home page asks each time it
    /// shows, so an edit in Obsidian shows without a restart.
    func refreshBeautitab() {
        guard let root else { return }
        let read = Beautitab.read(root: root)
        if read != beautitab { beautitab = read }
    }

    /// For tests: what the file watcher reports, without waiting for it.
    func noteChanged(_ path: String) {
        lastChanged = [path]
        revision += 1
    }

    /// The files of `.obsidian` the store keeps a copy of, read again when
    /// one of [paths] is theirs: a pull or Obsidian wrote it. Without this
    /// a new daily-notes folder, an icon or a bookmark from the phone
    /// showed only after the app was opened again.
    private func readSettings(_ paths: Set<String>, in root: URL) {
        // `.daftar.toml` holds what these files held, in its own sections.
        let own = paths.contains(FileWatcher.vault)
        if paths.contains(FileWatcher.iconic) || paths.contains(DaftarFolder.icons) { iconic = Iconic.load(root) }
        if paths.contains(FileWatcher.bookmarks) || paths.contains(DaftarFolder.bookmarks) { readBookmarks(root) }
        if own || paths.contains(FileWatcher.dailyNotes) { periodic = PeriodicNotes(DailyNotes.read(root: root)) }
        if own || paths.contains(FileWatcher.templates) { templates = Templates.read(root: root) }
        if own || paths.contains(FileWatcher.app) { loadHidden(root) }
        if own || paths.contains(DaftarFolder.quotes) { refreshBeautitab() }
        if own { readVaultSettings(root) }
        revision += 1
    }

    /// The whole vault read again, as at launch: the system lost file
    /// events (a very large pull, a queue that overflowed), so which files
    /// changed is not known. One at a time; a second request while one
    /// runs makes it run once more.
    func rescan() {
        guard let root, !loading else { return }
        if rescanning { return rescanAgain = true }
        rescanning = true
        readSettings(FileWatcher.settings, in: root)
        let search = SearchIndex()
        Task {
            let index = await Task.detached(priority: .utility) { Vault.index(root, search: search) }.value
            rescanning = false
            guard self.root == root else { return }
            self.search = search
            self.index = index
            // Every editor and reader looks at its file again.
            lastChanged = index.files
            Logo.shared.forget(index.files)
            revision += 1
            prewarmCandidates()
            checks.changed()
            await refreshStatus()
            if rescanAgain {
                rescanAgain = false
                rescan()
            }
        }
    }

    @ObservationIgnored private(set) var rescanning = false
    @ObservationIgnored private var rescanAgain = false

    /// File events arrive in bursts -- a pull touches many files at once --
    /// so they are gathered for a moment and applied together.
    func changed(_ paths: Set<String>) {
        if let root, !paths.isDisjoint(with: FileWatcher.settings) {
            readSettings(paths, in: root)
            if paths.isSubset(of: FileWatcher.settings) { return }
        }
        pending.formUnion(paths)
        let previous = flush
        previous?.cancel()
        flush = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let root else { return }
            // A batch already past its wait finishes first: two at once
            // would each start from the same index and drop the other's work.
            await previous?.value
            guard self.root == root else { return }
            let changed = pending
            pending = []
            let search = self.search
            var updated: VaultIndex
            var start: Int
            repeat {
                // A move or a delete changes the index while the files are
                // read: read them again on top of what it made.
                let base = index
                start = indexGeneration
                updated = await Task.detached { Vault.update(base, changed: changed, in: root, search: search) }.value
            } while start != indexGeneration && self.root == root
            guard self.root == root else { return }
            index = updated
            lastChanged = changed
            Logo.shared.forget(changed)
            revision += 1
            prewarmCandidates()
            checks.changed(changed)
            await refreshStatus()
        }
    }

    /// The text of a note as it is on disk now.
    func text(of path: String) -> String? {
        guard let file = url(of: path) else { return nil }
        return try? String(contentsOf: file, encoding: .utf8)
    }

    /// Whether [path] can be read as UTF-8 text; a file that is not there
    /// yet can. An editor opens only such a file, and `write` writes over
    /// only such a file: a note in another encoding read as "" would open
    /// empty and be replaced by the first key typed. Asked at each drawing
    /// of a pane, so the answer is kept until the file's date or size changes.
    /// The vault has its own settings file, `.daftar.toml` at its root.
    var hasSettingsFile: Bool { url(of: ".daftar.toml").map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    func isText(_ path: String) -> Bool {
        guard let file = url(of: path) else { return false }
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return true }
        let date = values.contentModificationDate, size = values.fileSize
        if let known = textual[path], known.date == date, known.size == size { return known.text }
        guard let data = try? Data(contentsOf: file) else { return true }
        let text = String(data: data, encoding: .utf8) != nil
        textual[path] = (date, size, text)
        return text
    }

    @ObservationIgnored private var textual: [String: (date: Date?, size: Int?, text: Bool)] = [:]

    /// The file a vault path names, or nil when the path leaves the vault.
    /// Paths come from notes, links and the reader page, so each one is checked.
    func url(of path: String) -> URL? { root.flatMap { Self.file(path, in: $0) } }

    /// The vault path of a file URL inside the vault, or nil.
    func vaultPath(of url: URL) -> String? {
        guard let root else { return nil }
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.hasPrefix(base) else { return nil }
        return Slugs.normalize(String(path.dropFirst(base.count)))
    }

    /// [path] inside [root], or nil for an absolute path, a `.` or `..`
    /// part, or a symlink that points out of the vault.
    nonisolated static func file(_ path: String, in root: URL) -> URL? { Vault.file(path, in: root) }

    // MARK: Edits

    /// Writes a note the editor holds, whole. The index and the reader follow
    /// through the file watcher, as they do for any other change.
    func write(_ text: String, to path: String) throws {
        try refuseReadOnly()
        // A note that moved or went is not written again at its old path.
        guard let file = url(of: path), index.files.contains(path) else { throw StoreError.gone(path) }
        // A file the app could not read was never shown: what would be
        // written is not an edit of it.
        guard isText(path) else { throw StoreError.notText(path) }
        try Data(text.utf8).write(to: file, options: .atomic)
        textual[path] = nil
        places.markRead(path)
        WakaTime.shared.heartbeat(path, store: self, write: true)
        changed([path])
        requestSync()
    }

    /// The gate of every edit the app makes to a note outside an editor:
    /// [work] runs once all that the editors hold is on disk, so it reads
    /// what the person typed, and no editor saves its older text over the
    /// edit afterwards. With no editor open it runs at once and its answer
    /// is returned. With one open, saving waits for Neovim, so the work
    /// runs after it and the answer here is true; [otherwise] then says
    /// what a false answer would have said.
    @discardableResult
    private func afterEditors(_ work: @escaping () -> Bool, otherwise: (() -> Void)? = nil) -> Bool {
        // A read-only vault is not read for the edit, and no editor has anything to save.
        guard writable() else { return false }
        guard !flushers.isEmpty else { return work() }
        Task {
            await flushEditors()
            if !work() { otherwise?() }
        }
        return true
    }

    /// An edit of the app's own, read from the file and written back. The
    /// app's own change does not make the note "updated since you read".
    /// With [undo], what the person did, the edit is kept to be taken
    /// back and the notice says it with Undo.
    private func ownEdit(_ path: String, in root: URL, undo what: EditUndo.What? = nil, _ change: (String) throws -> String) throws {
        if let receipt = try receiptOfEdit(path, in: root, what: what, change) { keep(.lines(receipt)) }
    }

    /// The edit of `ownEdit`, and its receipt for [what], which is not kept:
    /// an action that writes several lines keeps them as one.
    private func receiptOfEdit(_ path: String, in root: URL, what: EditUndo.What?, _ change: (String) throws -> String) throws -> EditUndo? {
        var texts: (old: String, new: String)?
        try VaultEdits.apply(path, in: root) { text in
            let result = try change(text)
            texts = (text, result)
            return result
        }
        places.markRead(path)
        guard let what, let texts else { return nil }
        return EditUndo.receipt(path: path, old: texts.old, new: texts.new, what: what, statuses: index.statuses)
    }

    /// Keeps [edit] to be taken back, the last of at most `undoDepth`, and says it with Undo.
    private func keep(_ edit: Undoable, saying words: String? = nil) {
        undoable.append(edit)
        undoableSince = Date()
        if undoable.count > Self.undoDepth { undoable.removeFirst(undoable.count - Self.undoDepth) }
        report(words ?? edit.said, .success, offer: .undo)
    }

    /// Takes back the last edit made outside an editor: a tick, a status,
    /// a postpone, a board drop, the task form, a new task, Sort Tasks. It
    /// is an edit as any other: the editors save first, a read-only vault
    /// is refused, the note is read again, and the lines are put back only
    /// when the lines the edit wrote are still there (`EditUndo.reverted`).
    /// False when there is nothing to take back or nothing was written.
    @discardableResult
    func undoLastEdit() -> Bool {
        guard let last = undoable.last else { return false }
        switch last {
        case .lines(let entry): return afterEditors { self.undoNow(entry) }
        case .move(let move):
            guard writable() else { return false }
            Task { await undoMove(move) }
            return true
        case .trash(let trash):
            guard writable() else { return false }
            Task { await undoTrash(trash) }
            return true
        case .group(let group): return afterEditors { self.undoGroupNow(group) }
        }
    }

    /// Puts back each line of [group], the last written first, through the
    /// guard of every undo: a line changed since keeps what it has, and is named.
    private func undoGroupNow(_ group: EditGroup) -> Bool {
        guard let at = undoable.lastIndex(of: .group(group)), let root else { return false }
        undoableSince = nil
        undoable.remove(at: at)
        var kept: [String] = []
        var undone: Set<String> = []
        for entry in group.edits.reversed() {
            do {
                guard url(of: entry.path) != nil, index.files.contains(entry.path) else { throw VaultEdits.Failure.unreadable }
                _ = try receiptOfEdit(entry.path, in: root, what: nil) { try EditUndo.reverted($0, entry) }
                undone.insert(entry.path)
            } catch {
                kept.append(Vault.title(of: entry.path))
            }
        }
        changed(undone.union(group.edits.map(\.path)))
        if !undone.isEmpty { requestSync() }
        guard !kept.isEmpty else {
            report("Undid \(group.action)", .info)
            return true
        }
        let notes = Array(Set(kept)).sorted().joined(separator: ", ")
        report(undone.isEmpty ? "\(notes) changed since; nothing was undone." : "Undid \(group.action), but not in \(notes), which changed since.",
               undone.isEmpty ? .failure : .info)
        return !undone.isEmpty
    }

    private func undoNow(_ entry: EditUndo) -> Bool {
        // The editors saved in between, and another undo may have taken it.
        guard let at = undoable.lastIndex(of: .lines(entry)) else { return false }
        // The menu bar's line was this edit's: it must not go on to offer the one before it as just made.
        undoableSince = nil
        let title = Vault.title(of: entry.path)
        guard let root, url(of: entry.path) != nil, index.files.contains(entry.path) else {
            undoable.removeAll { $0.paths.contains(entry.path) }
            report("\(title) is not there any more; nothing was undone.", .failure)
            return false
        }
        do {
            try ownEdit(entry.path, in: root) { try EditUndo.reverted($0, entry) }
            undoable.remove(at: at)
            changed([entry.path])
            requestSync()
            report("Undid \(entry.action)", .info)
            return true
        } catch VaultEdits.Failure.textMoved {
            // What was written before it in this note was written under it.
            undoable.removeAll { $0.paths.contains(entry.path) }
            report("\(title) changed since; nothing was undone.", .failure)
            changed([entry.path])
        } catch VaultEdits.Failure.unreadable {
            undoable.removeAll { $0.paths.contains(entry.path) }
            report("\(title) could not be read; nothing was undone.", .failure)
        } catch {
            report("The edit could not be undone: \(error.localizedDescription)", .failure)
        }
        return false
    }

    /// The notes read before that changed on disk since, by a pull or
    /// another app: newest first.
    var updatedSinceRead: [String] {
        // The notes ever read (no more than a thousand), not every note of the vault.
        places.readTimes()
            .compactMap { read in index.notes[read.path].flatMap { $0.modified.timeIntervalSince(read.read) > 2 ? $0 : nil } }
            .filter { !excluded.contains($0.path) }
            .sorted { $0.modified > $1.modified }
            .map(\.path)
    }

    func isUpdatedSinceRead(_ path: String) -> Bool {
        guard let read = places.lastRead(path), let note = index.notes[path] else { return false }
        return note.modified.timeIntervalSince(read) > 2
    }

    /// Ticks or opens the task on [line] of [path]. The file is read again
    /// first, and the edit is refused when that line is no longer the task
    /// that was clicked: its status, and the text the index read, which the
    /// view was drawn from.
    func toggleTask(path: String, line: Int, status: Character) {
        // What the view showed, read before the editors save.
        let expected = index.notes[path]?.parsed.tasks.first { $0.line == line }?.text
        afterEditors { self.toggleTaskNow(path: path, line: line, status: status, expected: expected) }
    }

    private func toggleTaskNow(path: String, line: Int, status: Character, expected: String?) -> Bool {
        guard let root, url(of: path) != nil, index.files.contains(path) else { return false }
        let statuses = index.statuses
        do {
            try ownEdit(path, in: root, undo: .tick) { text in
                try VaultEdits.toggleTask(in: text, line: line, status: status, expected: expected, today: .today(), statuses: statuses)
            }
            changed([path])
            requestSync()
            return true
        } catch VaultEdits.Failure.taskMoved {
            report("The note changed before the click. Nothing was written; the note is shown again.", .failure)
            changed([path])
        } catch {
            report("The task could not be written: \(error.localizedDescription)", .failure)
        }
        return false
    }

    // MARK: Unlinked mentions

    /// Where other notes write [path]'s name or an alias without linking to
    /// it. The notes that link to it already are left out, as in Obsidian.
    func unlinkedMentions(of path: String) async -> [MentionHit] {
        guard let root, let note = index.notes[path] else { return [] }
        let names = [Vault.title(of: path)] + note.parsed.aliases
        let linking = Set((index.backlinks[path] ?? []).map(\.source))
        let search = search, excluded = excluded
        return await Task.detached(priority: .userInitiated) {
            // The full-text searches too: each runs SQLite, after every save of the note.
            var sources = Set<String>()
            for name in names where name.count >= UnlinkedMentions.shortest {
                for hit in search.search("\"\(name)\"", limit: 300) { sources.insert(hit.path) }
            }
            let candidates = sources.filter { $0 != path && !linking.contains($0) && Vault.isNote($0) && !excluded.contains($0) }.sorted()
            var out: [MentionHit] = []
            for source in candidates {
                guard let text = try? String(contentsOf: root.appending(path: source), encoding: .utf8) else { continue }
                // A few from each note, so that one note that names it all
                // the time does not fill the list.
                out += UnlinkedMentions.find(names, in: text).prefix(5).map { MentionHit(source: source, mention: $0) }
                if out.count >= 300 { break }
            }
            return out
        }.value
    }

    /// The mention in [source] made a link to [target], with the shortest
    /// name that still finds it.
    func link(_ mention: UnlinkedMentions.Mention, in source: String, to target: String) {
        afterEditors { self.linkNow(mention, in: source, to: target) }
    }

    private func linkNow(_ mention: UnlinkedMentions.Mention, in source: String, to target: String) -> Bool {
        guard let root, url(of: source) != nil else { return false }
        let title = Vault.title(of: target)
        let name = index.resolve(title, from: source) == target ? title : String(target.dropLast(3))
        do {
            try ownEdit(source, in: root) { try UnlinkedMentions.link(mention, to: name, in: $0) }
            changed([source])
            requestSync()
            return true
        } catch VaultEdits.Failure.textMoved {
            report("The note changed before the click. Nothing was written; the list is made again.", .failure)
            changed([source])
        } catch {
            report("The link could not be written: \(error.localizedDescription)", .failure)
        }
        return false
    }

    // MARK: Files

    /// The icons' file in the vault, which the phone reads too: `.daftar/icons.json`,
    /// else Iconic's own in a vault that has `.obsidian/` (`DaftarFolder.written`).
    private func iconicFile(_ root: URL) -> URL { DaftarFolder.written(DaftarFolder.icons, old: Iconic.obsidianFile, in: root) }

    /// Gives [path] an icon -- a Lucide name or an emoji -- and a colour, in
    /// Iconic's own file; with both nil, takes them away.
    func setIcon(_ path: String, icon: String?, color: String?) {
        guard let root, writable() else { return }
        let file = iconicFile(root)
        do {
            let data = try Iconic.setting(path, icon: icon, color: color, in: try? Data(contentsOf: file))
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            iconic = Iconic.parse(data)
            revision += 1
            requestSync()
        } catch {
            report("The icon could not be saved: Iconic's file could not be read.", .failure)
        }
    }

    /// Bookmarks the file, or takes the bookmark away.
    func toggleBookmark(_ path: String) {
        guard let root, writable() else { return }
        readBookmarks(root)
        bookmarks.toggle(path)
        saveBookmarks(root)
    }

    /// The file as it is now, before a change to it: a pull or Obsidian
    /// may have written it since it was read, and what the store remembers
    /// would write their bookmarks away.
    private func readBookmarks(_ root: URL) {
        let read = Bookmarks.load(root)
        if read != bookmarks { bookmarks = read }
    }

    private func saveBookmarks(_ root: URL) {
        do {
            try bookmarks.save(root)
        } catch {
            report("The bookmarks could not be saved: \(error.localizedDescription)", .failure)
        }
    }

    /// Everything the editors hold is on disk when this returns.
    func flushEditors() async {
        for flush in flushers.values { await flush() }
    }

    private func tell(_ change: VaultChange) {
        places.follow(change)
        treeBook.follow(change, folders: TreeExpansion.folders(in: index.tree))
        for follow in followers.values { follow(change) }
    }

    /// A new, empty note named [name] in [folder]; its vault path.
    func createNote(named name: String, in folder: String, text: String = "") throws -> String {
        guard let root else { throw VaultMoves.Failure.badName(name) }
        try refuseReadOnly()
        guard VaultMoves.isValidName(name) else { throw VaultMoves.Failure.badName(name) }
        let path = (folder.isEmpty ? "" : folder + "/") + VaultMoves.noteName(name)
        guard !index.files.contains(where: { Slugs.fold($0) == Slugs.fold(path) }) else { throw VaultMoves.Failure.exists(path) }
        // `[[../../x]]` in a note names a file outside the vault.
        guard let url = Self.file(path, in: root) else { throw StoreError.outside(path) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        index.files.insert(path)
        changed([path])
        requestSync()
        return path
    }

    /// The template notes of the vault, for New Note.
    var templateNotes: [String] { templates.templates(in: index.files) }

    /// The template a new note in [folder] starts from by the vault's
    /// `[folders."<folder>"]` rules, when it is a note of the vault.
    func folderTemplate(in folder: String) -> String? {
        guard let template = settings.folderRules.rule(for: folder.isEmpty ? "x.md" : folder + "/x.md").template else { return nil }
        let path = Vault.isNote(template) ? template : template + ".md"
        return index.files.contains(path) ? path : nil
    }

    /// [template]'s text filled for a note named [name], made now.
    func filled(template: String, name: String) -> String {
        guard let text = text(of: template) else { return "" }
        return templates.fill(text, title: name, day: .today(), clock: .now())
    }

    /// The periodic note of the period [day] falls in, made from the Daily
    /// notes plugin's template when it is not there yet; its vault path.
    func periodicNote(for day: Day = .today()) throws -> String {
        let path = periodic.path(for: day)
        if index.files.contains(path) { return path }
        let parts = path.split(separator: "/").map(String.init)
        let name = String(parts.last!.dropLast(3))
        var body = ""
        let template = periodic.config.template
        if !template.isEmpty, let source = text(of: Vault.isNote(template) ? template : template + ".md") {
            body = templates.fill(source, title: name, day: day, clock: .now())
        }
        return try createNote(named: name, in: parts.dropLast().joined(separator: "/"), text: body)
    }

    /// The scratchpad: the one inbox note the `scratchpad.note` setting
    /// names (`Scratchpad.md`), made empty when it is not there yet. Never
    /// a note for each day and never a folder of them: the vault keeps one
    /// inbox, as Daftar for Android does (`scratchpadPath`).
    func scratchpad() throws -> String {
        let path = scratchpadPath
        if let found = index.files.first(where: { Slugs.fold($0) == Slugs.fold(path) }) { return found }
        let parts = path.split(separator: "/").map(String.init)
        return try createNote(named: String(parts.last!.dropLast(3)), in: parts.dropLast().joined(separator: "/"))
    }

    /// The scratchpad's vault path, whether it is there or not.
    var scratchpadPath: String {
        let named = settings.scratchpadNote.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let note = named.isEmpty ? "Scratchpad.md" : named
        return Vault.isNote(note) ? note : note + ".md"
    }

    /// The note a link to nothing names, made empty: `[[Folder/Name]]` in
    /// that folder, a bare `[[Name]]` next to the note with the link.
    func createNote(forLink target: String, from source: String) throws -> String {
        let clean = Wikilink(target).target.trimmingCharacters(in: .whitespaces)
        let parts = clean.split(separator: "/").map(String.init)
        guard let last = parts.last else { throw VaultMoves.Failure.badName(target) }
        let name = Vault.isNote(last) ? String(last.dropLast(3)) : last
        let folder = parts.count > 1 ? parts.dropLast().joined(separator: "/") : source.split(separator: "/").dropLast().joined(separator: "/")
        return try createNote(named: name, in: folder)
    }

    /// A new folder named [name] in [parent]; its vault path.
    func createFolder(named name: String, in parent: String) throws -> String {
        try refuseReadOnly()
        guard let root, VaultMoves.isValidName(name) else { throw VaultMoves.Failure.badName(name) }
        let path = (parent.isEmpty ? "" : parent + "/") + name.trimmingCharacters(in: .whitespaces)
        guard let url = Self.file(path, in: root) else { throw StoreError.outside(path) }
        if FileManager.default.fileExists(atPath: url.path) { throw VaultMoves.Failure.exists(path) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // It shows in the tree at once, empty as it is.
        index.emptyFolders.insert(path)
        index.derive()
        revision += 1
        return path
    }

    /// Renames or moves a file or a folder, and every link to what moved.
    /// Returns where each file went.
    func move(_ from: String, to: String) async throws -> [String: String] {
        guard let root else { return [:] }
        try refuseReadOnly()
        guard Self.file(from, in: root) != nil, Self.file(to, in: root) != nil else { throw StoreError.outside(to) }
        await flushEditors()
        let moves = try VaultMoves.plan(from, to: to, files: index.files)
        let folder = !index.files.contains(from)
        let (touched, texts) = try VaultMoves.performKeeping(from, to: to, index: index, root: root)
        follow(moves, from: from, to: to, touched: touched, root: root)
        // Kept to be taken back: what moved, and the notes whose links followed (`MoveUndo`).
        let words = MoveUndo.words(from: from, to: to, folder: folder, notes: texts.keys.filter { !moves.values.contains($0) }.count)
        keep(.move(MoveUndo(moves: moves, touched: texts, folder: folder ? (from, to) : nil, said: words.said, action: words.action)))
        return moves
    }

    /// The index, every window, the bookmarks and the icons follow [moves],
    /// [from] to [to], which rewrote the links of [touched].
    private func follow(_ moves: [String: String], from: String, to: String, touched: Set<String>, root: URL) {
        // The tree follows at once; the file watcher reads the notes again.
        for (old, new) in moves {
            search.remove(path: old)
            index.files.remove(old)
            index.files.insert(new)
            if var note = index.notes.removeValue(forKey: old) {
                note.path = new
                index.notes[new] = note
            }
        }
        for folder in index.emptyFolders where folder == from || folder.hasPrefix(from + "/") {
            index.emptyFolders.remove(folder)
            index.emptyFolders.insert(to + folder.dropFirst(from.count))
        }
        index.derive()
        revision += 1
        // Every window and editor follows now, before anyone types again.
        tell(.moved(moves, touched: Set(touched)))
        changed(touched)
        requestSync()
        readBookmarks(root)
        if bookmarks.follow(moves, folder: index.files.contains(to) ? nil : (from, to)) { saveBookmarks(root) }
        // The icons follow too, as Iconic makes them follow in Obsidian.
        if let data = try? Data(contentsOf: iconicFile(root)),
            let moved = try? Iconic.moving(moves, folder: index.files.contains(to) ? nil : (from, to), in: data)
        {
            try? moved.write(to: iconicFile(root), options: .atomic)
            iconic = Iconic.parse(moved)
        }
    }

    /// Takes back [move]: each file goes back by a plain rename, with no link
    /// rewritten, and each note whose links followed gets its text back. It
    /// is refused, with nothing written, when a file is not where the move
    /// left it, an old place is taken, or a note it rewrote changed since.
    private func undoMove(_ move: MoveUndo) async {
        guard let root else { return }
        await flushEditors()
        guard undoable.last == .move(move) else { return }
        undoable.removeLast()
        undoableSince = nil
        let manager = FileManager.default
        let refusal = move.refusal(exists: { self.url(of: $0).map { manager.fileExists(atPath: $0.path) } ?? false }) {
            self.url(of: $0).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        if let refusal {
            undoable.removeAll { !$0.paths.isDisjoint(with: Undoable.move(move).paths) }
            report(refusal, .failure)
            return
        }
        do {
            // A folder goes back whole, by one rename: its empty folders and the files the index
            // does not list go with it. Its files are then where the move found them, but for a
            // folder note renamed with its folder.
            var moved = move.moves
            if let folder = move.folder {
                let destination = root.appending(path: folder.from)
                try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try VaultMoves.move(root.appending(path: folder.to), to: destination)
                moved = moved.mapValues { folder.from + $0.dropFirst(folder.to.count) }.filter { $0.key != $0.value }
            }
            // A change of case only goes through a free name, for a disk that folds case.
            for (old, new) in moved.sorted(by: { $0.key < $1.key }) {
                let destination = root.appending(path: old)
                try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try VaultMoves.move(root.appending(path: new), to: destination)
            }
            let back = move.reversed
            for (path, texts) in move.touched {
                try Data(texts.before.utf8).write(to: root.appending(path: back[path] ?? path), options: .atomic)
            }
            follow(back, from: move.folder?.to ?? move.moves.values.first ?? "", to: move.folder?.from ?? move.moves.keys.first ?? "",
                   touched: Set(move.touched.keys.map { back[$0] ?? $0 }).union(back.values), root: root)
            report("Undid \(move.action)", .info)
        } catch {
            report("\(error.localizedDescription); nothing more was undone.", .failure)
        }
    }

    /// Sends the single note at [path] to the Trash at once, with Undo
    /// (`docs/specs/redesign.md`, 13.6): its bytes, its bookmark and its
    /// icon are kept first, so the Undo puts them back.
    func trashUndoably(_ path: String) async throws {
        try refuseReadOnly()
        guard let root, let file = Self.file(path, in: root) else { return }
        await flushEditors()
        let bytes = try Data(contentsOf: file)
        readBookmarks(root)
        let bookmarked = bookmarks.contains(path)
        let icon = iconic.own(path)
        let links = index.backlinks[path].map { Set($0.map(\.source)).subtracting([path]).count } ?? 0
        let trashed = try trash(path, file: file, root: root)
        keep(.trash(TrashUndo(path: path, bytes: bytes, bookmarked: bookmarked, icon: icon, trashed: trashed)),
             saying: TrashUndo.words(path, links: links))
    }

    /// Takes back [trash]: the note comes back from the Trash, else its bytes
    /// are written again, never over a file that is at its path now; its
    /// bookmark and its icon come back with it.
    private func undoTrash(_ trash: TrashUndo) async {
        guard let root, let file = Self.file(trash.path, in: root) else { return }
        await flushEditors()
        guard undoable.last == .trash(trash) else { return }
        undoable.removeLast()
        undoableSince = nil
        let manager = FileManager.default
        if let refusal = TrashUndo.refusal(trash.path, taken: manager.fileExists(atPath: file.path)) {
            undoable.removeAll { $0.paths.contains(trash.path) }
            report(refusal, .failure)
            return
        }
        do {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let trashed = trash.trashed, (try? Data(contentsOf: trashed)) == trash.bytes {
                try manager.moveItem(at: trashed, to: file)
            } else {
                try trash.bytes.write(to: file, options: .withoutOverwriting)
            }
            if trash.bookmarked {
                readBookmarks(root)
                if !bookmarks.contains(trash.path) {
                    bookmarks.toggle(trash.path)
                    saveBookmarks(root)
                }
            }
            if let icon = trash.icon, let data = try? Iconic.setting(trash.path, icon: icon.name, color: icon.color, in: try? Data(contentsOf: iconicFile(root))) {
                try? data.write(to: iconicFile(root), options: .atomic)
                iconic = Iconic.parse(data)
            }
            changed([trash.path])
            requestSync()
            report("Undid \(trash.action)", .info)
        } catch {
            report("\(trash.path) could not come back: \(error.localizedDescription)", .failure)
        }
    }

    /// Moves a file or a folder to the Trash, where it can be taken back.
    func delete(_ path: String) async throws {
        try refuseReadOnly()
        guard let root, let file = Self.file(path, in: root) else { return }
        await flushEditors()
        _ = try trash(path, file: file, root: root)
    }

    /// [path] to the Trash, and everything of the app's that named it
    /// follows: its bookmark, its icon, the index, the windows. Where the
    /// Trash put it.
    private func trash(_ path: String, file: URL, root: URL) throws -> URL? {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: file, resultingItemURL: &trashed)
        readBookmarks(root)
        let before = bookmarks.entries
        bookmarks.remove(path)
        if bookmarks.entries != before { saveBookmarks(root) }
        // Its icon goes too: left in Iconic's file, it would be the icon
        // of the next note of that name.
        if let data = try? Data(contentsOf: iconicFile(root)), let without = try? Iconic.removing(path, in: data) {
            try? without.write(to: iconicFile(root), options: .atomic)
            iconic = Iconic.parse(without)
        }
        let base = path + "/"
        for gone in index.files.filter({ $0 == path || $0.hasPrefix(base) }) {
            search.remove(path: gone)
            index.files.remove(gone)
            index.notes[gone] = nil
        }
        index.emptyFolders = index.emptyFolders.filter { $0 != path && !$0.hasPrefix(base) }
        index.derive()
        revision += 1
        tell(.deleted(path))
        changed([path])
        requestSync()
        return trashed as URL?
    }

    /// Moves [task] to a board column. False when its line no longer holds
    /// the task the card showed.
    func moveTask(_ task: VaultTask, to drop: TaskBoard.Drop) -> Bool {
        afterEditors { self.moveTaskNow(task, to: drop) }
    }

    private func moveTaskNow(_ task: VaultTask, to drop: TaskBoard.Drop) -> Bool {
        guard let root, url(of: task.path) != nil, index.files.contains(task.path) else { return false }
        let statuses = index.statuses
        do {
            try ownEdit(task.path, in: root, undo: .drop(drop)) { text in
                try VaultEdits.moveTask(in: text, line: task.task.line, task: task.task, to: drop, today: .today(), statuses: statuses)
            }
            changed([task.path])
            requestSync()
            return true
        } catch {
            report("\(TaskRow.plain(task.task.text)) changed in its note before the drop. Nothing was written.", .failure)
            changed([task.path])
            return false
        }
    }

    /// Writes each task of [plan] with its time at the start of its text
    /// (`docs/specs/day-planning.md`, 3.5), each through the guard that
    /// refuses a line that no longer holds the task; the rest are written.
    /// One notice says how many, with one Undo for them all.
    func applyPlan(_ plan: [DayPlan.Placed]) {
        afterEditors { self.applyPlanNow(plan) }
    }

    @discardableResult
    private func applyPlanNow(_ plan: [DayPlan.Placed]) -> Bool {
        guard let root else { return false }
        var edits: [EditUndo] = []
        var refused: [String] = []
        for placed in plan {
            let task = placed.task
            do {
                guard url(of: task.path) != nil, index.files.contains(task.path) else { throw VaultEdits.Failure.taskMoved }
                let receipt = try receiptOfEdit(task.path, in: root, what: .planned) { text in
                    try VaultEdits.editLine(in: text, line: task.task.line, expected: task.task.text) {
                        TaskLine.timed($0, start: placed.start, end: placed.end)
                    }
                }
                if let receipt { edits.append(receipt) }
            } catch {
                refused.append(TaskRow.plain(task.task.text))
            }
        }
        changed(Set(plan.map(\.task.path)))
        if !edits.isEmpty { requestSync() }
        let said = edits.count == 1 ? "Planned 1 task" : "Planned \(edits.count) tasks"
        let named = refused.map { "“\($0)”" }.joined(separator: ", ")
        guard !edits.isEmpty else {
            report("Nothing was planned: \(named) changed in its note.", .failure)
            return false
        }
        keep(.group(EditGroup(edits: edits, said: said, action: "Plan Day")),
             saying: refused.isEmpty ? said : "\(said); \(named) changed in its note and was not planned.")
        return true
    }

    /// Takes away the time at the start of [task]'s text (3.7), with Undo.
    func clearTime(_ task: VaultTask) {
        afterEditors { self.clearTimeNow(task) }
    }

    private func clearTimeNow(_ task: VaultTask) -> Bool {
        guard let root, url(of: task.path) != nil, index.files.contains(task.path) else { return false }
        do {
            try ownEdit(task.path, in: root, undo: .timeCleared) { text in
                try VaultEdits.editLine(in: text, line: task.task.line, expected: task.task.text, TaskLine.untimed)
            }
            changed([task.path])
            requestSync()
            return true
        } catch {
            report("\(TaskRow.plain(task.task.text)) changed in its note. Nothing was written.", .failure)
            changed([task.path])
            return false
        }
    }

    /// Sets the `job_stage` of [application]'s note to [stage], a card
    /// dropped on the job board: only that property's line is written, with
    /// the properties form's writer. False when the note's stage is no
    /// longer the one the card showed.
    @discardableResult
    func setJobStage(_ application: JobApplication, to stage: String) -> Bool {
        afterEditors { self.setJobStageNow(application, to: stage) }
    }

    private func setJobStageNow(_ application: JobApplication, to stage: String) -> Bool {
        guard let root, url(of: application.path) != nil, index.files.contains(application.path) else { return false }
        do {
            try ownEdit(application.path, in: root, undo: .jobMove(company: application.company, stage: JobSearch.title(stage))) {
                try JobSearch.settingStage(in: $0, from: application.stage, to: stage)
            }
            changed([application.path])
            requestSync()
            return true
        } catch JobSearch.StageFailure.unwritable(let reason) {
            report("\(application.company)'s properties are YAML the form cannot write back the same, so the stage was not changed. \(reason)", .failure)
        } catch {
            report("\(application.company)'s stage changed in its note before the drop. Nothing was written.", .failure)
            changed([application.path])
        }
        return false
    }

    /// Sets [task]'s status to [status] from a status menu, with [reason]
    /// and who it is [waiting] for, or none. False when its line no longer
    /// holds the task the menu showed.
    @discardableResult
    func setTaskStatus(_ task: VaultTask, to status: Character, reason: String? = nil, waiting: String? = nil) -> Bool {
        afterEditors { self.setTaskStatusNow(task, to: status, reason: reason, waiting: waiting) }
    }

    private func setTaskStatusNow(_ task: VaultTask, to status: Character, reason: String?, waiting: String?) -> Bool {
        guard let root, url(of: task.path) != nil, index.files.contains(task.path) else { return false }
        let statuses = index.statuses
        do {
            try ownEdit(task.path, in: root, undo: .status) { text in
                try VaultEdits.setTaskStatus(in: text, line: task.task.line, task: task.task, to: status, reason: reason,
                                             waiting: waiting, today: .today(), statuses: statuses)
            }
            changed([task.path])
            requestSync()
            return true
        } catch {
            report("\(TaskRow.plain(task.task.text)) changed in its note before the change. Nothing was written.", .failure)
            changed([task.path])
            return false
        }
    }

    // MARK: The guided review, the trackers and the shopping list

    /// What the guided review writes on a task's line (`docs/specs/guided-review.md`).
    enum ReviewEdit {
        case done
        case day(Day)
        case someday
        case dropped(reason: String)
        case priority(Bool)
    }

    /// Writes [edit] on [task]'s line after the editors save, and tells
    /// [written] the receipt that takes it back; nil, with the notice, when
    /// the line no longer holds the task.
    func review(_ task: VaultTask, _ edit: ReviewEdit, written: @escaping (Undoable?) -> Void = { _ in }) {
        guard writable() else { return written(nil) }
        afterEditors {
            let receipt = self.reviewNow(task, edit)
            written(receipt)
            return receipt != nil
        }
    }

    private func reviewNow(_ task: VaultTask, _ edit: ReviewEdit) -> Undoable? {
        guard let root, url(of: task.path) != nil else { return nil }
        let statuses = index.statuses, line = task.task.line, expected = task.task.text
        let what: EditUndo.What = switch edit {
        case .done: .tick
        case .day(let day): .drop(.due(day.description))
        case .someday: .someday
        case .dropped: .status
        case .priority(let chosen): .priority(chosen)
        }
        do {
            let receipt = try receiptOfEdit(task.path, in: root, what: what) { text in
                switch edit {
                case .done:
                    try VaultEdits.toggleTask(in: text, line: line, status: task.task.status, expected: expected, today: .today(), statuses: statuses)
                case .day(let day):
                    try VaultEdits.editLine(in: text, line: line, expected: expected) { GuidedReview.moved($0, to: day) }
                case .someday:
                    try VaultEdits.editLine(in: text, line: line, expected: expected, GuidedReview.someday)
                case .dropped(let reason):
                    try VaultEdits.setTaskStatus(in: text, line: line, task: task.task, to: "-", reason: reason, waiting: nil, today: .today(), statuses: statuses)
                case .priority(let chosen):
                    try VaultEdits.editLine(in: text, line: line, expected: expected) { GuidedReview.chosen($0, chosen) }
                }
            }
            changed([task.path])
            guard let receipt else { return nil }
            keep(.lines(receipt))
            requestSync()
            return .lines(receipt)
        } catch {
            report("\(TaskRow.plain(expected)) changed in its note. Nothing was written.", .failure)
            changed([task.path])
            return nil
        }
    }

    /// Counts the days logged, so a view that shows one is drawn at the write and not when the index follows.
    private(set) var trackerWrites = 0

    /// What each tracker, by its id, has logged in the 90 days that end on
    /// [today], the oldest first. Read again when the vault or a tracker changes.
    func trackerEntries(today: Day = .today()) -> [String: [Tracker.Entry]] {
        let key = TrackerKey(generation: indexGeneration, revision: revision, writes: trackerWrites, today: today, trackers: settings.trackers)
        if let memo = trackerMemo, memo.key == key { return memo.entries }
        var texts: [String: String?] = [:]
        var entries: [String: [Tracker.Entry]] = [:]
        for tracker in settings.trackers {
            let text = texts[tracker.note] ?? self.text(of: tracker.note)
            texts[tracker.note] = .some(text)
            entries[tracker.id] = tracker.entries(in: text, last: today, count: Tracker.pageDays)
        }
        trackerMemo = (key, entries)
        return entries
    }

    private struct TrackerKey: Equatable {
        var generation: Int
        var revision: Int
        var writes: Int
        var today: Day
        var trackers: [Tracker]
    }

    @ObservationIgnored private var trackerMemo: (key: TrackerKey, entries: [String: [Tracker.Entry]])?

    /// Logs [value] for [tracker] on [day] in its note, read again at the
    /// write, with Undo; [written] hears whether the day says it now. What
    /// was wrong, a note that is not there or a value that is no number, is the notice's.
    func log(_ tracker: Tracker, _ value: String, on day: Day = .today(), written: @escaping (Bool) -> Void = { _ in }) {
        guard writable() else { return written(false) }
        afterEditors {
            let logged = self.logNow(tracker, value, on: day)
            written(logged)
            return logged
        }
    }

    private func logNow(_ tracker: Tracker, _ value: String, on day: Day) -> Bool {
        guard let root else { return false }
        do {
            guard text(of: tracker.note) != nil else { throw Tracker.Refusal.noNote(tracker.note) }
            try ownEdit(tracker.note, in: root, undo: .logged(name: tracker.name)) { try tracker.logging(value, on: day, in: $0) }
            trackerWrites += 1
            changed([tracker.note])
            requestSync()
            return true
        } catch let refusal as Tracker.Refusal {
            report("\(refusal).", .failure)
        } catch {
            report("\(tracker.name) could not be logged: \(error.localizedDescription)", .failure)
        }
        return false
    }

    /// What adding to the shopping list came to.
    enum ShoppingAnswer: Equatable {
        /// On the list now, or there already.
        case onList
        /// The one item given is to buy under another heading, and nothing was written.
        case elsewhere(ShoppingList.Look.Found)
        /// Nothing was written; the notice says why.
        case failed
    }

    /// Adds [items] to the shopping list's note in one write with one Undo,
    /// in [section] when one is chosen, the note made when it is not there;
    /// with [move] those to buy under another heading are brought to it.
    /// What is there already is said, and not written twice.
    func addToShopping(_ items: [String], section: String? = nil, move: Bool = false, written: @escaping (ShoppingAnswer) -> Void = { _ in }) {
        guard writable() else { return written(.failed) }
        afterEditors {
            let answer = self.addToShoppingNow(items, section: section, move: move)
            written(answer)
            return answer != .failed
        }
    }

    private func addToShoppingNow(_ items: [String], section: String?, move: Bool) -> ShoppingAnswer {
        guard let root, let path = settings.shoppingNote else { return .failed }
        let statuses = index.statuses, today = Day.today()
        let named = items.count == 1 ? TaskRow.plain(items[0]) : "The items"
        do {
            guard let now = text(of: path) else {
                guard case .written(let text) = ShoppingList.adding(items, to: nil, section: section, today: today, statuses: statuses) else { return .failed }
                let parts = path.split(separator: "/").map(String.init)
                _ = try createNote(named: String(parts.last!.dropLast(3)), in: parts.dropLast().joined(separator: "/"), text: text)
                return .onList
            }
            // What will be written, which the notice counts: the rest is there already.
            let look = ShoppingList.look(items, in: now, section: section, statuses: statuses)
            if !move, look.new.isEmpty, look.here.isEmpty, look.elsewhere.count == 1 { return .elsewhere(look.elsewhere[0]) }
            let new = look.new + (move ? look.elsewhere.map(\.text) : [])
            var there: String?, inCode = false
            let what = EditUndo.What.toBuy(note: Vault.title(of: path), items: new.count, first: new.first ?? "", section: section)
            try ownEdit(path, in: root, undo: what) { text in
                switch ShoppingList.adding(items, to: text, section: section, move: move, today: today, statuses: statuses) {
                case .written(let new): return new
                case .there(let name): there = name
                case .inCode: inCode = true
                case .empty: break
                }
                return text
            }
            if inCode {
                report("\(named) could not be added: a code block in \(path) is not closed.", .failure)
                return .failed
            }
            if let there {
                let under = section == nil ? look.here.first?.section ?? "" : ""
                let place = under.isEmpty ? "" : ", under \(under)"
                report(items.count == 1 ? "\(TaskRow.plain(there)) is on the list already\(place)." : "Every item is on the list already.", .info)
            }
            changed([path])
            requestSync()
            return .onList
        } catch {
            report("\(named) could not be added: \(error.localizedDescription)", .failure)
            return .failed
        }
    }

    /// Moves [item] of the shopping list, with its lines, to the end of
    /// [section], made when it is not there. Refused when it is not to buy any more.
    func moveInShopping(_ item: ParsedTask, to section: String) {
        guard writable() else { return }
        afterEditors {
            guard let root = self.root, let path = self.settings.shoppingNote else { return false }
            let statuses = self.index.statuses, name = TaskRow.plain(item.text)
            var refused: String?
            do {
                try self.ownEdit(path, in: root, undo: .movedToBuy(item: item.text, section: section)) { text in
                    switch ShoppingList.moving(item.text, line: item.line, in: text, to: section, statuses: statuses) {
                    case .written(let new): return new
                    case .there: break
                    case .gone: refused = "\(name) is not to buy any more. Nothing was written."
                    case .inCode: refused = "\(name) could not be moved: a code block in \(path) is not closed."
                    }
                    return text
                }
            } catch {
                refused = "\(name) could not be moved: \(error.localizedDescription)"
            }
            if let refused { self.report(refused, .failure) }
            self.changed([path])
            if refused == nil { self.requestSync() }
            return refused == nil
        }
    }

    // MARK: Work items

    /// The vault's work items (`docs/specs/work-items.md`): epics,
    /// dependencies, who each task waits for. Worked out again only when
    /// the index or the `[work]` settings changed.
    var work: WorkItems {
        let key = WorkKey(revision: revision, root: root, settings: settings.workSettings, shopping: settings.shoppingNote)
        if let cached = workCache, cached.key == key { return cached.items }
        let excluded = excluded
        let items = WorkItems(index: index, settings: settings.workSettings, shopping: key.shopping) { !excluded.contains($0) }
        workCache = (key, items)
        return items
    }

    private struct WorkKey: Equatable {
        var revision: Int
        var root: URL?
        var settings: WorkSettings
        var shopping: String?
    }

    @ObservationIgnored private var workCache: (key: WorkKey, items: WorkItems)?

    /// Gives [task] the ID [id], or one drawn here when it is nil, after the
    /// editors save; nothing when it has one. False when the line no longer
    /// holds the task, or its `🆔` is no ID.
    @discardableResult
    func addTaskID(_ task: VaultTask, id: String? = nil) -> Bool {
        afterEditors { self.addTaskIDNow(task, id: id) != nil }
    }

    private func addTaskIDNow(_ task: VaultTask, id given: String?) -> String? {
        guard let root, index.files.contains(task.path) else { return nil }
        let index = index
        do {
            let id = try VaultEdits.addTaskID(VaultEdits.TaskAt(path: task.path, line: task.task.line, text: task.task.text), in: root) {
                given ?? WorkItems.newID(index: index, path: task.path)
            }
            places.markRead(task.path)
            changed([task.path])
            requestSync()
            return id
        } catch {
            notice = "No ID was added to \(TaskRow.plain(task.task.text)): \(error.localizedDescription)"
            changed([task.path])
            return nil
        }
    }

    /// Makes [blocked] wait on [blocker], giving the blocker an ID when it has
    /// none (`docs/specs/work-items.md`, 3.3), after the editors save.
    @discardableResult
    func linkTasks(blocked: VaultTask, blocker: VaultTask) -> Bool {
        afterEditors { self.linkTasksNow(blocked: blocked, blocker: blocker) }
    }

    private func linkTasksNow(blocked: VaultTask, blocker: VaultTask) -> Bool {
        guard let root, index.files.contains(blocked.path), index.files.contains(blocker.path) else { return false }
        let index = index
        let at = { (task: VaultTask) in VaultEdits.TaskAt(path: task.path, line: task.task.line, text: task.task.text) }
        do {
            _ = try VaultEdits.linkTasks(blocked: at(blocked), blocker: at(blocker), in: root) {
                WorkItems.newID(index: index, path: blocker.path)
            }
            for path in Set([blocked.path, blocker.path]) { places.markRead(path) }
            changed(Set([blocked.path, blocker.path]))
            requestSync()
            return true
        } catch {
            notice = "\(TaskRow.plain(blocked.task.text)) was not made to wait: \(error.localizedDescription)"
            changed(Set([blocked.path, blocker.path]))
            return false
        }
    }

    /// Takes the ID [id] out of [blocked]'s `⛔`; the blocker keeps its ID.
    @discardableResult
    func unlinkTasks(blocked: VaultTask, id: String) -> Bool {
        afterEditors { self.unlinkTasksNow(blocked: blocked, id: id) }
    }

    private func unlinkTasksNow(blocked: VaultTask, id: String) -> Bool {
        guard let root, index.files.contains(blocked.path) else { return false }
        do {
            try VaultEdits.unlinkTasks(blocked: VaultEdits.TaskAt(path: blocked.path, line: blocked.task.line, text: blocked.task.text), id: id, in: root)
            places.markRead(blocked.path)
            changed([blocked.path])
            requestSync()
            return true
        } catch {
            notice = "\(TaskRow.plain(blocked.task.text)) changed in its note. Nothing was written."
            changed([blocked.path])
            return false
        }
    }

    /// Sets the `status` of [epic]'s note to [status], a card dropped on the
    /// Epics board: only that property's line is written, with the
    /// properties form's writer (`docs/specs/work-items.md`, 5.4). False when
    /// the note's status is no longer the one the card showed. [written]
    /// is called once the status is on disk, after the editors save, so
    /// what says the move (VoiceOver) never says one that was refused.
    @discardableResult
    func setEpicStatus(_ epic: Epic, to status: String, written: (() -> Void)? = nil) -> Bool {
        afterEditors {
            guard self.setEpicStatusNow(epic, to: status) else { return false }
            written?()
            return true
        }
    }

    private func setEpicStatusNow(_ epic: Epic, to status: String) -> Bool {
        guard let root, url(of: epic.path) != nil, index.files.contains(epic.path) else { return false }
        let settings = settings.workSettings
        do {
            try ownEdit(epic.path, in: root, undo: .epicMove(epic: epic.name, status: status.capitalized)) {
                try Epic.moved($0, from: epic.status, to: status, settings: settings)
            }
            changed([epic.path])
            requestSync()
            return true
        } catch Epic.MoveFailure.unwritable(let reason) {
            notice = "\(epic.name)'s properties are YAML the form cannot write back the same, so its status was not changed. \(reason)"
        } catch {
            notice = "\(epic.name)'s status changed in its note before the drop. Nothing was written."
            changed([epic.path])
        }
        return false
    }

    /// What the task form's Save came to, when no editor is open; with one
    /// open the save waits for the editors, this answers `.saved`, and a
    /// refusal is reported in the notice.
    enum FormSave: Equatable {
        case saved
        /// A blocker picked in the form could not be given its ID: its text.
        case blockerChanged(String)
        /// The task's line changed, or the task could not be added.
        case refused
    }

    /// The task form's Save: first each blocker picked in the form
    /// ([blockers], by the ID the form drew for it, `docs/specs/work-items.md`
    /// 3.3) gets its ID, then the task is written from [fields] with the
    /// IDs the blockers really have in its `⛔`, an edit of the task on
    /// [edit] or a new one in [add]. All of it after the editors save, in
    /// one pass, so a `⛔` never names an ID no blocker was given.
    @discardableResult
    func saveTaskForm(_ fields: TaskFields, blockers: [String: VaultTask] = [:],
                      edit: (path: String, line: Int, before: TaskFields)? = nil,
                      add: (path: String, headingLine: Int?)? = nil) -> FormSave {
        let work = { () -> FormSave in
            var fields = fields
            for (drawn, blocker) in blockers.sorted(by: { $0.key < $1.key }) where fields.dependsOn.contains(drawn) {
                guard let id = self.addTaskIDNow(blocker, id: drawn) else { return .blockerChanged(TaskRow.plain(blocker.task.text)) }
                // The blocker had an ID by then: the task waits on that one.
                if id != drawn {
                    var seen = Set<String>()
                    fields.dependsOn = fields.dependsOn.map { $0 == drawn ? id : $0 }.filter { seen.insert($0).inserted }
                }
            }
            if let edit { return self.editTaskNow(path: edit.path, line: edit.line, before: edit.before, fields: fields) ? .saved : .refused }
            if let add, let line = TaskLine.written(fields) {
                return self.addTaskNow(line, to: add.path, headingLine: add.headingLine) ? .saved : .refused
            }
            return .refused
        }
        guard writable() else { return .refused }
        guard !flushers.isEmpty else { return work() }
        Task {
            await flushEditors()
            switch work() {
            case .saved: break
            case .blockerChanged(let name):
                self.report("\(name) changed in its note, so it could not be given an ID, and the task was not saved.", .failure)
            case .refused:
                self.report(edit != nil ? "The note changed before the save. Nothing was written."
                    : "The task could not be added to \(add.map { Vault.title(of: $0.path) } ?? "its note").", .failure)
            }
        }
        return .saved
    }

    /// Writes the task on [line] of [path] from [fields]. False when the
    /// line no longer holds the task the form was opened on.
    func editTask(path: String, line: Int, before: TaskFields, fields: TaskFields) -> Bool {
        afterEditors {
            self.editTaskNow(path: path, line: line, before: before, fields: fields)
        } otherwise: {
            self.report("The note changed before the save. Nothing was written.", .failure)
        }
    }

    private func editTaskNow(path: String, line: Int, before: TaskFields, fields: TaskFields) -> Bool {
        guard let root, url(of: path) != nil, index.files.contains(path) else { return false }
        do {
            try ownEdit(path, in: root, undo: .form) { text in
                try VaultEdits.editTask(in: text, line: line, before: before, fields: fields)
            }
            changed([path])
            requestSync()
            return true
        } catch {
            changed([path])
            return false
        }
    }

    /// A new task in [path], at the end of the section of the heading on
    /// [headingLine], or at the end of the note. The note is read again at
    /// the write, after the editors save, and every line it had stays.
    @discardableResult
    func addTask(_ fields: TaskFields, to path: String, headingLine: Int?) -> Bool {
        guard let line = TaskLine.written(fields) else { return false }
        return afterEditors {
            self.addTaskNow(line, to: path, headingLine: headingLine)
        } otherwise: {
            self.report("The task could not be added to \(Vault.title(of: path)).", .failure)
        }
    }

    private func addTaskNow(_ line: String, to path: String, headingLine: Int?) -> Bool {
        guard let root, url(of: path) != nil, index.files.contains(path), isText(path) else { return false }
        do {
            try ownEdit(path, in: root, undo: .added(note: Vault.title(of: path))) { text in
                QuickCapture.append(line, to: text, headingLine: headingLine)
            }
            changed([path])
            requestSync()
            return true
        } catch {
            changed([path])
            return false
        }
    }

    /// [line], a task already written, at the end of [heading]'s section of
    /// [path] (made at the note's end when it is not there): Today's quick
    /// add to the scratchpad. It goes through the same gate as every other
    /// edit and can be taken back as New Task's can. The caller has had the
    /// editors save (`addToScratchpad`).
    func addTask(line: String, to path: String, heading: String) throws {
        guard let root else { throw CaptureFailure.noVault }
        defer {
            changed([path])
            requestSync()
        }
        try ownEdit(path, in: root, undo: .added(note: Vault.title(of: path))) { text in
            QuickCapture.append(line, to: text, heading: heading)
        }
        textual[path] = nil
    }

    // MARK: Whole notes

    /// The tasks of [path] sorted as the vault's Task Sorter plugin does:
    /// done and cancelled first in each section. False when none moved.
    @discardableResult
    func sortTasks(_ path: String) -> Bool {
        afterEditors {
            self.sortTasksNow(path)
        } otherwise: {
            if self.notice == nil { self.notice = "The tasks are in order already." }
        }
    }

    private func sortTasksNow(_ path: String) -> Bool {
        guard let root, url(of: path) != nil, index.files.contains(path) else { return false }
        var sorted = false
        do {
            try ownEdit(path, in: root, undo: .sorted(note: Vault.title(of: path))) { text in
                guard let result = TaskSorter.sort(text) else { return text }
                sorted = true
                return result
            }
        } catch {
            report("The tasks could not be sorted: \(error.localizedDescription)", .failure)
            return false
        }
        if sorted {
            changed([path])
            requestSync()
        }
        return sorted
    }

    /// Gives the block that starts on [line] of [path] and says [text] the
    /// id [id], read from the file first. False, with a notice, when the
    /// block changed since it was listed.
    @discardableResult
    func addBlockId(_ id: String, to path: String, line: Int, text: String) -> Bool {
        // Not through `afterEditors`: its callers need the answer at once
        // (the link is copied only when the id went in), and the one that
        // can meet an editor saves the editors itself first.
        guard writable(), let root, url(of: path) != nil, index.files.contains(path) else { return false }
        do {
            try ownEdit(path, in: root) { try BlockRefs.addId(id, toBlockAt: line, expected: text, in: $0) }
        } catch {
            report("\(Vault.title(of: path)) changed, so the block got no id. Nothing was written there.", .failure)
            changed([path])
            return false
        }
        changed([path])
        requestSync()
        return true
    }

    /// The notes that have the tag [tag] or one under it.
    func notes(tagged tag: String) -> [String] {
        let folded = Slugs.fold(tag.hasPrefix("#") ? String(tag.dropFirst()) : tag)
        return index.notes.values
            .filter { $0.parsed.tags.contains { Slugs.fold($0) == folded || Slugs.fold($0).hasPrefix(folded + "/") } }
            .map(\.path).sorted()
    }

    /// Renames the tag [old], and those under it, in every note that has it,
    /// once the editors have saved. The number of notes written.
    @discardableResult
    func renameTag(_ old: String, to new: String) async -> Int {
        await flushEditors()
        return writeTagRename(old, to: new)
    }

    /// The rename itself, on the files as they are.
    @discardableResult
    func writeTagRename(_ old: String, to new: String) -> Int {
        guard let root, TagRename.isValid(old), TagRename.isValid(new), writable() else { return 0 }
        var written: Set<String> = []
        // The notes are read, renamed and written several at a time.
        let paths = notes(tagged: old).filter { url(of: $0) != nil }
        let outcomes = VaultEdits.apply(paths, in: root) { TagRename.rename($0, from: old, to: new) }
        for (path, outcome) in zip(paths, outcomes) {
            switch outcome {
            case .success(let changedNote):
                places.markRead(path)
                if changedNote { written.insert(path) }
            case .failure(let error):
                report("\(Vault.title(of: path)) could not be written: \(error.localizedDescription)", .failure)
            }
        }
        if !written.isEmpty {
            changed(written)
            requestSync()
        }
        return written.count
    }

    // MARK: Replace in the vault

    /// The notes "Replace in Vault" reads: the `.md` files in [folder], or
    /// in the whole vault for "", without Obsidian's excluded files.
    func replaceScope(_ folder: String) -> [String] {
        index.files
            .filter { Vault.isNote($0) && !excluded.contains($0) && (folder.isEmpty || $0.hasPrefix(folder + "/")) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The matches of [pattern] in each note of [folder], read from disk:
    /// the notes with a match, in path order.
    func replaceMatches(_ pattern: VaultReplace.Pattern, in folder: String) async -> [NoteMatches] {
        guard let root else { return [] }
        let paths = replaceScope(folder)
        return await Task.detached {
            paths.compactMap { path -> NoteMatches? in
                guard let file = Self.file(path, in: root), let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
                let matches = VaultReplace.matches(in: text, pattern: pattern)
                return matches.isEmpty ? nil : NoteMatches(path: path, matches: matches)
            }
        }.value
    }

    /// Replaces the [chosen] matches of each note. Each note is read again
    /// and refused when its matches are not the [shown] ones; the rest are
    /// written with `write`, so the next sync commits them.
    func replace(_ pattern: VaultReplace.Pattern, shown: [NoteMatches], chosen: Set<MatchKey>) -> ReplaceSummary {
        var summary = ReplaceSummary()
        for note in shown {
            let ids = Set(note.matches.map(\.id).filter { chosen.contains(MatchKey(path: note.path, id: $0)) })
            guard !ids.isEmpty else { continue }
            guard let text = text(of: note.path) else {
                summary.refused.append(note.path)
                continue
            }
            do {
                let result = try VaultReplace.replace(in: text, pattern: pattern, shown: note.matches, chosen: ids)
                guard result != text else { continue }
                try write(result, to: note.path)
                summary.notes += 1
                summary.replacements += ids.count
            } catch {
                summary.refused.append(note.path)
            }
        }
        return summary
    }

    // MARK: History

    /// [text], an older text of [path], in the note's place, once the
    /// editors have saved: an editor with unsaved typing would write it
    /// over the restored text.
    func restore(_ text: String, to path: String) async throws {
        await flushEditors()
        try write(text, to: path)
    }

    /// The commits that changed [path], newest first; none outside a repository.
    func history(of path: String) async -> [Git.Revision] {
        guard let root, isRepository else { return [] }
        return (try? await Git(root: root).history(of: path)) ?? []
    }

    /// [revision]'s text of its note.
    func text(of revision: Git.Revision) async -> String? {
        guard let root else { return nil }
        return try? await Git(root: root).content(of: revision.path, at: revision.hash)
    }

    // MARK: Git

    /// Commit, pull and push now. With a conflict open, the conflicts show
    /// instead. In a read-only clone the sync is a pull that only
    /// fast-forwards, and when the person asked for it ([quiet] false) the
    /// notice says "Pulled" or "Up to date".
    func sync(quiet: Bool = false) async {
        guard let root else { return }
        refreshReadOnly()
        if readOnly { return await pullOnly(root, quiet: quiet) }
        if rebasing { return conflictStops += 1 }
        // What the editors hold is committed with the rest, and a pull
        // that changes the open note meets no unsaved text to lose to.
        await flushEditors()
        await run { try await self.clone(root).sync(message: Git.message()) }
    }

    /// Pull only: nothing is committed or pushed.
    func pull() async {
        guard let root else { return }
        refreshReadOnly()
        if readOnly { return await pullOnly(root, quiet: false) }
        if rebasing { return conflictStops += 1 }
        await flushEditors()
        await run { try await self.clone(root).pull() }
    }

    /// A read-only clone's sync: `git pull --ff-only`, no commit and no push.
    private func pullOnly(_ root: URL, quiet: Bool) async {
        var brought: Bool?
        await run { brought = try await self.clone(root).pullOnly() }
        if let brought, !quiet { report(brought ? "Pulled" : "Up to date", brought ? .success : .info) }
    }

    /// Runs a sync or a pull and says how it ended. The clone's config is
    /// read again first, unless it was just [checked]: what is new in it
    /// since the person's word asks again.
    private func run(checked: Bool = false, _ work: () async throws -> Void) async {
        guard let root, isRepository, !syncing else { return }
        syncing = true
        defer { syncing = false }
        if !checked {
            guard await trustsGit(root) else { return }
        }
        do {
            try await work()
            lastSync = Date()
            syncError = nil
            pushRefused = false
        } catch let stopped as Git.Stopped {
            rebasing = true
            unstashing = stopped.unstashed
            conflicts = stopped.conflicts
            conflictStops += 1
            syncError = stopped.description
        } catch let failure as Git.SyncFailure {
            syncError = failure.description
            switch failure {
            case .readOnlyDiverged:
                report(failure.description, .failure)
            case .pushRefusedReadOnly:
                // The key cannot write: the commits stay, and the person
                // may make the vault read-only, so Daftar stops committing.
                pushRefused = true
                report("This computer's key cannot write to the vault, so nothing was pushed. Your commits are kept.", .failure, offer: .makeReadOnly)
            }
        } catch {
            syncError = String(describing: error)
            // A hook's refusal is the person's to mend (a lint, an audit):
            // it is said at once, by its name, with the hook's last words.
            if let failure = error as? Git.Failure, let hook = failure.hook {
                let last = failure.output.split(separator: "\n").last.map(String.init) ?? ""
                report("The \(hook) hook stopped the commit, so nothing was synced" + (last.isEmpty ? "." : ": " + last), .failure)
            }
        }
        // The vault's own settings may have come with the pull.
        if let root = self.root { readVaultSettings(root) }
        await refreshStatus()
    }

    // MARK: The clone's own settings

    /// What Settings › This Vault › Vaults › This clone shows: the clone's own git config.
    struct CloneSettings: Equatable {
        var readOnly = false
        var address = ""
        var name = ""
        var email = ""
        /// `core.sshCommand` as the clone has it.
        var ssh = ""
    }

    /// The clone's own settings, read from its git config; nil outside a repository.
    func cloneSettings() async -> CloneSettings? {
        guard let root, isRepository else { return nil }
        let git = clone(root)
        return CloneSettings(
            readOnly: await git.isReadOnly(), address: await git.address() ?? "", name: await git.localConfig("user.name") ?? "",
            email: await git.localConfig("user.email") ?? "", ssh: await git.localConfig("core.sshCommand") ?? "")
    }

    /// Turns read-only on or off: only `daftar.readonly` changes. What the
    /// editors hold is saved first, while the vault may still be written.
    func setReadOnly(_ on: Bool) async {
        guard let root, isRepository else { return }
        if on { await flushEditors() }
        do {
            try await clone(root).setReadOnly(on)
        } catch {
            report("The vault's git config could not be written: \(error)", .failure)
        }
        refreshReadOnly()
        if readOnly { syncSoon?.cancel() }
        await refreshStatus()
    }

    /// Writes one key of the clone's own git config (`user.name`,
    /// `user.email`, `core.sshCommand`); an emptied field unsets it.
    /// What went wrong, or nil.
    func setCloneConfig(_ key: String, _ value: String) async -> String? {
        guard let root, isRepository else { return nil }
        do {
            try await clone(root).setLocalConfig(key, value)
            await trustOwn([key.lowercased()])
            return nil
        } catch {
            return String(describing: error)
        }
    }

    /// Sets the vault's address. Nothing is fetched until the next sync,
    /// which says so when the address does not answer. What went wrong, or nil.
    func setAddress(_ address: String) async -> String? {
        guard let root, isRepository else { return nil }
        do {
            try await clone(root).setAddress(address)
            await trustOwn(["remote.", "branch."])
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }

    // MARK: Conflicts

    /// Reads whether a rebase is open and the files it stopped on.
    func refreshConflicts(show: Bool = false) async {
        guard let root, isRepository else { return }
        let git = Git(root: root)
        await readStop(git)
        if rebasing, show { conflictStops += 1 }
        await refreshStatus()
    }

    private func readStop(_ git: Git) async {
        let stop = try? await git.openStop()
        let found = stop != nil ? ((try? await git.conflicts()) ?? []) : []
        // Of the vault that was open when it was asked.
        guard root?.path == git.root.path else { return }
        rebasing = stop != nil
        unstashing = stop == .unstash
        conflicts = found
    }

    /// Resolves every file as chosen, goes on with the rebase and pushes;
    /// where the stop is not a rebase, the changes are as they were before
    /// the pull, not committed, and the next sync commits them.
    /// Returns false when the next replayed commit stopped on a conflict too,
    /// or something failed; `conflicts` then holds what is open.
    func finishConflicts(_ resolutions: [(Git.Conflicted, Git.Resolution)]) async -> Bool {
        guard let root, rebasing, !syncing, writable() else { return false }
        syncing = true
        defer { syncing = false }
        let git = clone(root)
        do {
            let open = unstashing ? try await git.finishUnstash(resolutions) : try await git.finishRebase(resolutions)
            changed(Set(resolutions.map(\.0.path)))
            if open.isEmpty {
                rebasing = false
                unstashing = false
                conflicts = []
                lastSync = Date()
                syncError = nil
            } else {
                conflicts = open
                syncError = Git.Stopped(conflicts: open).description
            }
        } catch {
            syncError = String(describing: error)
            report("The sync could not go on: \(error)", .failure)
            await readStop(git)
        }
        await refreshStatus()
        return !rebasing
    }

    /// Ends the open rebase: the branch is as it was before the pull, and
    /// the next sync pulls again. What the person wrote in other notes
    /// while the conflict was open stays (`Git.abortRebase`).
    func abortConflicts() async {
        guard let root, rebasing, !unstashing, !syncing, writable() else { return }
        // What the editors hold is on disk before the tree is reset.
        await flushEditors()
        syncing = true
        defer { syncing = false }
        do {
            let copies = try await Git(root: root).abortRebase()
            syncError = nil
            notice = "The sync was stopped. Your commits are as they were before the pull, and what you wrote since is kept."
                + (copies.isEmpty ? "" : " A copy was made of \(copies.joined(separator: ", ")).")
        } catch {
            report("The sync could not be stopped: \(error)", .failure)
        }
        await refreshConflicts()
    }

    func refreshStatus() async {
        guard let root, isRepository else { return }
        refreshReadOnly()
        let status = try? await Git(root: root).status()
        // Asked of the vault that was open: not shown for the one open now.
        guard self.root == root else { return }
        gitStatus = status
    }

    /// After an edit: a sync a little later, when automatic sync is on, so
    /// that several ticks in a row make one commit.
    private func requestSync() {
        guard settings.syncInterval > 0, !rebasing, !readOnly else { return }
        syncSoon?.cancel()
        syncSoon = Task {
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, !rebasing else { return }
            await sync(quiet: true)
        }
    }

    func scheduleAutoSync() {
        autoSync?.cancel()
        let minutes = settings.syncInterval
        guard minutes > 0, isRepository else { return }
        autoSync = Task {
            while !Task.isCancelled {
                // Automatic sync waits while a conflict is open.
                if !rebasing { await sync(quiet: true) }
                try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            }
        }
    }

    // MARK: Questions the views ask

    /// Week notes of the calendar, read from the index's copy of the files;
    /// read again only after the index changed, not at each drawing of Today.
    func calendarDays(from start: Day, count: Int) -> [CalendarDay] {
        if let memo = calendarMemo, memo.generation == indexGeneration, memo.start == start, memo.count == count { return memo.days }
        let days = readCalendarDays(from: start, count: count)
        calendarMemo = (indexGeneration, start, count, days)
        return days
    }

    @ObservationIgnored private var calendarMemo: (generation: Int, start: Day, count: Int, days: [CalendarDay])?

    private func readCalendarDays(from start: Day, count: Int) -> [CalendarDay] {
        var paths: [String] = []
        for offset in stride(from: 0, to: count, by: 1) {
            let path = CalendarWeek.path(for: start.adding(days: offset))
            if !paths.contains(path) { paths.append(path) }
        }
        let end = start.adding(days: count)
        return paths.flatMap { path -> [CalendarDay] in
            guard index.files.contains(path), let text = text(of: path) else { return [] }
            return CalendarWeek.parse(text, path: path)
        }.filter { $0.day >= start && $0.day < end }
    }

    typealias TaskGroups = TaskLists.Groups

    /// Open tasks by the day they belong to: due, else scheduled
    /// (`TaskLists.groups`). Kept for the index, the hidden files, the task
    /// folders and the day it was made for: the Today page and the
    /// sidebar's badges ask at every drawing.
    func taskGroups(today: Day = .today(), days: Int = 7, focus: AreaScope? = nil) -> TaskGroups {
        let key = TaskGroupsKey(
            generation: indexGeneration, hidden: hiddenRevision, today: today, days: days, folders: settings.taskFolders, focus: focus,
            areas: focus == nil ? Areas() : areas, shopping: settings.shoppingNote)
        if let memo = taskGroupsMemo.first(where: { $0.key == key }) { return memo.groups }
        let jobs = focus == nil ? JobNotes() : jobNotes, areas = areas
        let groups = Self.taskGroups(index, excluded: excluded, today: today, days: days, folders: settings.taskFolders, shopping: key.shopping) {
            areas.holds($0, in: focus, jobs: jobs)
        }
        // A few kept: a focused page asks for the whole groups too (its empty state), and the sidebar for its own.
        taskGroupsMemo = [(key, groups)] + taskGroupsMemo.filter { $0.key.generation == key.generation }.prefix(3)
        return groups
    }

    private struct TaskGroupsKey: Equatable {
        var generation: Int
        var hidden: Int
        var today: Day
        var days: Int
        var folders: [String]
        var focus: AreaScope?
        var areas: Areas
        var shopping: String?
    }

    @ObservationIgnored private var taskGroupsMemo: [(key: TaskGroupsKey, groups: TaskGroups)] = []

    /// Upcoming's days for [today] (`Upcoming`), from the open tasks of the
    /// files not hidden. Kept as `taskGroups` is: the page asks at every
    /// drawing, and a large vault has tens of thousands of tasks.
    func upcoming(today: Day = .today(), focus: AreaScope? = nil) -> Upcoming { ahead(today, focus: focus).upcoming }

    /// Today's Do today when nothing is due (`EmptyStates.doToday`): the
    /// next dated open task of the files not hidden, kept as `upcoming` is.
    func nothingDue(today: Day = .today(), focus: AreaScope? = nil) -> EmptyState { ahead(today, focus: focus).calm }

    private func ahead(_ today: Day, focus: AreaScope?) -> (upcoming: Upcoming, calm: EmptyState) {
        let key = AheadKey(
            generation: indexGeneration, hidden: hiddenRevision, today: today, focus: focus, areas: focus == nil ? Areas() : areas,
            shopping: settings.shoppingNote)
        if let memo = aheadMemo, memo.key == key { return memo.value }
        let excluded = excluded, statuses = index.statuses, areas = areas, jobs = focus == nil ? JobNotes() : jobNotes
        let tasks = index.notes.values
            .filter { !$0.parsed.tasks.isEmpty && $0.path != key.shopping && !excluded.contains($0.path) && areas.holds($0.path, in: focus, jobs: jobs) }
            .flatMap { note in note.parsed.tasks.map { VaultTask(path: note.path, task: $0) } }
        let value = (Upcoming(tasks, today: today, statuses: statuses), EmptyStates.doToday(tasks, today: today, statuses: statuses))
        aheadMemo = (key, value)
        return value
    }

    private struct AheadKey: Equatable {
        var generation: Int
        var hidden: Int
        var today: Day
        var focus: AreaScope?
        var areas: Areas
        var shopping: String?
    }

    @ObservationIgnored private var aheadMemo: (key: AheadKey, value: (upcoming: Upcoming, calm: EmptyState))?

    /// What expires and what comes each year (`DatesAhead`), from the files not hidden, kept as `upcoming` is.
    func datesAhead(today: Day = .today()) -> DatesAhead {
        let key = DatesKey(generation: indexGeneration, hidden: hiddenRevision, today: today, months: settings.aheadMonths)
        if let memo = datesMemo, memo.key == key { return memo.dates }
        let excluded = excluded
        let dates = DatesAhead(index.dates { excluded.contains($0) }, today: today, months: key.months)
        datesMemo = (key, dates)
        return dates
    }

    private struct DatesKey: Equatable {
        var generation: Int
        var hidden: Int
        var today: Day
        var months: Int
    }

    @ObservationIgnored private var datesMemo: (key: DatesKey, dates: DatesAhead)?

    /// The late tasks of the guided review (`GuidedReview.late`), of the files not hidden, narrowed to [focus].
    /// Kept as `upcoming` is: the Review place counts them at each drawing.
    func lateTasks(today: Day = .today(), focus: AreaScope? = nil) -> [GuidedReview.Late] {
        let ahead = AheadKey(
            generation: indexGeneration, hidden: hiddenRevision, today: today, focus: focus, areas: focus == nil ? Areas() : areas,
            shopping: settings.shoppingNote)
        let key = LateKey(ahead: ahead, folders: settings.taskFolders)
        if let memo = lateMemo, memo.key == key { return memo.late }
        let excluded = excluded, areas = areas, jobs = focus == nil ? JobNotes() : jobNotes
        let late = GuidedReview.late(
            listedTasks { !excluded.contains($0) && areas.holds($0, in: focus, jobs: jobs) }, today: today, statuses: index.statuses)
        lateMemo = (key, late)
        return late
    }

    private struct LateKey: Equatable {
        var ahead: AheadKey
        var folders: [String]
    }

    @ObservationIgnored private var lateMemo: (key: LateKey, late: [GuidedReview.Late])?

    /// Every task of the notes [keep] keeps, less what the task lists leave out: checklist items and the shopping list's.
    func listedTasks(_ keep: (String) -> Bool) -> [VaultTask] {
        let folders = settings.taskFolders, shopping = settings.shoppingNote
        return index.notes.values.filter { !$0.parsed.tasks.isEmpty && $0.path != shopping && keep($0.path) }
            .flatMap { note in note.parsed.tasks.lazy.map { VaultTask(path: note.path, task: $0) }.filter { !TaskLists.isChecklist($0, folders: folders) } }
    }

    nonisolated static func taskGroups(_ index: VaultIndex, excluded: ExcludedFiles, today: Day, days: Int, folders: [String] = [],
                                       shopping: String? = nil, keep: @escaping (String) -> Bool = { _ in true }) -> TaskGroups {
        let tasks = index.notes.values.lazy
            .filter { !$0.parsed.tasks.isEmpty && $0.path != shopping && !excluded.contains($0.path) && keep($0.path) }
            .flatMap { note in note.parsed.tasks.lazy.map { VaultTask(path: note.path, task: $0) } }
        return TaskLists.groups(tasks, today: today, days: days, statuses: index.statuses, folders: folders)
    }

    /// A list of tasks cut into projects, with sub-tasks under their parents (`TaskLists.sections`).
    func taskSections(_ tasks: [VaultTask]) -> [TaskLists.Section] {
        TaskLists.sections(tasks, statuses: index.statuses) { index.notes[$0]?.parsed.tasks ?? [] }
    }

    /// Every file for the switcher, best first (`QuickSwitcher`): every
    /// word, in any order, in the name, an alias or the folders, and a word
    /// with a `/` in the path.
    func quickOpen(_ query: String, recent: [String], limit: Int = 100) -> [String] {
        switcher(query, recent: recent, limit: limit).paths
    }

    func switcher(_ query: String, recent: [String], limit: Int = 100) -> QuickSwitcher.Ranking {
        let present = recent.filter { index.files.contains($0) && !excluded.contains($0) }
        return QuickSwitcher.ranking(query, in: quickOpenCandidates(), recent: present, limit: limit)
    }

    /// ⌘P's rows: files, or with `Note#Heading` the headings of the note
    /// that matches best, of [current] when the note part is empty.
    func switcherRows(_ query: String, recent: [String], current: String?) -> (rows: [SwitcherRow], loose: Bool) {
        guard let (file, heading) = QuickSwitcher.heading(in: query) else {
            let ranking = switcher(query, recent: recent)
            return (ranking.paths.map { SwitcherRow(path: $0, heading: nil) }, ranking.loose)
        }
        let path = file.isEmpty ? current : switcher(file, recent: recent).paths.first(where: Vault.isNote)
        guard let path, let headings = index.notes[path]?.parsed.headings else { return ([], false) }
        return (QuickSwitcher.headings(heading, in: headings).map { SwitcherRow(path: path, heading: $0) }, false)
    }

    /// The files the switcher can offer, notes and attachments, folded once
    /// for each version of the index rather than on every keystroke.
    @ObservationIgnored private var candidates: (revision: Int, files: Int, items: [QuickSwitcher.Candidate])?
    /// Each file's candidate, with the aliases it was folded from and
    /// whether it is hidden, for a [hiddenRevision]: a save folds its own
    /// note again, not the 20,000 others.
    @ObservationIgnored private var folded = FoldedCandidates()
    @ObservationIgnored private var prewarming: Task<Void, Never>?

    struct FoldedCandidates: Sendable {
        var hidden = -1
        var entries: [String: Entry] = [:]

        struct Entry: Sendable {
            var aliases: [String]
            var hidden: Bool
            var candidate: QuickSwitcher.Candidate
        }

        /// The candidates of [index]'s files, reusing each one whose aliases did not change.
        mutating func update(_ index: VaultIndex, excluded: ExcludedFiles, hidden revision: Int) -> [QuickSwitcher.Candidate] {
            if hidden != revision { self = FoldedCandidates(hidden: revision) }
            var fresh: [String: Entry] = [:]
            fresh.reserveCapacity(index.files.count)
            var items: [QuickSwitcher.Candidate] = []
            items.reserveCapacity(index.files.count)
            for path in index.files {
                let aliases = index.notes[path]?.parsed.aliases ?? []
                let deprecated = index.concept(of: path)?.isDeprecated == true
                let entry: Entry
                if let known = entries[path], known.aliases == aliases, known.candidate.deprecated == deprecated {
                    entry = known
                } else {
                    entry = Entry(aliases: aliases, hidden: excluded.contains(path),
                        candidate: QuickSwitcher.Candidate(path: path, title: Vault.title(of: path), aliases: aliases, deprecated: deprecated))
                }
                fresh[path] = entry
                if !entry.hidden { items.append(entry.candidate) }
            }
            entries = fresh
            return items
        }
    }

    private func quickOpenCandidates() -> [QuickSwitcher.Candidate] {
        if let candidates, candidates.revision == revision, candidates.files == index.files.count { return candidates.items }
        let items = folded.update(index, excluded: excluded, hidden: hiddenRevision)
        candidates = (revision, index.files.count, items)
        return items
    }

    /// The switcher's candidates for the index as it is now, made off the
    /// main thread after the index changed, so the next key in quick open
    /// or the sidebar's search does not fold the vault's names first.
    private func prewarmCandidates() {
        prewarming?.cancel()
        let index = index, excluded = excluded, hidden = hiddenRevision, revision = revision, files = index.files.count
        let start = folded
        prewarming = Task {
            let (items, made) = await Task.detached(priority: .utility) {
                var folded = start
                let items = folded.update(index, excluded: excluded, hidden: hidden)
                return (items, folded)
            }.value
            guard !Task.isCancelled, self.revision == revision, self.hiddenRevision == hidden, self.candidates?.revision != revision else { return }
            self.folded = made
            self.candidates = (revision, files, items)
        }
    }

}

/// A place in [source] that names a note without linking to it.
struct MentionHit: Hashable {
    var source: String
    var mention: UnlinkedMentions.Mention
}

/// A row of ⌘P: a file, or a heading in a note.
struct SwitcherRow: Hashable {
    var path: String
    var heading: Heading?
}

/// A file command's effect, for the windows and editors that show the files.
enum VaultChange {
    /// Where each file went, and the notes whose links were rewritten.
    case moved([String: String], touched: Set<String>)
    /// A file or a folder went to the Trash.
    case deleted(String)
}

/// Why the store did not touch a file.
enum StoreError: LocalizedError {
    case gone(String)
    case outside(String)
    case notText(String)

    var errorDescription: String? {
        switch self {
        case .notText(let path): "“\(path)” is not UTF-8 text, so it is not written over"
        case .gone(let path): "“\(path)” is no longer in the vault"
        case .outside(let path): "“\(path)” is outside the vault"
        }
    }
}

/// One note's matches for "Replace in Vault".
struct NoteMatches: Sendable, Identifiable, Equatable {
    var path: String
    var matches: [VaultReplace.Match]
    var id: String { path }
}

/// A match of a note, for the checkboxes of "Replace in Vault".
struct MatchKey: Hashable {
    var path: String
    var id: Int
}

/// What "Replace in Vault" did.
struct ReplaceSummary: Equatable {
    var notes = 0
    var replacements = 0
    /// The notes that changed after the preview, or could not be read or written.
    var refused: [String] = []
}
