import Foundation

/// Which folders of the file tree are open, and which of the sidebar's
/// folding sections. The app's own state of one vault, never the vault's:
/// kept in the state folder, so a search, a new window and a new launch
/// show the tree as it was left.
public struct TreeExpansion: Equatable, Sendable {
    /// The open folders, by vault path.
    public private(set) var open: Set<String>
    /// The Tags section is open, as the person left it; nil until they
    /// open or shut it, and then it is as `sidebar.tags_folded` says (`tagsOpen`).
    public var tags: Bool?
    /// The Areas section is open.
    public var areas: Bool

    public init(open: Set<String> = [], tags: Bool? = nil, areas: Bool = true) {
        self.open = open
        self.tags = tags
        self.areas = areas
    }

    public func isOpen(_ folder: String) -> Bool { open.contains(folder) }

    /// Whether Tags is open, where `sidebar.tags_folded` is [folded]: as the
    /// person left it, else as the vault says it starts.
    public func tagsOpen(folded: Bool) -> Bool { tags ?? !folded }

    /// The folders [path] is in, the outermost first: `A/B/Note.md` is in `A` and `A/B`.
    public static func ancestors(of path: String) -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count > 1 else { return [] }
        var out: [String] = []
        var folder = ""
        for part in parts.dropLast() {
            folder = folder.isEmpty ? String(part) : folder + "/" + part
            out.append(folder)
        }
        return out
    }

    /// The path of the tree's row that shows [path]: a folder note
    /// (`A/B/B.md`) is not a row of its own but its folder's (`A/B`), as
    /// `VaultIndex` builds the tree.
    public static func row(of path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count > 1, parts[parts.count - 1] == parts[parts.count - 2] + ".md" else { return path }
        return parts.dropLast().joined(separator: "/")
    }

    /// With every folder [path] is in open, so its row is in the tree.
    /// The same value when they are open already.
    public func revealing(_ path: String) -> TreeExpansion {
        var next = self
        next.open.formUnion(Self.ancestors(of: path))
        return next
    }

    /// With [folder] shut when it was open, and open when it was shut.
    public func toggled(_ folder: String) -> TreeExpansion { setting(folder, open: !isOpen(folder)) }

    public func setting(_ folder: String, open isOpen: Bool) -> TreeExpansion {
        var next = self
        if isOpen { next.open.insert(folder) } else { next.open.remove(folder) }
        return next
    }

    /// After a move or a rename: [moves] maps each file's old path to its
    /// new one. An open folder whose files went to another folder with the
    /// rest of their path unchanged is open there too: a renamed or moved
    /// folder stays as it was. The old name is not taken out here, since a
    /// folder that only lost one file is still there: `pruned` drops what
    /// is gone.
    public func following(_ moves: [String: String]) -> TreeExpansion {
        guard !open.isEmpty, !moves.isEmpty else { return self }
        var next = self
        for (old, new) in moves {
            for folder in Self.ancestors(of: old) where open.contains(folder) {
                let rest = old.dropFirst(folder.count)
                guard new.hasSuffix(rest), new.count > rest.count else { continue }
                let target = String(new.dropLast(rest.count))
                if target != folder { next.open.insert(target) }
            }
        }
        return next
    }

    /// Only the folders that are in [folders]: one deleted, renamed or
    /// moved away is forgotten, so the file does not grow for ever.
    public func pruned(to folders: Set<String>) -> TreeExpansion {
        guard !open.isSubset(of: folders) else { return self }
        var next = self
        next.open.formIntersection(folders)
        return next
    }

    /// Every folder of [tree], at any depth.
    public static func folders(in tree: [TreeNode]) -> Set<String> {
        var out = Set<String>()
        func walk(_ nodes: [TreeNode]) {
            for node in nodes {
                guard let children = node.children else { continue }
                out.insert(node.path)
                walk(children)
            }
        }
        walk(tree)
        return out
    }

    // MARK: The file

    private struct File: Codable {
        var open: [String]?
        var tags: Bool?
        var areas: Bool?
    }

    /// `{"areas": true, "open": ["Notes", "Notes/Work"], "tags": false}`, the folders in order.
    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(File(open: open.sorted(), tags: tags, areas: areas))) ?? Data()
    }

    /// From a file; one that cannot be read, or lacks a key, gives the defaults for it.
    public init(data: Data) {
        let file = try? JSONDecoder().decode(File.self, from: data)
        self.init(open: Set(file?.open ?? []), tags: file?.tags, areas: file?.areas ?? true)
    }
}
