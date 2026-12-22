import CryptoKit
import Foundation

/// Whether the app may run git in a vault's folder. Git runs what the
/// clone's own config and hooks name (`core.fsmonitor` at a `git status`),
/// and a folder that came as an archive, on a disk or through a shared
/// drive brings its `.git` with it. So what a clone has beyond a list of
/// harmless keys is shown, and git waits for the person's word. The rules
/// are `docs/specs/git-trust.md` in daftar-linux.
public enum GitTrust {
    /// One thing of the clone the person is asked about.
    public struct Item: Sendable, Hashable, Identifiable {
        /// The key as git writes it (its section and last part in lower
        /// case), `hook`, or `repository`.
        public var key: String
        /// The key's value, the hook's name, or the inner repository's folder.
        public var value: String
        /// The hash of a hook's text, so another text under its name asks again.
        public var content: String
        public var id: String { key + "=" + value + content }

        public init(key: String, value: String, content: String = "") {
            self.key = key
            self.value = value
            self.content = content
        }

        /// The line the question shows. The value of a header may be a
        /// token, so it is not shown.
        public var text: String {
            switch key {
            case "hook": "Hook: \(value)"
            case "repository": "Another repository inside: \(value)"
            default: key.lowercased().hasSuffix(".extraheader") ? "\(key) = (hidden)" : "\(key) = \(value)"
            }
        }

        /// What the state file keeps in place of the value, which may be a secret.
        var digest: String { GitTrust.hash(Data(id.utf8)) }
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    // MARK: The list

    /// The keys with no name in the middle that run nothing, whatever their value.
    static let plain: Set<String> = [
        "core.repositoryformatversion", "core.filemode", "core.bare", "core.logallrefupdates", "core.ignorecase",
        "core.precomposeunicode", "core.symlinks", "core.autocrlf", "core.eol", "core.safecrlf", "core.quotepath",
        "core.untrackedcache", "core.trustctime", "core.checkstat", "core.compression", "core.loosecompression",
        "core.bigfilethreshold", "core.excludesfile", "core.attributesfile", "core.sparsecheckout", "core.sparsecheckoutcone",
        "core.longpaths", "core.abbrev", "core.whitespace", "core.commentchar", "core.preloadindex", "core.splitindex",
        "core.commitgraph", "core.multipackindex", "core.sharedrepository",
        "extensions.objectformat", "extensions.refstorage",
        "user.name", "user.email", "user.signingkey", "user.useconfigonly", "commit.gpgsign", "tag.gpgsign", "gpg.format",
        "pull.rebase", "pull.ff", "push.default", "push.autosetupremote", "push.followtags", "fetch.prune", "fetch.prunetags",
        "rebase.autostash", "rebase.autosquash", "merge.conflictstyle", "rerere.enabled", "rerere.autoupdate", "init.defaultbranch",
        "gc.auto", "maintenance.auto", "maintenance.strategy", "index.version", "feature.manyfiles", "status.showuntrackedfiles",
        "lfs.repositoryformatversion",
    ]
    /// The keys of a branch and of a remote that run nothing.
    static let branch: Set<String> = [
        "merge", "rebase", "description", "vscode-merge-base", "gh-merge-base", "github-pr-owner-number",
    ]
    static let remote: Set<String> = ["fetch", "push", "tagopt", "prune", "prunetags", "skipfetchall", "skipdefaultupdate", "gh-resolved"]

