import Foundation

/// Where each setting of the settings file has its control in the Settings
/// window: the pane, the section under a header, the key. The panes draw
/// themselves; this table is what a test holds against `ConfigFile.template`,
/// so a new key is either given a control here or named in `fileOnly` with
/// the reason it has none. A setting never ships with a line in the file
/// and nothing in the window by oversight.
public enum SettingsPanes {
    /// The panes, in the window's order: what a person changes most first.
    public enum Pane: String, CaseIterable, Sendable {
        case general, reading, editor, files, vault, git, notifications, capture, terminal, home

        public var title: String {
            switch self {
            case .general: "General"
            case .reading: "Reading"
            case .editor: "Editor"
            case .files: "Files & Search"
            case .vault: "Vault"
            case .git: "Git"
            case .notifications: "Notifications"
            case .capture: "Capture"
            case .terminal: "Terminal"
            case .home: "Home"
            }
        }

        /// The pane's SF Symbol.
        public var symbol: String {
            switch self {
            case .general: "gearshape"
            case .reading: "text.book.closed"
            case .editor: "character.cursor.ibeam"
            case .files: "doc.text.magnifyingglass"
            case .vault: "books.vertical"
            case .git: "arrow.triangle.2.circlepath"
            case .notifications: "bell.badge"
            case .capture: "square.and.pencil"
            case .terminal: "apple.terminal"
            case .home: "photo"
            }
        }
    }

    public struct Row: Equatable, Sendable {
        public let pane: Pane
        /// The header the control is under.
        public let section: String
        /// The key, as `section.key` of the settings file.
        public let key: String
    }

    private static func rows(_ pane: Pane, _ section: String, _ keys: [String]) -> [Row] {
        keys.map { Row(pane: pane, section: section, key: $0) }
    }

    /// Every setting with a control, in the order the window shows them.
    public static let rows: [Row] =
        rows(.general, "Appearance", ["appearance.theme", "appearance.dark_palette"])
        + rows(.general, "App", ["appearance.dock_badge", "appearance.hide_menu_bar", "window.restore_tabs", "appearance.spotlight"])
        + rows(.general, "Calendar", ["appearance.persian_calendar", "calendar.place"])
        + rows(.reading, "Text", [
            "appearance.font", "appearance.code_font", "appearance.text_size", "appearance.text_width", "appearance.block_width",
            "appearance.reading_line",
        ])
        + rows(.reading, "Notes", [
            "appearance.fold_sections", "appearance.section_bar", "appearance.link_preview", "appearance.remote_images",
        ])
        + rows(.reading, "Export as PDF", ["export.contents", "export.landscape"])
        + rows(.editor, "Writing", [
            "editor.live_preview", "editor.format_bar", "editor.slash_menu", "editor.properties_form", "editor.spell_check",
            "editor.format_on_save",
        ])
        + rows(.editor, "Modes", ["editor.typewriter", "editor.focus"])
        + rows(.editor, "Neovim", [
            "editor.vim_mode", "editor.nvim", "editor.nvim_config", "editor.animate_cursor", "editor.cursor_trail",
            "editor.cursor_effect", "editor.option_as_meta", "editor.blur_panels",
        ])
        + rows(.files, "Hidden files", ["files.hidden", "files.show_hidden"])
        + rows(.files, "Search by meaning", ["meaning.search", "meaning.refresh_minutes"])
        + rows(.files, "WakaTime", ["wakatime.enabled", "wakatime.cli"])
        + rows(.vault, "Vaults", ["vault", "vaults"])
        + rows(.vault, "Concepts", ["okf.actor"])
        + rows(.vault, "From the vault", ["vault_settings"])
        + rows(.git, "Sync", ["git.sync_interval", "git.pull_on_launch"])
        + rows(.notifications, "Meetings", ["notifications.meetings", "notifications.meeting_lead"])
        + rows(.notifications, "Tasks", ["notifications.digest", "notifications.digest_time"])
        + rows(.capture, "Quick capture", ["capture.hotkey", "capture.target", "capture.heading"])
        + rows(.capture, "Scratchpad", ["scratchpad.note"])
        + rows(.terminal, "Terminal", ["terminal.shell", "terminal.font_size"])
        + rows(.home, "Home page", ["home.image"])
        + rows(.home, "Tabs", ["home.new_tab"])

    /// The keys of the template that are set in the file only, each with why
    /// the window has no control for it.
    public static let fileOnly: [String: String] = [
        "calendar.working_day": "a rule of the vault (more-vault-settings), written as HH:MM-HH:MM",
        "notifications.digest_filter": "Tasks query lines, a list written by hand",
        "tasks.default_scheduled": "a rule of the vault (more-vault-settings)",
        "tasks.folders": "a rule of the vault: the folders of its task files",
        "jobs.waiting": "a rule of the vault: its job stages",
        "jobs.closed": "a rule of the vault: its job stages",
        "export.logo": "daftar-cli export's own setting; the app reads it not",
        "export.footer": "daftar-cli export's own setting; the app reads it not",
    ]

    /// The keys of a section of rules, which no list can name ahead:
    /// `[notifications.rules.<id>]`, `[tasks.statuses.<id>]`,
    /// `[properties.types]` and `[folders."<folder>"]`. The Notifications
    /// pane lists the rules; they are written in the file.
    public static func isRule(_ key: String) -> Bool {
        ["notifications.rules.", "tasks.statuses.", "properties.types.", "folders."].contains { key.hasPrefix($0) }
    }

    /// The rows of [pane], and the headers they are under in order.
    public static func sections(of pane: Pane) -> [String] {
        var seen: [String] = []
        for row in rows where row.pane == pane && !seen.contains(row.section) { seen.append(row.section) }
        return seen
    }

    public static func row(of key: String) -> Row? { rows.first { $0.key == key } }

    /// The keys [config] sets that have neither a control nor a line in
    /// `fileOnly`: what a new setting's change forgot.
    public static func missing(in config: String) -> [String] {
        ConfigFile(text: config).keys.filter { row(of: $0) == nil && fileOnly[$0] == nil && !isRule($0) }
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
