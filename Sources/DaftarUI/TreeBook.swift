import DaftarCore
import Foundation
import Observation
import SwiftUI

/// Which folders of the sidebar's tree are open in one vault
/// (`TreeExpansion`), shared by every window and written to
/// `tree-<hash>.json` in the state folder a second after the last change,
/// and when the app quits, as the reading places are. Without a file it
/// lives only as long as the app.
@MainActor @Observable
final class TreeBook {
    /// Set only when it changes: a note opened in a folder that is open
    /// already draws no row again.
    private(set) var expansion = TreeExpansion()
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var save: Task<Void, Never>?

    init() {}

    /// The tree of the vault at [root], kept in [directory].
    func load(root: URL, directory: URL) {
        write()
        let file = directory.appending(path: "tree-\(VaultTabs.hash(of: root)).json")
        self.file = file
        let read = (try? Data(contentsOf: file)).map(TreeExpansion.init(data:)) ?? TreeExpansion()
        if read != expansion { expansion = read }
    }

    /// The vault is left: what waits is written to its file, and nothing of it stays.
    func leave() {
        write()
        file = nil
        if expansion != TreeExpansion() { expansion = TreeExpansion() }
    }

    func isOpen(_ folder: String) -> Bool { expansion.isOpen(folder) }

    func set(_ folder: String, open: Bool) { take(expansion.setting(folder, open: open)) }

    func toggle(_ folder: String) { take(expansion.toggled(folder)) }

    /// Opens the folders [path] is in. True when one of them was shut.
    @discardableResult func reveal(_ path: String) -> Bool { take(expansion.revealing(path)) }

    /// The Tags section as the person left it, nil while they have not
    /// opened or shut it: then it is as `sidebar.tags_folded` says.
    var tags: Bool? {
        get { expansion.tags }
        set {
            var next = expansion
            next.tags = newValue
            take(next)
        }
    }

    var areas: Bool {
        get { expansion.areas }
        set {
            var next = expansion
            next.areas = newValue
            take(next)
        }
    }

    /// A folder's disclosure triangle.
    func binding(_ folder: String) -> Binding<Bool> {
        Binding { [weak self] in self?.isOpen(folder) ?? false } set: { [weak self] in self?.set(folder, open: $0) }
    }

    /// After a move or a delete: an open folder is open where it went, and
    /// one that is no longer among [folders] is forgotten.
    func follow(_ change: VaultChange, folders: Set<String>) {
        switch change {
        case .moved(let moves, _): take(expansion.following(moves).pruned(to: folders))
        case .deleted: take(expansion.pruned(to: folders))
        }
    }

    /// The vault is read: the folders that are not in it any more are forgotten.
    func prune(to folders: Set<String>) { take(expansion.pruned(to: folders)) }

    @discardableResult private func take(_ next: TreeExpansion) -> Bool {
        guard next != expansion else { return false }
        expansion = next
        later()
        return true
    }

    private func later() {
        guard file != nil else { return }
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
        try? expansion.data.write(to: file, options: .atomic)
    }
}
