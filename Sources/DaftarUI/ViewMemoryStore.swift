import DaftarCore
import Foundation
import Observation

/// How the person left the views of the open vault, kept across launches:
/// one file for each vault in the state folder, `view-<hash>.json`, written
/// a second after a change and when the app quits, as the reading places
/// are. Each choice is a property of its own, so a view that reads one is
/// not drawn again for another. With no vault open nothing is written.
@MainActor @Observable
final class ViewMemoryStore {
    var inspector = true { didSet { if inspector != oldValue { later() } } }
    var jobClosed = false { didSet { if jobClosed != oldValue { later() } } }
    var sidebarTagsOpen = false { didSet { if sidebarTagsOpen != oldValue { later() } } }
    var sidebarUpdatedOpen = true { didSet { if sidebarUpdatedOpen != oldValue { later() } } }
    var problemsFilter = Problems.Filter.all { didSet { if problemsFilter != oldValue { later() } } }
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var save: Task<Void, Never>?
    @ObservationIgnored private var taking = false

    init() {}

    static func file(of root: URL, in directory: URL) -> URL { directory.appending(path: "view-\(VaultTabs.hash(of: root)).json") }

    /// Everything kept, as the file has it.
    var memory: ViewMemory {
        var memory = ViewMemory()
        memory.inspector = inspector
        memory.jobClosed = jobClosed
        memory.sidebarTagsOpen = sidebarTagsOpen
        memory.sidebarUpdatedOpen = sidebarUpdatedOpen
        memory.problems = problemsFilter
        return memory
    }

    /// The views of the vault at [root], kept in [directory]. What the
    /// vault before was waiting to write is written to its own file first.
    func load(root: URL, directory: URL) {
        write()
        let file = Self.file(of: root, in: directory)
        self.file = file
        take((try? Data(contentsOf: file)).map(ViewMemory.init(data:)) ?? ViewMemory())
    }

    private func take(_ memory: ViewMemory) {
        taking = true
        defer { taking = false }
        inspector = memory.inspector
        jobClosed = memory.jobClosed
        sidebarTagsOpen = memory.sidebarTagsOpen
        sidebarUpdatedOpen = memory.sidebarUpdatedOpen
        problemsFilter = memory.problems
    }

    private func later() {
        guard file != nil, !taking else { return }
        save?.cancel()
        save = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    /// Now, if anything is waiting to be written.
    func write() {
        guard let save, let file else { return }
        save.cancel()
        self.save = nil
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? memory.data.write(to: file, options: .atomic)
    }
}

extension WindowTabs {
    /// The tabs of a window take what is kept for the vault: at the
    /// window's start and when its vault changes.
    func take(_ memory: ViewMemoryStore) {
        for tab in tabs where tab.inspector != memory.inspector { tab.inspector = memory.inspector }
    }
}
