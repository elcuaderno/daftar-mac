import DaftarCore
import Foundation
import Observation

/// What the sidebar's list shows of the vault, kept apart from the store:
/// the list reads only these, and each is set only when it changed. A save
/// changes the index and marks the note read, which redrew the whole list
/// and every row at each autosave; it changes nothing here, so nothing is
/// drawn again.
@MainActor @Observable
final class SidebarFacts {
    /// The tree, without the excluded files.
    private(set) var tree: [TreeNode] = []
    /// Every file of the vault, for the bookmarks that name one.
    private(set) var files: Set<String> = []
    /// The notes changed on disk since they were read, newest first, with when.
    private(set) var updated: [Updated] = []
    /// The same notes, for a row's dot.
    private(set) var updatedPaths: Set<String> = []
    private(set) var tagTree: [TagNode] = []
    private(set) var tagCount = 0
    /// What the places' rows count (`docs/specs/redesign.md`, 3.2), for
    /// [Counts.day]; the Review Cards due are the drill deck's own.
    private(set) var counts = Counts(day: .today())

    struct Updated: Equatable {
        var path: String
        var modified: Date?
    }

    struct Counts: Equatable {
        var day: Day
        var places = PlaceCounts()
        /// Today's, Tasks' and Waiting's counts under each focus a window has (section 3.2).
        var narrowed: [AreaScope: PlaceCounts] = [:]
    }

    /// The focuses the windows have, whose work counts are read too.
    @ObservationIgnored private(set) var focuses: Set<AreaScope> = []

    /// The counts a window with [focus] shows: the work counts (Today,
    /// Tasks, Waiting) of its area, the others whole. A focus asked for the
    /// first time is counted off the main thread, and shows the whole
    /// counts until then.
    func places(for focus: AreaScope?, store: VaultStore) -> PlaceCounts {
        guard let focus else { return counts.places }
        if !focuses.contains(focus) {
            focuses.insert(focus)
            Task { @MainActor [weak self, weak store] in
                guard let self, let store else { return }
                self.recount(store, day: self.counts.day)
            }
        }
        var places = counts.places
        if let narrowed = counts.narrowed[focus] {
            places.today = narrowed.today
            places.tasks = narrowed.tasks
            places.waiting = narrowed.waiting
        }
        return places
    }

    @ObservationIgnored private weak var store: VaultStore?

    init(store: VaultStore) {
        self.store = store
        follow()
    }

    /// Reads what the facts are made from, and is told once when any of it changes.
    private func follow() {
        guard let store else { return }
        withObservationTracking {
            _ = (
                store.index.files, store.excluded, store.places.reads, store.settings.scratchpadNote, store.settings.jobKeys,
                store.settings.workSettings, store.settings.taskFolders, store.settings.areas
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        refresh()
    }

    private func refresh() {
        guard let store else { return }
        let index = store.index
        let tree = store.tree
        if tree != self.tree { self.tree = tree }
        if index.files != files { files = index.files }
        let updated = store.updatedSinceRead.map { Updated(path: $0, modified: index.notes[$0]?.modified) }
        if updated != self.updated {
            self.updated = updated
            updatedPaths = Set(updated.map(\.path))
        }
        if index.tagTree != tagTree { tagTree = index.tagTree }
        if index.tags.count != tagCount { tagCount = index.tags.count }
        recount(store, day: .today(), updated: updated.count)
    }

    /// The counts being read; the newest asked is the one kept.
    @ObservationIgnored private var counting: Task<Void, Never>?
    /// What the counts being read, or read last, were made from.
    @ObservationIgnored private var basis: Basis?

    /// What the counts are made from: the store's [VaultStore.revision] says
    /// whether the index or the hidden files changed, without comparing them.
    private struct Basis: Equatable {
        var revision: Int
        var root: URL?
        var day: Day
        var inbox: String
        var folders: [String]
        var work: WorkSettings
        var jobs: JobKeys
        var updated: Int
        var areas: Areas
        var focuses: Set<AreaScope>
    }

    /// Reads the places' counts again, off the main thread, from the index as
    /// it is now; nothing when nothing they are made from changed (a note
    /// opened and marked read, a tag folded). [updated] is how many notes
    /// changed since they were read, the sidebar's own list.
    func recount(_ store: VaultStore, day: Day, updated: Int? = nil) {
        let settings = store.settings
        let basis = Basis(
            revision: store.revision, root: store.root, day: day, inbox: store.scratchpadPath, folders: settings.taskFolders,
            work: settings.workSettings, jobs: settings.jobKeys, updated: updated ?? self.updated.count, areas: settings.areas,
            focuses: focuses)
        guard basis != self.basis else { return }
        self.basis = basis
        counting?.cancel()
        counting = Task { [weak self] in
            let counts = await Self.counts(store, day: day, updated: basis.updated)
            guard !Task.isCancelled, let self, counts != self.counts else { return }
            self.counts = counts
        }
    }

    /// The counts for [day], from the store; every walk of the vault, and the
    /// read of the inbox note, off the main thread.
    static func counts(_ store: VaultStore, day: Day, updated: Int) async -> Counts {
        let index = store.index, excluded = store.excluded, root = store.root, inboxPath = Slugs.fold(store.scratchpadPath)
        let settings = store.settings, folders = settings.taskFolders, keys = settings.jobKeys, workSettings = settings.workSettings
        let areas = settings.areas, focuses = store.sidebar.focuses
        return await Task.detached(priority: .utility) {
            let groups = VaultStore.taskGroups(index, excluded: excluded, today: day, days: 0, folders: folders)
            let work = WorkItems(index: index, settings: workSettings) { !excluded.contains($0) }
            let jobs = JobSearch(index: index, keys: keys) { !excluded.contains($0) }
            let inbox = root.flatMap { root in
                index.files.first { Slugs.fold($0) == inboxPath }.flatMap { try? String(contentsOf: root.appending(path: $0), encoding: .utf8) }
            }
            var places = PlaceCounts(
                today: day, inbox: inbox, groups: groups, work: work, jobs: jobs, keys: keys, cardsDue: 0, files: index.files, updated: updated)
            var narrowed: [AreaScope: PlaceCounts] = [:]
            if !areas.isEmpty {
                let jobNotes = JobNotes(index: index)
                let open = areas.openCounts(work.tasks, jobs: jobNotes, statuses: work.statuses)
                places.areas = open.areas
                places.noArea = open.none
                for focus in focuses where areas.kept(focus.id) != nil {
                    let keep = { (path: String) in areas.holds(path, in: focus, jobs: jobNotes) }
                    let tasks = VaultStore.taskGroups(index, excluded: excluded, today: day, days: 0, folders: folders, keep: keep)
                    narrowed[focus] = PlaceCounts(
                        today: tasks.overdue.count + tasks.today.count,
                        tasks: work.ready(today: day, within: keep).reduce(0) { $0 + $1.tasks.count },
                        waiting: work.waiting(within: keep).reduce(0) { $0 + $1.tasks.count })
                }
            }
            return Counts(day: day, places: places, narrowed: narrowed)
        }.value
    }
}
