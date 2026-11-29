/// The names of a window's tabs. A tab shows its note's title, and two notes
/// in different folders may share one (every folder note, every `CLAUDE.md`,
/// a `Tools.md` for each company): such a tab also names the folder that
/// tells it apart, `Tools — Baly`.
public enum TabTitles {
    /// Between a title and the folder that tells it apart.
    public static let separator = " — "

    /// For each tab's note, the folder to say after its title: the nearest
    /// folder above it that no other tab's note of the same title has in
    /// that place. Nil for a title no other tab shares, for a tab with no
    /// note (a page, the home page), and for a note at the vault's top.
    /// Two tabs on the same note are one note: they need no folder.
    public static func folders(_ paths: [String?]) -> [String?] {
        // The folders above each note, the nearest first.
        let above: [[Substring]?] = paths.map { path in path.map { Array($0.split(separator: "/").dropLast().reversed()) } }
        var sharing: [String: Set<String>] = [:]
        for path in paths.compactMap({ $0 }) { sharing[Vault.title(of: path), default: []].insert(path) }
        return paths.indices.map { place in
            guard let path = paths[place], let own = above[place], let others = sharing[Vault.title(of: path)], others.count > 1 else { return nil }
            // The other notes of this title that still look the same, a folder higher at each step.
            var same = others.subtracting([path]).map { Array($0.split(separator: "/").dropLast().reversed()) }
            for (depth, folder) in own.enumerated() {
                same = same.filter { $0.count > depth && $0[depth] == folder }
                if same.isEmpty { return String(folder) }
            }
            // Every folder above it is above another one too: its topmost says the most.
            return own.last.map(String.init)
        }
    }

    /// Each tab's title as text: the note's title, with its folder after it
    /// when another tab has the same title, and "" for a tab with no note.
    public static func disambiguated(_ paths: [String?]) -> [String] {
        zip(paths, folders(paths)).map { path, folder in
            guard let path else { return "" }
            return Vault.title(of: path) + (folder.map { separator + $0 } ?? "")
        }
    }
}
