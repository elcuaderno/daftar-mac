import Foundation

/// One area of the vault: a client, the job search or personal life, each a
/// table `[areas.<id>]` of the vault's `.daftar.toml` that names its task
/// notes and its folders (`docs/specs/redesign.md` in daftar-linux, section
/// 2; a port of `daftar-core`'s `areas.rs`). An area is never written into
/// a note: a note's area is found from its path, and for the job search
/// from the `job_stage` property the index has read.
public struct Area: Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    /// Shown everywhere; the id when the table names none.
    public var name: String
    /// Task notes, by vault path with `.md`, compared case-insensitively.
    public var tasks: [String]
    /// Folders, with no `/` at either end.
    public var folders: [String]
    /// The job search's notes belong to it.
    public var jobs: Bool
    /// A Lucide icon name.
    public var icon: String?
    /// One of `Areas.colors`.
    public var color: String
    public var order: Int

    public init(id: String, name: String? = nil, tasks: [String] = [], folders: [String] = [], jobs: Bool = false, icon: String? = nil,
                color: String = "grey", order: Int = 0) {
        self.id = id
        self.name = name ?? id
        self.tasks = tasks
        self.folders = folders
        self.jobs = jobs
        self.icon = icon
        self.color = color
        self.order = order
    }

    func holdsTaskNote(_ path: String) -> Bool {
        tasks.contains { $0.caseInsensitiveCompare(path) == .orderedSame }
    }

    /// The logo of its first folder that has one, for its badge.
    public func logo(in files: Set<String>) -> String? {
        folders.lazy.compactMap { Vault.logo(of: $0, in: files) }.first
    }
}

/// An area, or No area: what a focus and `area is` name. Nil where a scope
/// is asked for is no focus at all.
public enum AreaScope: Sendable, Hashable {
    case area(String)
    case none

    /// The id the state file writes: the area's, or `none`.
    public var id: String {
        switch self {
        case .area(let id): id
        case .none: "none"
        }
    }

    /// The folders of its area, whole; none for No area.
    func areaFolders(_ areas: Areas) -> [String] {
        if case .area(let id) = self { return areas.area(id)?.folders ?? [] }
        return []
    }

    /// Whether a note of [area] (nil for No area) is in this scope.
    public func holds(_ area: String?) -> Bool {
        switch self {
        case .area(let id): area == id
        case .none: area == nil
        }
    }
}

/// The vault's areas, by order, then name, then id.
public struct Areas: Sendable, Equatable {
    /// The colours an area may have, each the app's own accent of that name.
    public static let colors = ["red", "orange", "yellow", "green", "aqua", "blue", "purple", "pink", "grey"]

    public private(set) var list: [Area] = []
    /// What a vault's tables say that is wrong, for the person to read.
    public private(set) var ignored: [Problem] = []

    public init(_ list: [Area] = []) { self.list = list }

    /// What is wrong with the areas, as `daftar-cli doctor` names it.
    public enum Problem: Sendable, Equatable, CustomStringConvertible {
        /// A table whose id is not `a–z`, `0–9`, `-` and `_`.
        case badId(String)
        /// A table none of `tasks`, `folders` and `jobs` gives anything.
        case empty(String)
        case missingNote(area: String, path: String)
        case missingFolder(area: String, path: String)
        /// A task note two areas list: the first by order has it.
        case shared(path: String, first: String, second: String)

        public var description: String {
            switch self {
            case .badId(let id): "area \"\(id)\": an id has only a-z, 0-9, - and _, so the table is ignored"
            case .empty(let id): "area \(id): nothing in it"
            case .missingNote(let area, let path): "area \(area): no note \(path)"
            case .missingFolder(let area, let path): "area \(area): no folder \(path)"
            case .shared(let path, let first, let second): "area \(second): \(path) is in area \(first) too, which comes first and has it"
            }
        }
    }