    /// Whether [value] is the address of another computer, by a protocol
    /// git speaks itself. A folder's path is not: a push to it runs that
    /// folder's own hooks here. Nor is `ext::…`, which is a command.
    static func isAddress(_ value: String) -> Bool {
        if ["https://", "http://", "ssh://", "git://"].contains(where: { value.lowercased().hasPrefix($0) }) { return true }
        // `git@github.com:you/notes.git`
        return value.wholeMatch(of: #/[A-Za-z0-9._][A-Za-z0-9._@-]*:(?!:|\/\/).+/#) != nil
    }

    /// The entries of `git config --local --list -z` that are not on the list.
    public static func asked(config: String) -> [Item] {
        let entries = config.split(separator: "\0").map { record in
            // `key\nvalue`; a key with no value at all is a true.
            let parts = record.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            return Item(key: String(parts[0]), value: parts.count > 1 ? String(parts[1]) : "true")
        }
        let keys = Set(entries.map(\.key))
        // A remote with no address of its own is a folder of that name.
        func isRemote(_ name: String) -> Bool { name == "." || keys.contains("remote.\(name).url") }
        func harmless(_ item: Item) -> Bool {
            if plain.contains(item.key) || item.key.hasPrefix("daftar.") { return true }
            // Git's own watcher; any other value is a program.
            if item.key == "core.fsmonitor" { return ["true", "false"].contains(item.value) }
            if item.key == "remote.pushdefault" { return isRemote(item.value) }
            guard let first = item.key.firstIndex(of: "."), let last = item.key.lastIndex(of: "."), first != last else { return false }
            let name = String(item.key[item.key.index(after: last)...])
            switch item.key[..<first] {
            case "branch": return branch.contains(name) || (["remote", "pushremote"].contains(name) && isRemote(item.value))
            case "remote": return remote.contains(name) || (["url", "pushurl"].contains(name) && isAddress(item.value))
            default: return false
            }
        }
        return entries.filter { !harmless($0) }
    }

    /// The hooks in [folder] that git would run: executable files, not the samples.
    static func hooks(in folder: URL) -> [Item] {
        let manager = FileManager.default
        return ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().compactMap { name in
            var isDirectory: ObjCBool = false
            let path = folder.appending(path: name).path
            guard !name.hasSuffix(".sample"), manager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
                manager.isExecutableFile(atPath: path)
            else { return nil }
            return Item(key: "hook", value: name, content: hash(manager.contents(atPath: path) ?? Data()))
        }
    }

    /// The repositories inside the work tree at [top], a submodule or not:
    /// git runs a git of its own in each, by that one's config.
    static func repositories(in top: URL) -> [Item] {
        let manager = FileManager.default
        guard let walker = manager.enumerator(at: top, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var found: [Item] = []
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            if url.lastPathComponent.lowercased() == ".git" {
                walker.skipDescendants()
            } else if manager.fileExists(atPath: url.appending(path: ".git").path) {
                found.append(Item(key: "repository", value: url.pathComponents.suffix(walker.level).joined(separator: "/")))
                walker.skipDescendants()
            }
        }
        return found.sorted { $0.value < $1.value }
    }

    /// Everything of the clone at [git] that is not harmless; nil when git
    /// could not read it. The commands it runs start no program. A file the
    /// config includes is read too, and the include is an item itself.
    public static func read(_ git: Git) async -> [Item]? {
        guard let config = try? await git.run(["config", "--local", "--includes", "--list", "-z"], trimmed: false),
            let folders = try? await git.run(["rev-parse", "--path-format=absolute", "--git-common-dir", "--show-toplevel"])
        else { return nil }
        // A work tree with a config of its own keeps it in another file.
        var own = ""
        if config.contains("extensions.worktreeconfig") {
            guard let read = try? await git.run(["config", "--worktree", "--includes", "--list", "-z"], trimmed: false) else { return nil }
            own = read
        }
        let entries = config + own
        let lines = folders.components(separatedBy: "\n")
        guard lines.count == 2 else { return nil }
        return await Task.detached {
            asked(config: entries) + hooks(in: URL(filePath: lines[0]).appending(path: "hooks")) + repositories(in: URL(filePath: lines[1]))
        }.value
    }

    // MARK: The answers

    /// What the person answered for each vault, by its folder, in
    /// `git-trust.json` of the app's state folder. A vault that is moved is
    /// a new one to it.
    public struct Book: Codable, Sendable, Equatable {
        struct Entry: Codable, Sendable, Equatable {
            /// The digests of what was accepted; nil for a vault the app knew
            /// before it asked, whose first reading is accepted whole.
            var accepted: Set<String>?
            var refused: Set<String> = []
        }

        public enum Answer: Sendable, Equatable {
            /// Nothing to ask about, or all of it was accepted.
            case trusted
            /// What the person has not seen yet, with the rest.
            case ask
            /// The person said no to all that is left.
            case refused
        }

        var vaults: [String: Entry] = [:]

        /// A book for an app that had none: the vaults it [known] already, by
        /// their folders, are trusted as they are.
        public init(known: [String] = []) {
            for path in known { vaults[path] = Entry(accepted: nil) }
        }

        /// The answer for the vault at [path], whose clone has [items].
        public mutating func answer(for items: [Item], of path: String) -> Answer {
            if let entry = vaults[path], entry.accepted == nil { accept(items, of: path) }
            let left = Set(items.map(\.digest)).subtracting(vaults[path]?.accepted ?? [])
            if left.isEmpty { return .trusted }
            return left.isSubset(of: vaults[path]?.refused ?? []) ? .refused : .ask
        }

        public mutating func accept(_ items: [Item], of path: String) {
            vaults[path] = Entry(accepted: (vaults[path]?.accepted ?? []).union(items.map(\.digest)))
        }

        public mutating func refuse(_ items: [Item], of path: String) {
            vaults[path, default: Entry(accepted: [])].refused.formUnion(items.map(\.digest))
        }

        static func file(in directory: URL) -> URL { directory.appending(path: "git-trust.json") }

        /// The book in [directory]. With no file there, the app is new or was
        /// updated: the vaults it [known] are trusted. A file that cannot be
        /// read trusts none.
        public static func read(in directory: URL, known: [String]) -> Book {
            guard FileManager.default.fileExists(atPath: file(in: directory).path) else { return Book(known: known) }
            return (try? JSONDecoder().decode(Book.self, from: Data(contentsOf: file(in: directory)))) ?? Book()
        }

        public func write(in directory: URL) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(self) else { return }
            try? data.write(to: Self.file(in: directory), options: .atomic)
        }
    }
}
