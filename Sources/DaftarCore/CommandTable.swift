import Foundation

/// The command table: every command of the three apps, with its title, its
/// keys on each desktop and where the phone has it (`docs/specs/redesign.md`
/// in daftar-linux, section 8). The app keeps a copy of
/// `docs/specs/commands.json` (`just commands` takes it again), and the
/// menus, the palette, the list of shortcuts and the tooltips take their
/// words and keys from it. Its checks keep the keys of each platform apart.
public struct CommandTable: Sendable, Equatable {
    /// A platform's name in the table.
    public enum Platform: String, Sendable, CaseIterable {
        case mac, linux, android
    }

    /// A key no command may take, and why.
    public struct Reserved: Sendable, Equatable {
        public var platform: Platform
        public var key: String
        public var why: String
    }

    /// One row of the table.
    public struct Command: Sendable, Equatable, Identifiable {
        /// `<group in lower case>.<name>`; it never changes.
        public var id: String
        public var title: String
        /// A platform's own title, where it names its own app (`Show in Finder`).
        public var titles: [Platform: String] = [:]
        /// `go.periodic-note`'s title for a vault whose period is not a day.
        public var titlesByPeriod: [String: String] = [:]
        /// It turns something on and off: a check mark in a menu, "On" or "Off" in the palette.
        public var toggle = false
        public var group: String
        /// The macOS keys as its menus write them; nil where macOS has no such command.
        public var mac: [String]?
        /// The Linux keys as GTK accelerators; nil where Linux has no such command.
        public var linux: [String]?
        /// Where the phone has it; nil where it does not.
        public var android: [String]?
        /// The platforms that will have it but do not yet.
        public var later: [Platform] = []
        /// The platforms where the system or a widget gives it.
        public var builtin: [Platform] = []
        /// Words the palette matches too.
        public var aliases: [String] = []

        /// The platform's field: its keys on a desktop, its places on the phone.
        public func field(_ platform: Platform) -> [String]? {
            switch platform {
            case .mac: mac
            case .linux: linux
            case .android: android
            }
        }

        /// The desktop keys of [platform], the first one shown; none on the phone.
        public func keys(_ platform: Platform = .mac) -> [String] {
            platform == .android ? [] : field(platform) ?? []
        }

        /// The first key, as a menu writes it; empty with none.
        public var key: String { keys(.mac).first ?? "" }

        public func isOn(_ platform: Platform) -> Bool { field(platform) != nil }
        public func isLater(_ platform: Platform) -> Bool { later.contains(platform) }
        public func isBuiltin(_ platform: Platform) -> Bool { builtin.contains(platform) }

        /// Whether the app of [platform] maps the command to an action of
        /// its own: it has it, it is not for later, and no widget gives it.
        public func isWired(_ platform: Platform) -> Bool {
            isOn(platform) && !isLater(platform) && !isBuiltin(platform)
        }

        /// The title [platform] shows.
        public func title(on platform: Platform) -> String { titles[platform] ?? title }

        /// The title in a vault whose periodic notes are by [period]
        /// (`Open This Week's Note`); the title for any other command.
        public func title(for period: Period) -> String {
            let name: String
            switch period {
            case .day: return title
            case .week: name = "week"
            case .month: name = "month"
            case .quarter: name = "quarter"
            case .year: name = "year"
            }
            return titlesByPeriod[name] ?? title
        }

        /// The title in the Go menu, whose name says "Go to" already:
        /// `Go to Inbox` is `Inbox` there.
        public var goMenuTitle: String {
            title.hasPrefix("Go to ") ? String(title.dropFirst("Go to ".count)) : title
        }

        /// What a button of this command says under the pointer:
        /// `New Task (⇧⌘N)`, or the title alone with no key.
        public var help: String {
            let words = title.replacingOccurrences(of: "…", with: "")
            return key.isEmpty ? words : "\(words) (\(key))"
        }
    }

    /// Why a table could not be read.
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    public var version: Int
    public var groups: [String]
    public var androidPlaces: [String]
    public var reserved: [Reserved]
    public var commands: [Command]