    static func validId(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, ("a"..."z").contains(first) || ("0"..."9").contains(first) else { return false }
        return id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }
    }

    /// The areas of [vault], the text of `.daftar.toml`: its shared section
    /// only, so a table under `[linux]`, `[macos]` or `[android]` is no area.
    public init(vault: String) {
        let file = ConfigFile(text: vault)
        var tables: [(id: String, keys: [String: ConfigFile.Value])] = []
        for key in file.keys where key.hasPrefix("areas.") {
            let rest = key.dropFirst("areas.".count)
            guard let dot = rest.lastIndex(of: ".") else { continue }
            var id = String(rest[..<dot]).trimmingCharacters(in: .whitespaces)
            if id.count >= 2, id.hasPrefix("\""), id.hasSuffix("\"") { id = String(id.dropFirst().dropLast()) }
            let name = String(rest[rest.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
            let at = tables.firstIndex { $0.id == id } ?? {
                tables.append((id, [:]))
                return tables.count - 1
            }()
            if tables[at].keys[name] == nil, let value = file[key] { tables[at].keys[name] = value }
        }
        for (id, keys) in tables {
            guard Self.validId(id) else {
                ignored.append(.badId(id))
                continue
            }
            func text(_ key: String) -> String? {
                if case .string(let text)? = keys[key] { return text.trimmingCharacters(in: .whitespaces) }
                return nil
            }
            func strings(_ key: String) -> [String] {
                if case .strings(let list)? = keys[key] { return list }
                return []
            }
            let tasks = strings("tasks").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var folders: [String] = []
            for folder in strings("folders").map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }) where !folder.isEmpty && !folders.contains(folder) {
                folders.append(folder)
            }
            let jobs = keys["jobs"] == .bool(true)
            guard !tasks.isEmpty || !folders.isEmpty || jobs else {
                ignored.append(.empty(id))
                continue
            }
            let color = text("color")?.lowercased()
            var order = 0
            if case .int(let number)? = keys["order"], (-1000...1000).contains(number) { order = number }
            list.append(Area(
                id: id, name: text("name").flatMap { $0.isEmpty ? nil : $0 }, tasks: tasks, folders: folders, jobs: jobs,
                icon: text("icon").flatMap { $0.isEmpty ? nil : $0 }, color: color.flatMap { Self.colors.contains($0) ? $0 : nil } ?? "grey",
                order: order))
        }
        list.sort { a, b in
            if a.order != b.order { return a.order < b.order }
            let names = a.name.lowercased(), other = b.name.lowercased()
            if names != other { return names < other }
            return a.id < b.id
        }
    }

    public var isEmpty: Bool { list.isEmpty }
    public var ids: [String] { list.map(\.id) }

    public func area(_ id: String) -> Area? { list.first { $0.id == id } }

    /// The area that takes the job search's notes, when one does.
    public var jobsArea: Area? { list.first { $0.jobs } }

    /// The name of [scope]: the area's, or `No area`.
    public func name(of scope: AreaScope) -> String {
        switch scope {
        case .area(let id): area(id)?.name ?? id
        case .none: "No area"
        }
    }

    /// A focus kept from before, by id: dropped when the vault no longer
    /// has it, and with no area at all.
    public func kept(_ id: String?) -> AreaScope? {
        guard let id, !isEmpty else { return nil }
        if id == "none" { return AreaScope.none }
        return area(id).map { .area($0.id) }
    }

    /// The scope a person typed: an area's id or name, in any case, or
    /// `none`; nil for none of them.
    public func scope(_ typed: String) -> AreaScope? {
        guard !isEmpty else { return nil }
        let typed = typed.trimmingCharacters(in: .whitespaces).lowercased()
        if typed == "none" || typed == "no area" { return AreaScope.none }
        return (list.first { $0.id == typed } ?? list.first { $0.name.lowercased() == typed }).map { .area($0.id) }
    }

    /// The area a note at [path] belongs to (section 2.2), with the job
    /// search's notes found once ([jobs]); nil is No area.
    public func area(of path: String, jobs: JobNotes) -> Area? {
        if let area = list.first(where: { $0.holdsTaskNote(path) }) { return area }
        if let area = byFolder(path) { return area }
        guard let area = jobsArea, jobs.holds(path) else { return nil }
        return area
    }

    /// As `area(of:jobs:)`, the job search's notes read from [index].
    public func area(of path: String, index: VaultIndex) -> Area? { area(of: path, jobs: JobNotes(index: index)) }

    /// The area of a file that is no note (a picture, a `.base`): by its folder only.
    public func area(ofFile path: String, jobs: JobNotes) -> Area? {
        Vault.isNote(path) ? area(of: path, jobs: jobs) : byFolder(path)
    }

    /// Over every area's folders, the longest that holds [path]; on a tie, the first area by order.
    private func byFolder(_ path: String) -> Area? {
        var best: (area: Area, length: Int)?
        for area in list {
            for folder in area.folders where path.hasPrefix(folder + "/") && folder.count > (best?.length ?? -1) {
                best = (area, folder.count)
            }
        }
        return best?.area
    }

    /// The tasks of [tasks] in [scope]; every task with no scope.
    public func narrowed(_ tasks: [VaultTask], to scope: AreaScope?, jobs: JobNotes) -> [VaultTask] {
        guard let scope else { return tasks }
        var paths: [String: Bool] = [:]
        return tasks.filter { task in
            if let known = paths[task.path] { return known }
            let holds = scope.holds(area(of: task.path, jobs: jobs)?.id)
            paths[task.path] = holds
            return holds
        }
    }

    /// Whether [path] is in [scope]; every path is with no scope.
    public func holds(_ path: String, in scope: AreaScope?, jobs: JobNotes) -> Bool {
        guard let scope else { return true }
        return scope.holds(area(ofFile: path, jobs: jobs)?.id)
    }

    /// The file tree under [scope] (section 6.2): the area's notes, the
    /// folders on the way to them, and the area's folders whole. Every node with no scope.
    public func narrowed(_ tree: [TreeNode], to scope: AreaScope?, jobs: JobNotes) -> [TreeNode] {
        guard let scope else { return tree }
        let whole = Set(scope.areaFolders(self))
        func kept(_ nodes: [TreeNode]) -> [TreeNode] {
            nodes.compactMap { node in
                guard let children = node.children else { return holds(node.path, in: scope, jobs: jobs) ? node : nil }
                if whole.contains(node.path) { return node }
                var folder = node
                folder.children = kept(children)
                return folder.children!.isEmpty ? nil : folder
            }
        }
        return kept(tree)
    }

    /// Each area's open tasks (open by its type, and not `NON_TASK`), by
    /// id, and No area's: the counts of the Areas rows.
    public func openCounts(_ tasks: some Sequence<VaultTask>, jobs: JobNotes, statuses: TaskStatuses = .current) -> (areas: [String: Int], none: Int) {
        var counts: [String: Int] = [:], none = 0
        var paths: [String: String?] = [:]
        for task in tasks {
            let type = statuses.type(task.task.status)
            if type.isFinished || type == .nonTask { continue }
            let id: String?
            if let known = paths[task.path] {
                id = known
            } else {
                id = area(of: task.path, jobs: jobs)?.id
                paths[task.path] = .some(id)
            }
            if let id { counts[id, default: 0] += 1 } else { none += 1 }
        }
        return (counts, none)
    }

    /// What `doctor` names: the tables that are no area, a note or a folder
    /// an area names that is not in the vault's [files], and a task note
    /// two areas list.
    public func problems(files: Set<String>, folders known: Set<String> = []) -> [Problem] {
        var problems = ignored
        var folders = known
        for path in files {
            var parts = path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                folders.insert(parts.joined(separator: "/"))
                parts = parts.dropLast()
            }
        }
        let lower = Set(files.map { $0.lowercased() })
        for area in list {
            for note in area.tasks where !lower.contains(note.lowercased()) { problems.append(.missingNote(area: area.id, path: note)) }
            for folder in area.folders where !folders.contains(folder) { problems.append(.missingFolder(area: area.id, path: folder)) }
        }
        for (at, area) in list.enumerated() {
            for later in list[(at + 1)...] {
                for note in later.tasks where area.holdsTaskNote(note) {
                    problems.append(.shared(path: note, first: area.id, second: later.id))
                }
            }
        }
        return problems
    }
}

/// The job search's notes, found once from the index (section 2.2, step 3):
/// every note with a non-empty `job_stage`, and every folder whose folder
/// note has one.
public struct JobNotes: Sendable, Equatable {
    var applications: Set<String> = []
    var folders: Set<String> = []

    public init() {}

    public init(index: VaultIndex, key: String = JobKeys().stage) {
        let key = key.lowercased()
        for (path, note) in index.notes {
            let staged = note.parsed.properties.contains { $0.key.lowercased() == key && $0.values.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
            guard staged else { continue }
            applications.insert(path)
            let parts = path.split(separator: "/")
            if parts.count >= 2, parts[parts.count - 1] == parts[parts.count - 2] + ".md" {
                folders.insert(parts.dropLast().joined(separator: "/"))
            }
        }
    }

    /// The vault has no application.
    public var isEmpty: Bool { applications.isEmpty }

    /// Whether [path] is an application, or is under the folder of one that is its folder note.
    public func holds(_ path: String) -> Bool {
        if applications.contains(path) { return true }
        var parts = path.split(separator: "/").dropLast()
        while !parts.isEmpty {
            if folders.contains(parts.joined(separator: "/")) { return true }
            parts = parts.dropLast()
        }
        return false
    }
}
