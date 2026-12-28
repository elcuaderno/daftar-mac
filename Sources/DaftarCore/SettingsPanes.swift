import Foundation

/// Where each setting has its place in the Settings window
/// (`docs/specs/redesign.md` in daftar-linux, section 14): two groups, App
/// and This Vault, their pages, the sections under a title, the key, the
/// row's title and the words a search also finds it by. The window, its
/// search and the tests read this table; a control is placed by its row,
/// never by hand. A key of the template is either given a row here or
/// named in `fileOnly` with the reason it has none, so a setting never
/// ships with a line in the file and nothing in the window by oversight.
public enum SettingsPanes {
    /// The two groups, in their order.
    public enum Group: String, CaseIterable, Sendable {
        /// How Daftar looks and behaves on this Mac.
        case app
        /// The open vault's own rules, kept in its `.daftar.toml`.
        case vault

        public var title: String {
            switch self {
            case .app: "App"
            case .vault: "This Vault"
            }
        }
    }

    /// The pages, in the window's order: App's, then This Vault's.
    public enum Page: String, CaseIterable, Sendable {
        case general, appearance, reading, editor, notifications, capture, terminal, privacy
        case vaults, sync, tasks, calendar, files, home, concepts

        public var title: String { rawValue.capitalized }

        public var group: Group {
            switch self {
            case .general, .appearance, .reading, .editor, .notifications, .capture, .terminal, .privacy: .app
            case .vaults, .sync, .tasks, .calendar, .files, .home, .concepts: .vault
            }
        }