    /// The words a title may start with, outside the Format group, which
    /// names a style (`Bold`, `Heading 2`) as Format menus do.
    public static let verbs: Set<String> = [
        "Go", "Clear", "Show", "Open", "New", "Capture", "Reopen", "Close", "Clip", "Save", "Forget", "Sync", "Pull", "Resolve", "Edit",
        "Bookmark", "Rename", "Move", "Extract", "Set", "Copy", "Export", "Share", "Mark", "Add", "Pin", "Find", "Search", "Replace",
        "Select", "Paste", "Format", "Fix", "Translate", "Read", "Ask", "Sort", "Split", "Focus", "Use", "Check", "Zoom", "Merge",
        "About", "Quit", "Plan", "Review",
    ]

    /// The commands whose keys are the places' numbers, from 1 to 9.
    public static let placeKeys = [
        "go.inbox", "go.today", "go.upcoming", "go.tasks", "go.job-search", "go.review", "go.waiting", "go.board", "go.epics",
    ]

    /// The ids the palette kept before the table, as the table names them:
    /// a recent command from before is read once as its new id.
    public static let formerIDs: [String: String] = [
        "open": "go.quick-open", "home": "go.home", "today": "go.today", "board": "go.board", "periodic": "go.periodic-note",
        "weekly-review": "go.weekly-review", "drill": "go.review-cards", "jobs": "go.job-search", "ready": "go.ready",
        "waiting": "go.waiting", "epics": "go.epics", "random": "go.random-note", "new-note": "file.new-note", "capture": "file.capture",
        "new-task": "file.new-task", "scratchpad": "file.open-scratchpad", "new-folder": "file.new-folder", "window": "file.new-window",
        "inspector": "view.inspector", "terminal": "view.terminal", "hidden": "view.hidden-files", "bigger": "view.zoom-in",
        "smaller": "view.zoom-out", "vault-search": "edit.search-vault", "vault-replace": "edit.replace-vault", "vault-graph": "note.graph",
        "icon": "note.set-icon", "translate": "edit.translate", "read-aloud": "edit.read-aloud", "pdf": "note.export-pdf",
        "assistant": "edit.assistant", "settings": "app.settings", "sync": "file.sync", "pull": "file.pull", "conflicts": "file.conflicts",
        "history": "note.history", "split": "view.split", "other-pane": "view.other-pane", "back": "go.back", "forward": "go.forward",
        "close-other-tabs": "window.close-other-tabs", "reopen-tab": "file.reopen-tab", "link-hints": "go.link-hints",
        "link-hints-tab": "go.link-hints-tab", "edit": "note.edit", "find": "edit.find", "bookmark": "note.bookmark", "graph": "note.graph",
        "extract": "note.extract", "copy-block-link": "edit.copy-block-link", "sort-tasks": "structure.sort-tasks",
        "rename-heading": "structure.rename-heading", "section-up": "structure.section-up", "section-down": "structure.section-down",
        "sort-headings": "structure.sort-headings", "rename": "note.rename", "move": "note.move", "trash": "note.trash",
        "copy-link": "note.copy-link", "finder": "note.reveal", "obsidian": "note.open-obsidian", "note-tab": "file.new-tab",
        "typewriter": "view.typewriter", "focus-mode": "view.focus-mode", "spelling": "view.spelling", "next-occurrence": "edit.select-next",
        "all-occurrences": "edit.select-all-occurrences", "problems": "view.problems", "fix-vault": "edit.fix-vault",
        "format-note": "edit.format-note", "open-vault": "file.open-vault", "mark-verified": "note.mark-verified",
        "image-in": "view.zoom-in", "image-out": "view.zoom-out", "image-fit": "view.zoom-fit", "image-actual": "view.actual-size",
    ]

    /// A recent command's id as the table names it: an id of the table as
    /// it is, an id from before the table by [formerIDs], else nil.
    public func recentID(_ id: String) -> String? {
        if command(id) != nil || id.contains(":") { return id }
        return Self.formerIDs[id] ?? (id.hasPrefix("format-") ? "format." + id.dropFirst("format-".count) : nil)
    }

    public func command(_ id: String) -> Command? { commands.first { $0.id == id } }

    /// The ids the app of [platform] maps to an action, in the table's order.
    public func wired(_ platform: Platform) -> [String] {
        commands.filter { $0.isWired(platform) }.map(\.id)
    }