        /// The page's SF Symbol.
        public var symbol: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "paintpalette"
            case .reading: "text.book.closed"
            case .editor: "character.cursor.ibeam"
            case .notifications: "bell.badge"
            case .capture: "square.and.pencil"
            case .terminal: "apple.terminal"
            case .privacy: "hand.raised"
            case .vaults: "books.vertical"
            case .sync: "arrow.triangle.2.circlepath"
            case .tasks: "checklist"
            case .calendar: "calendar"
            case .files: "doc.text.magnifyingglass"
            case .home: "house"
            case .concepts: "seal"
            }
        }
    }

    /// What a row holds.
    public enum Kind: Sendable, Equatable {
        /// A control that changes the key.
        case control
        /// No control: the value as the file writes it, and Open .daftar.toml.
        case listed
        /// A button or a line that is no key of the file (the shortcuts sheet, the clone's read-only switch).
        case other
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let page: Page
        /// The title of the section it is under.
        public let section: String
        /// The key, as `section.key` of the settings file, or the start of a
        /// section of rules (`tasks.statuses`).
        public let key: String
        public let title: String
        /// Words a search also finds it by.
        public let aliases: [String]
        public let kind: Kind
        public var id: String { key }

        /// Where it is, as a search result names it: `Sync › Sync`.
        public var place: String { "\(page.title) › \(section)" }
    }

    private static func row(_ page: Page, _ section: String, _ key: String, _ title: String, _ aliases: [String] = []) -> Row {
        Row(page: page, section: section, key: key, title: title, aliases: aliases, kind: .control)
    }

    private static func listed(_ page: Page, _ section: String, _ key: String, _ title: String, _ aliases: [String] = []) -> Row {
        Row(page: page, section: section, key: key, title: title, aliases: aliases, kind: .listed)
    }

    private static func other(_ page: Page, _ section: String, _ key: String, _ title: String, _ aliases: [String] = []) -> Row {
        Row(page: page, section: section, key: key, title: title, aliases: aliases, kind: .other)
    }

    /// Every row, in the order the window shows them.
    public static let rows: [Row] = [
        row(.general, "Window", "window.restore_tabs", "Reopen the tabs of the last session", ["restore", "session"]),
        row(.general, "Window", "appearance.dock_badge", "Dock badge", ["count", "icon"]),
        row(.general, "Window", "appearance.hide_menu_bar", "Hide the menu bar", []),
        row(.general, "Window", "appearance.spotlight", "Notes in Spotlight", ["search"]),
        other(.general, "Keyboard", "shortcuts", "Keyboard shortcuts", ["keys", "hotkeys", "cheat sheet"]),
        other(.general, "This Mac", "config", "This Mac's settings", ["config.toml", "settings file"]),
        row(.appearance, "Theme", "appearance.theme", "Theme", ["dark mode", "light", "colour", "color"]),
        row(.appearance, "Theme", "appearance.dark_palette", "Dark palette", ["naz", "naz soft", "Carbón", "carbon", "Nítido noche", "nitido", "contrast", "OLED"]),
        row(.appearance, "Theme", "appearance.light_palette", "Light palette", ["Daylight", "Albero", "Nítido", "nitido", "contrast", "sepia"]),
        row(.appearance, "Text", "appearance.font", "Font", ["typeface"]),
        row(.appearance, "Text", "appearance.code_font", "Code font", ["monospace"]),
        row(.appearance, "Text", "appearance.text_size", "Text size", ["font size", "zoom"]),
        row(.appearance, "Text", "appearance.text_width", "Line width", ["measure", "column"]),
        row(.appearance, "Text", "appearance.block_width", "Wide block width", ["tables", "code blocks"]),
        row(.appearance, "Text", "appearance.reading_line", "Reading line", ["band", "cursor"]),
        row(.reading, "Notes", "appearance.fold_sections", "Notes open folded", ["fold", "collapse"]),
        row(.reading, "Notes", "appearance.section_bar", "Section bar", []),
        row(.reading, "Notes", "appearance.reading_caret", "Reading caret", ["cursor", "letter", "caret browsing"]),
        row(.reading, "Notes", "appearance.link_preview", "Link preview", ["hover", "card"]),
        row(.reading, "Notes", "appearance.remote_images", "Pictures from the web", ["images", "remote"]),
        row(.reading, "Export as PDF", "export.contents", "Table of contents", ["pdf"]),
        row(.reading, "Export as PDF", "export.landscape", "Landscape pages", ["pdf"]),
        row(.editor, "Writing", "editor.live_preview", "Live preview", ["wysiwyg"]),
        row(.editor, "Writing", "editor.format_bar", "Format bar", ["toolbar"]),
        row(.editor, "Writing", "editor.slash_menu", "Slash bar", ["slash menu"]),
        row(.editor, "Writing", "editor.properties_form", "Properties as a form", ["front matter"]),
        row(.editor, "Writing", "editor.spell_check", "Check spelling", ["spelling"]),
        row(.editor, "Writing", "editor.format_on_save", "Format on leaving", ["prettier", "format on save"]),
        row(.editor, "Modes", "editor.typewriter", "Typewriter mode", []),
        row(.editor, "Modes", "editor.focus", "Focus mode", ["dim"]),
        row(.editor, "Neovim", "editor.vim_mode", "Edit with Neovim", ["vim"]),
        row(.editor, "Neovim", "editor.nvim", "nvim", ["vim", "path"]),
        row(.editor, "Neovim", "editor.nvim_config", "Configuration", ["vim", "init.lua"]),
        row(.editor, "Neovim", "editor.animate_cursor", "Slide the cursor", ["vim", "neovide"]),
        row(.editor, "Neovim", "editor.cursor_trail", "Cursor trail", ["vim", "neovide"]),
        row(.editor, "Neovim", "editor.cursor_effect", "Cursor effect", ["vim", "neovide", "particles"]),
        row(.editor, "Neovim", "editor.option_as_meta", "Option key as Meta", ["vim", "alt"]),
        row(.editor, "Neovim", "editor.blur_panels", "Blur behind the menu", ["vim"]),
        row(.notifications, "Meetings", "notifications.meetings", "Before a meeting", ["alert"]),
        row(.notifications, "Meetings", "notifications.meeting_lead", "Minutes before", ["lead"]),
        row(.notifications, "Tasks", "notifications.digest", "Morning digest", ["morning", "summary"]),
        row(.notifications, "Tasks", "notifications.digest_time", "Digest at", ["morning", "time"]),
        listed(.notifications, "Rules", "notifications.rules", "Notification rules"),
        row(.capture, "Capture", "capture.hotkey", "Hotkey", ["quick capture", "shortcut"]),
        row(.capture, "Capture", "capture.target", "Note", ["quick capture", "target"]),
        row(.capture, "Capture", "capture.heading", "Under the heading", ["quick capture"]),
        row(.capture, "Scratchpad", "scratchpad.note", "Inbox note", ["inbox", "scratchpad"]),
        row(.terminal, "Terminal", "terminal.shell", "Shell", ["bash", "zsh"]),
        row(.terminal, "Terminal", "terminal.font_size", "Text size", ["font size"]),
        row(.privacy, "WakaTime", "wakatime.enabled", "Send reading and writing time to WakaTime", ["time tracking"]),
        row(.privacy, "WakaTime", "wakatime.cli", "wakatime-cli", ["time tracking"]),
        row(.vaults, "Vaults", "vault", "Vault", ["folder", "switch"]),
        row(.vaults, "Vaults", "vaults", "Other vaults", ["switch"]),
        other(.vaults, "This clone", "git.read_only", "Read-only", ["pull only"]),
        other(.vaults, "This clone", "git.address", "Address", ["remote", "origin", "ssh key"]),
        row(.vaults, "Settings from the vault", "vault_settings", "Follow the vault's settings", ["daftar.toml"]),
        row(.sync, "Sync", "git.sync_interval", "Sync every", ["commit", "push", "pull", "automatic"]),
        row(.sync, "Sync", "git.pull_on_launch", "Pull when Daftar starts", ["fetch"]),
        listed(.sync, "Author", "git.name", "Name", ["author", "commit"]),
        listed(.sync, "Author", "git.email", "Email", ["author", "commit"]),
        listed(.tasks, "Tasks", "tasks.default_scheduled", "A new task is scheduled in"),
        listed(.tasks, "Tasks", "tasks.folders", "Task folders", ["checklist"]),
        listed(.tasks, "Tasks", "tasks.statuses", "Task statuses"),
        listed(.tasks, "Tasks", "shopping", "Shopping list", ["groceries"]),
        row(.tasks, "Today", "today.layout", "Today: Show every section", ["full today", "sections"]),
        listed(.tasks, "Today", "plan", "Plan Day", ["plan the day", "length", "buffer", "step"]),
        listed(.tasks, "Today", "trackers", "Trackers", ["habits", "log", "weight"]),
        listed(.tasks, "Areas", "areas", "Areas", ["focus", "client"]),
        listed(.tasks, "Work", "work", "Work items", ["epics", "archive"]),
        listed(.tasks, "Digest", "notifications.digest_filter", "Digest filter"),
        listed(.tasks, "Job search", "jobs.waiting", "Stages waiting for an answer"),
        listed(.tasks, "Job search", "jobs.closed", "Stages that are over"),
        row(.calendar, "Days", "appearance.persian_calendar", "Persian calendar", ["jalali", "shamsi"]),
        row(.calendar, "Days", "calendar.place", "Holidays", ["country", "feasts"]),
        listed(.calendar, "Days", "calendar.working_day", "Working day", ["hours", "work time"]),
        listed(.calendar, "Days", "ahead", "Dates ahead", ["expires", "yearly", "birthdays"]),
        row(.files, "Files", "files.hidden", "Hidden files", ["ignore", "exclude"]),
        row(.files, "Files", "files.show_hidden", "Show hidden files", ["dotfiles"]),
        listed(.files, "Files", "files.attachments", "Pictures go to"),
        listed(.files, "Files", "files.ignore", "Files left out"),
        listed(.files, "Notes", "daily", "Daily notes"),
        listed(.files, "Notes", "templates", "Templates"),
        listed(.files, "Notes", "properties.types", "Property types"),
        listed(.files, "Notes", "folders", "Folder rules"),
        row(.files, "Search by meaning", "meaning.search", "Search by meaning", ["semantic"]),
        row(.files, "Search by meaning", "meaning.refresh_minutes", "Refresh every", ["semantic"]),
        row(.home, "Home page", "home.image", "Picture", ["background", "wallpaper"]),
        listed(.home, "Home page", "home.greeting", "Greeting"),
        listed(.home, "Home page", "home.clock", "Clock"),
        listed(.home, "Home page", "home.show", "Parts shown"),
        listed(.home, "Home page", "tonight", "Tonight's read", ["reading", "habit", "article", "random"]),
        row(.home, "Tabs", "home.new_tab", "A new tab shows Home", []),
        row(.home, "Sidebar", "sidebar.hidden", "Shown in the sidebar", ["hide", "places"]),
        row(.home, "Sidebar", "sidebar.tags_folded", "Tags start folded", ["tags"]),
        row(.concepts, "Concepts", "okf.actor", "You, when you verify a concept", ["okf", "verified"]),
    ]

    /// The keys of the template that are set in the file only, each with why
    /// the window has no row for it.
    public static let fileOnly: [String: String] = [
        "export.logo": "daftar-cli export's own setting; the app reads it not",
        "export.footer": "daftar-cli export's own setting; the app reads it not",
        "git.tracked_hooks_note": "daftar-cli doctor's own setting; the app reads it not",
    ]

    /// The row of [key]: its own, or the listed row of the section of rules
    /// it is in (`tasks.statuses.waiting.symbol`, `areas.hatchup.name`).
    public static func row(of key: String) -> Row? {
        if let own = rows.first(where: { $0.key == key }) { return own }
        return rows.filter { row in
            row.kind == .listed && key.hasPrefix(row.key) && [".", "_"].contains(key.dropFirst(row.key.count).first)
        }.max { $0.key.count < $1.key.count }
    }

    /// The pages with their sections, in order.
    public static var pages: [(page: Page, sections: [String])] {
        Page.allCases.compactMap { page in
            var sections: [String] = []
            for row in rows where row.page == page && !sections.contains(row.section) { sections.append(row.section) }
            return sections.isEmpty ? nil : (page, sections)
        }
    }

    public static func sections(of page: Page) -> [String] { pages.first { $0.page == page }?.sections ?? [] }

    public static func rows(of page: Page, section: String) -> [Row] { rows.filter { $0.page == page && $0.section == section } }

    /// The keys [config] sets, its commented-out tables of the redesign
    /// (`[sidebar]`, `[today]`, `[areas.<id>]`) too, that have neither a
    /// row nor a line in `fileOnly`: what a new setting's change forgot.
    public static func missing(in config: String) -> [String] {
        var keys = ConfigFile(text: config).keys
        // A table the template shows commented out (`# [sidebar]`, `# hidden = []`).
        let uncommented = config.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("# ") else { return line }
            let rest = String(trimmed.dropFirst(2))
            let setting = rest.hasPrefix("[")
                || rest.range(of: " = ").map { rest[..<$0.lowerBound].allSatisfy { $0.isLowercase || $0 == "_" } } == true
            return setting ? rest : line
        }.joined(separator: "\n")
        for key in ConfigFile(text: uncommented).keys where ["sidebar.", "today.", "areas."].contains(where: key.hasPrefix) && !keys.contains(key) {
            keys.append(key)
        }
        return keys.filter { row(of: $0) == nil && fileOnly[$0] == nil }
    }

    /// The rows a search for [query] finds: every word of it, folded as
    /// the vault search folds, in the row's title, its section, its page,
    /// its key (`.` and `_` read as spaces) or its aliases; in the table's order.
    public static func find(_ query: String) -> [Row] {
        let words = Slugs.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        return rows.filter { row in
            let spaced = row.key.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
            let hay = ([row.title, row.section, row.page.title, spaced, row.key] + row.aliases).map(Slugs.fold).joined(separator: "\n")
            return words.allSatisfy(hay.contains)
        }
    }

    /// Where a row's value comes from, as its caption says (section 14.3).
    public enum Mark: String, Sendable, Equatable {
        case fromVault = "From the vault"
        case keptOnDevice = "Kept on this device"
        case deviceOnly = "This device only"

        public var words: String { rawValue }

        /// The mark of [key] under [settings]; nil for a value of the
        /// device or the default that a change would send to the vault.
        public static func of(_ key: String, _ settings: ResolvedSettings) -> Mark? {
            if SettingsPanes.isDeviceOnly(key) { return .deviceOnly }
            if settings.fromVault.contains(key) { return .fromVault }
            if settings.declines(key) { return .keptOnDevice }
            return nil
        }
    }

    /// A key that never goes to a vault: one a vault may never hold, or the
    /// device's own (`vault`, `vaults`, `vault_settings`, `okf.actor`).
    public static func isDeviceOnly(_ key: String) -> Bool {
        ResolvedSettings.top.contains(key) || key == "okf.actor" || !ResolvedSettings.mayBeInVault(key)
    }

    /// The This Vault header: where the vault's settings are kept.
    public static func vaultHeader(name: String, readOnly: Bool, hasFile: Bool) -> String {
        if readOnly { return "Read from \(name)/.daftar.toml; this clone does not write it." }
        if hasFile { return "Kept in \(name)/.daftar.toml and shared with your other devices at the next sync." }
        return "\(name) has no .daftar.toml yet; the first change makes it."
    }

    /// What a listed row shows: every `key = value` of [vault] (the text of
    /// `.daftar.toml`) under the row's key, as the file writes it; empty
    /// when the vault sets none.
    public static func listedValue(_ row: Row, vault: String) -> [String] {
        let file = ConfigFile(text: vault)
        return file.keys.filter { key in
            key == row.key || key.hasPrefix(row.key + ".") || (row.key == "home.show" && key.hasPrefix("home.show_"))
        }.map { key in "\(key) = \(file[key]?.toml ?? "…")" }
    }

    /// The line of [key] in [vault], the text of `.daftar.toml`, counted
    /// from 0: its own line, else the first line under it, else the line of
    /// its section's header; nil when the file has none of them.
    public static func line(of key: String, in vault: String) -> Int? {
        var section = ""
        var header: Int?
        for (at, line) in vault.components(separatedBy: "\n").enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("["), let end = trimmed.firstIndex(of: "]") {
                section = String(trimmed[trimmed.index(after: trimmed.startIndex)..<end]).trimmingCharacters(in: .whitespaces)
                if header == nil, section == key || section.hasPrefix(key + ".") || key.hasPrefix(section + ".") { header = at }
                continue
            }
            guard let equals = trimmed.firstIndex(of: "="), !trimmed.hasPrefix("#") else { continue }
            let name = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
            let full = section.isEmpty ? name : section + "." + name
            if full == key || full.hasPrefix(key + ".") || full.hasPrefix(key + "_") { return at }
        }
        return header
    }

    /// A stepper over a number that is either off (0) or in a range: up from
    /// 0 goes to [lowest], down from [lowest] goes to 0, and between them a
    /// press goes to the next multiple of [step]. A value the file gave
    /// above [highest] is never pulled down by a press up, and a press down
    /// takes one step from where it is.
    public static func stepped(_ value: Int, up: Bool, lowest: Int, highest: Int, step: Int = 1) -> Int {
        let step = max(1, step)
        if up {
            if value < lowest { return lowest }
            if value >= highest { return value }
            return min(highest, (value / step + 1) * step)
        }
        if value <= lowest { return 0 }
        return max(lowest, ((value - 1) / step) * step)
    }
}