    /// The rows of the list of shortcuts of [platform]: each group in the
    /// table's order, with its commands that have a key there and are not
    /// for later, in the table's order. A group with none is left out.
    public func sheet(_ platform: Platform) -> [(group: String, commands: [Command])] {
        groups.map { group in
            (group, commands.filter { $0.group == group && !$0.keys(platform).isEmpty && !$0.isLater(platform) })
        }
        .filter { !$0.commands.isEmpty }
    }

    // MARK: Reading

    /// The table written in [data]; a field of the wrong type is a failure that names the command.
    public static func parse(_ data: Data) throws -> CommandTable {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure(description: "commands.json: not a JSON object")
        }
        guard let version = root["version"] as? Int else { throw Failure(description: "commands.json: no version") }
        guard let groups = root["groups"] as? [String] else { throw Failure(description: "commands.json: no groups") }
        guard let places = root["android_places"] as? [String] else { throw Failure(description: "commands.json: no android_places") }
        var reserved: [Reserved] = []
        if let byPlatform = root["reserved"] as? [String: Any] {
            for name in byPlatform.keys.sorted() {
                guard let platform = Platform(rawValue: name) else { throw Failure(description: "commands.json: reserved for no platform “\(name)”") }
                guard let keys = byPlatform[name] as? [[String: Any]] else { throw Failure(description: "commands.json: reserved keys are a list") }
                for entry in keys {
                    guard let key = entry["key"] as? String, let why = entry["why"] as? String else {
                        throw Failure(description: "commands.json: a reserved key of \(name) lacks its key or why")
                    }
                    reserved.append(Reserved(platform: platform, key: key, why: why))
                }
            }
        }
        guard let rows = root["commands"] as? [[String: Any]] else { throw Failure(description: "commands.json: no commands") }
        return CommandTable(version: version, groups: groups, androidPlaces: places, reserved: reserved, commands: try rows.map(command))
    }

    private static func command(_ row: [String: Any]) throws -> Command {
        guard let id = row["id"] as? String else { throw Failure(description: "commands.json: a command with no id") }
        guard let title = row["title"] as? String else { throw Failure(description: "\(id): no title") }
        guard let group = row["group"] as? String else { throw Failure(description: "\(id): no group") }
        // No field, or `null`, is a platform without the command; a list its keys or places.
        func field(_ name: String) throws -> [String]? {
            guard let value = row[name], !(value is NSNull) else { return nil }
            guard let list = value as? [String] else { throw Failure(description: "\(id): \(name) is a list of strings or null") }
            return list
        }
        func pairs(_ name: String) throws -> [String: String] {
            guard let value = row[name] else { return [:] }
            guard let map = value as? [String: String] else { throw Failure(description: "\(id): \(name) is an object of texts") }
            return map
        }
        func platforms(_ name: String) throws -> [Platform] {
            guard let value = row[name] else { return [] }
            guard let names = value as? [String] else { throw Failure(description: "\(id): \(name) is a list of platforms") }
            return try names.map { name in
                guard let platform = Platform(rawValue: name) else { throw Failure(description: "\(id): \(name) names no platform “\(name)”") }
                return platform
            }
        }
        var titles: [Platform: String] = [:]
        for (name, text) in try pairs("titles") {
            guard let platform = Platform(rawValue: name) else { throw Failure(description: "\(id): titles for no platform “\(name)”") }
            titles[platform] = text
        }
        return Command(
            id: id, title: title, titles: titles, titlesByPeriod: try pairs("titles_by_period"), toggle: row["toggle"] as? Bool ?? false,
            group: group, mac: try field("mac"), linux: try field("linux"), android: try field("android"), later: try platforms("later"),
            builtin: try platforms("builtin"), aliases: row["aliases"] as? [String] ?? [])
    }

    // MARK: Checks

    /// What breaks the table's own rules: ids, titles, groups, the phone's
    /// places, `later` and the first word of a title. Empty when none.
    public func malformed() -> [String] {
        var found: [String] = []
        var ids: Set<String> = [], titles: Set<String> = []
        for c in commands {
            let parts = c.id.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let group = parts.first ?? "", name = parts.count > 1 ? parts[1] : ""
            let wellNamed = parts.count == 2 && !group.isEmpty && group.allSatisfy { $0.isASCII && $0.isLowercase }
                && !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
            if !wellNamed { found.append("\(c.id) is not written <group>.<name>") }
            if group != c.group.lowercased() { found.append("\(c.id) does not start with its group, \(c.group)") }
            if !ids.insert(c.id).inserted { found.append("\(c.id) is in the table twice") }
            if !titles.insert(c.title).inserted { found.append("\(c.id) has the title of another command, “\(c.title)”") }
            if !groups.contains(c.group) { found.append("\(c.id) is in no group of the table: \(c.group)") }
            for place in c.android ?? [] where !androidPlaces.contains(place) { found.append("\(c.id) is in no place of the phone: \(place)") }
            for platform in c.later where !c.isOn(platform) { found.append("\(c.id) is for \(platform.rawValue) later but has no field for it") }
            let first = (c.title.split(separator: " ").first.map(String.init) ?? "").replacingOccurrences(of: "…", with: "")
            if c.group != "Format", !Self.verbs.contains(first) { found.append("\(c.id) starts its title with “\(first)”, which is no verb of the table") }
        }
        return found
    }

    /// The keys of [platform] that two commands take, each said as
    /// `⇧⌘H is edit.replace-vault and format.highlight`: the key as the later
    /// row writes it, that row, and the row that took it first. The rows
    /// for later and the built-in ones count too.
    public func sharedKeys(_ platform: Platform) -> [String] {
        var taken: [Combo: String] = [:]
        var found: [String] = []
        for c in commands {
            for key in c.keys(platform) {
                guard let combo = Combo(platform, key) else {
                    found.append("\(key) of \(c.id) is no key")
                    continue
                }
                if let other = taken[combo] {
                    if other != c.id { found.append("\(key) is \(c.id) and \(other)") }
                } else {
                    taken[combo] = c.id
                }
            }
        }
        return found
    }

    /// The commands that take a reserved key of [platform], each said as
    /// `⌘L is reserved (why) and go.periodic-note`.
    public func reservedTaken(_ platform: Platform) -> [String] {
        let held = reserved.filter { $0.platform == platform }.compactMap { r in Combo(platform, r.key).map { ($0, r) } }
        var found: [String] = []
        for c in commands {
            for key in c.keys(platform) {
                guard let combo = Combo(platform, key), let r = held.first(where: { $0.0 == combo })?.1 else { continue }
                found.append("\(key) is reserved (\(r.why)) and \(c.id)")
            }
        }
        return found
    }

    /// The keys of [platform] not written as its menus write them: macOS
    /// with its modifiers in the order ⌃⌥⇧⌘ and a letter in capitals; Linux
    /// as `<Ctrl><Alt><Shift><Super>` and the key's name, a letter in either case.
    public func miswritten(_ platform: Platform) -> [String] {
        var found: [String] = []
        for c in commands {
            for key in c.keys(platform) {
                let written = Combo(platform, key)?.text(platform)
                let asRead: String
                if platform == .linux, let close = key.lastIndex(of: ">") {
                    asRead = String(key[...close]) + Combo.letterCase(String(key[key.index(after: close)...]), capital: false)
                } else if platform == .linux {
                    asRead = Combo.letterCase(key, capital: false)
                } else {
                    asRead = key
                }
                if written != asRead { found.append("\(key) of \(c.id) is written \(written ?? "as no key")") }
            }
        }
        return found
    }

    /// Where the place keys break their rule: `placeKeys` have ⌘1 to ⌘9 and
    /// Ctrl+1 to Ctrl+9 in that order, and no other command has a bare ⌘ or
    /// Ctrl with a digit from 1 to 9.
    public func placeKeyProblems() -> [String] {
        var found: [String] = []
        for (n, id) in Self.placeKeys.enumerated() {
            guard let c = command(id) else {
                found.append("\(id) is not in the table")
                continue
            }
            if c.keys(.mac) != ["⌘\(n + 1)"] { found.append("\(id) is not ⌘\(n + 1) on macOS") }
            if c.keys(.linux) != ["<Ctrl>\(n + 1)"] { found.append("\(id) is not <Ctrl>\(n + 1) on Linux") }
        }
        for c in commands where !Self.placeKeys.contains(c.id) {
            for platform in [Platform.mac, .linux] {
                for key in c.keys(platform) where Combo(platform, key)?.isPlaceDigit == true {
                    found.append("\(key) of \(c.id) is a place's number")
                }
            }
        }
        return found
    }

    // MARK: The palette

    /// Words a query may carry that name nothing.
    private static let smallWords: Set<String> = ["the", "a", "an", "of", "to"]

    /// How well [command] answers [query], titled [title]: the title
    /// first, then the aliases, then every word of the query starting a
    /// word of either. Nil when it does not; the title's match gives the
    /// letters to mark.
    public static func match(_ query: String, title: String, aliases: [String]) -> Fuzzy.Match? {
        if let hit = Fuzzy.match(query, in: title) { return hit }
        if let best = aliases.compactMap({ Fuzzy.match(query, in: $0)?.score }).max() { return Fuzzy.Match(score: best - 2, positions: []) }
        let known = ([title] + aliases).flatMap { Slugs.search($0).split(whereSeparator: \.isWhitespace).map(String.init) }
        let words = Slugs.search(query).split(whereSeparator: \.isWhitespace).map(String.init).filter { !smallWords.contains($0) }
        guard !words.isEmpty, words.allSatisfy({ word in known.contains { $0.hasPrefix(word) } }) else { return nil }
        return Fuzzy.Match(score: 0, positions: [])
    }

    // MARK: Keys as combinations

    /// A key and its modifiers, compared as a combination whatever the
    /// order they are written in, and a letter whatever its case. macOS
    /// keys are read by `KeyCombo`; Linux keys as GTK reads an accelerator.
    public struct Combo: Hashable, Sendable {
        static let control = 1, alt = 2, shift = 4, command = 8, meta = 16, hyper = 32
        var modifiers: Int
        var key: String

        public init?(_ platform: Platform, _ text: String) {
            switch platform {
            case .mac:
                guard let combo = KeyCombo.parse(text) else { return nil }
                var bits = 0
                if combo.modifiers.contains(.control) { bits |= Self.control }
                if combo.modifiers.contains(.option) { bits |= Self.alt }
                if combo.modifiers.contains(.shift) { bits |= Self.shift }
                if combo.modifiers.contains(.command) { bits |= Self.command }
                modifiers = bits
                key = Self.letterCase(combo.key, capital: true)
            case .linux:
                var bits = 0
                var rest = Substring(text)
                while rest.hasPrefix("<") {
                    guard let close = rest.firstIndex(of: ">") else { return nil }
                    switch rest[rest.index(after: rest.startIndex)..<close].lowercased() {
                    case "ctrl", "control", "primary", "ctl": bits |= Self.control
                    case "alt", "mod1": bits |= Self.alt
                    case "shift", "shft": bits |= Self.shift
                    case "super": bits |= Self.command
                    case "meta": bits |= Self.meta
                    case "hyper": bits |= Self.hyper
                    default: return nil
                    }
                    rest = rest[rest.index(after: close)...]
                }
                guard !rest.isEmpty, rest.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
                modifiers = bits
                key = Self.letterCase(String(rest), capital: false)
            case .android:
                return nil
            }
        }

        /// The combination as [platform]'s menus write it.
        public func text(_ platform: Platform) -> String {
            let marks: [(Int, String)] = platform == .mac
                ? [(Self.control, "⌃"), (Self.alt, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
                : [(Self.control, "<Ctrl>"), (Self.alt, "<Alt>"), (Self.shift, "<Shift>"), (Self.command, "<Super>"), (Self.meta, "<Meta>"), (Self.hyper, "<Hyper>")]
            return marks.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
        }

        /// ⌘ or Ctrl alone with a digit from 1 to 9: a place's key.
        var isPlaceDigit: Bool {
            key.count == 1 && key != "0" && key.first?.isNumber == true && (modifiers == Self.control || modifiers == Self.command)
        }

        /// A key that is one letter, in capitals on macOS and small letters
        /// on Linux, so `<Ctrl>N` and `<Ctrl>n` are one key; any other name as it is.
        static func letterCase(_ key: String, capital: Bool) -> String {
            guard key.count == 1, let c = key.first, c.isASCII, c.isLetter else { return key }
            return capital ? key.uppercased() : key.lowercased()
        }
    }
}
