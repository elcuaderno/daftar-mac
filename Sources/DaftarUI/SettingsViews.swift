import AppKit
import DaftarCore
import SwiftUI

/// The Settings window: a pane for each thing a person changes (`SettingsPanes`
/// in the core is the table of which key is where, held against the
/// settings file's template by a test).
struct SettingsView: View {
    var body: some View {
        TabView {
            ForEach(SettingsPanes.Pane.allCases, id: \.self) { pane in
                Self.content(of: pane).tabItem { Label(pane.title, systemImage: pane.symbol) }
            }
        }
        .frame(width: 660)
        .tint(Palette.accent)
        .safeAreaInset(edge: .bottom) { SettingsProblem() }
    }

    @ViewBuilder static func content(of pane: SettingsPanes.Pane) -> some View {
        switch pane {
        case .general: GeneralSettings()
        case .reading: ReadingSettings()
        case .editor: EditorSettings()
        case .files: FilesSettings()
        case .vault: VaultSettingsTab()
        case .git: GitSettings()
        case .notifications: NotificationSettings()
        case .capture: CaptureSettings()
        case .terminal: TerminalSettings()
        case .home: HomeSettings()
        }
    }

    /// The Neovim config beside Daftar's own settings file, as the file names it.
    static func daftarInit(_ settings: AppSettings) -> String {
        settings.url.deletingLastPathComponent().appending(path: "init.lua").path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// Why a change in this window was not kept in the settings file, when it was not.
struct SettingsProblem: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let problem = store.settings.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(Palette.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .accessibilityLabel("Settings not saved. \(problem)")
        }
    }
}

/// Settings › General: how the app looks and what it shows outside its windows.
struct GeneralSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $settings.appearance) {
                    ForEach(AppSettings.Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fromVault("appearance.theme", settings)
                Picker("Dark palette", selection: $settings.darkPalette) {
                    ForEach(AppSettings.DarkPalette.allCases) { Text($0.title).tag($0) }
                }
                .fromVault("appearance.dark_palette", settings)
            }
            Section("App") {
                Toggle("Count today's tasks on the Dock icon", isOn: $settings.dockBadge)
                    .fromVault("appearance.dock_badge", settings)
                Toggle("Hide the menu bar", isOn: $settings.hideMenuBar)
                    .help("The menu bar comes back when the pointer reaches the top of the screen.")
                    .fromVault("appearance.hide_menu_bar", settings)
                Toggle("Open the last tabs at launch", isOn: $settings.restoreTabs)
                    .help("The tabs the window had when Daftar was quit, each note where you were reading. Off starts on the home page.")
                    .fromVault("window.restore_tabs", settings)
                Toggle("Show notes in Spotlight", isOn: $settings.spotlight)
                    .help("The index is on this Mac only. Excluded files are left out.")
                    .fromVault("appearance.spotlight", settings)
            }
            Section("Calendar") {
                Toggle("Persian calendar", isOn: $settings.persianCalendar)
                    .help("The Solar Hijri date on the home page and Today, and the Jalali month in the day picker.")
                    .fromVault("appearance.persian_calendar", settings)
                Picker("Holidays and feasts", selection: Binding { settings.place?.key ?? "" } set: { settings.calendarPlace = $0 }) {
                    Text("None").tag("")
                    ForEach(CalendarEvents.Place.allCases, id: \.self) { Text($0.name).tag($0.key) }
                }
                .help("Shown on Today, the home page and the day picker, each opening its note when the vault has one by that name.")
                .fromVault("calendar.place", settings)
            }
            Section {
                LabeledContent("Settings file") {
                    HStack {
                        Text(settings.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .foregroundStyle(.secondary).font(.callout.monospaced())
                        Button("Show in Finder") { settings.revealFile() }
                    }
                }
            } header: {
                Text("Settings file")
            } footer: {
                Text("Every setting is in this file. Edit it in any editor; the app follows the change at once.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings › Reading: a note's text, its measure, and how a note opens.
struct ReadingSettings: View {
    @Environment(VaultStore.self) private var store

    /// Apple's faces first, then every family installed, so any font can be picked.
    static func textFonts(current: String) -> [String] {
        var names = ["New York", "SF Pro", "SF Pro Rounded"] + NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
        if !names.contains(current) { names.insert(current, at: 0) }
        return names
    }

    static func codeFonts(current: String) -> [String] {
        let fixed = NSFontManager.shared.availableFontFamilies.filter { family in
            !family.hasPrefix(".") && (NSFont(name: family, size: 12)?.isFixedPitch ?? false
                || NSFontManager.shared.availableMembers(ofFontFamily: family)?.first.flatMap { $0.first as? String }
                    .flatMap { NSFont(name: $0, size: 12)?.isFixedPitch } ?? false)
        }
        var names = ["SF Mono"] + fixed
        if !names.contains(current) { names.insert(current, at: 0) }
        return names
    }

    /// What each of the three measures says for its value: 0 is a word, not a number.
    static func textWidthTitle(_ value: Int) -> String { value == 0 ? "Text width: the whole window" : "Text width: \(value) em" }
    static func blockWidthTitle(_ value: Int) -> String { value == 0 ? "Wide blocks: as wide as the text" : "Wide blocks: up to \(value) em" }
    static func readingLineTitle(_ value: Int) -> String { value == 0 ? "Reading line: off" : "Reading line: \(value)%" }

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                Picker("Font", selection: $settings.font) {
                    ForEach(Self.textFonts(current: settings.font), id: \.self) { Text($0).tag($0) }
                }
                .fromVault("appearance.font", settings)
                Picker("Code font", selection: $settings.codeFont) {
                    ForEach(Self.codeFonts(current: settings.codeFont), id: \.self) { Text($0).tag($0) }
                }
                .fromVault("appearance.code_font", settings)
                Stepper("Text size: \(settings.textSize) pt", value: $settings.textSize, in: 10...28)
                    .fromVault("appearance.text_size", settings)
                Stepper(Self.textWidthTitle(settings.textWidth)) {
                    settings.textWidth = SettingsPanes.stepped(settings.textWidth, up: true, lowest: 20, highest: 60)
                } onDecrement: {
                    settings.textWidth = SettingsPanes.stepped(settings.textWidth, up: false, lowest: 20, highest: 60)
                }
                .help("The widest a line of text is, in the reader and the editor, in em of the text size: 35 is about 70 letters. Down from 20 it is the whole window.")
                .fromVault("appearance.text_width", settings)
                Stepper(Self.blockWidthTitle(settings.blockWidth)) {
                    settings.blockWidth = SettingsPanes.stepped(settings.blockWidth, up: true, lowest: 40, highest: 120, step: 5)
                } onDecrement: {
                    settings.blockWidth = SettingsPanes.stepped(settings.blockWidth, up: false, lowest: 40, highest: 120, step: 5)
                }
                .help("The widest a table, a code block or a picture may grow past the text, in em: 60 is about 120 letters. Down from 40 they keep to the text's width.")
                .fromVault("appearance.block_width", settings)
                Stepper(Self.readingLineTitle(settings.readingLine)) {
                    settings.readingLine = SettingsPanes.stepped(settings.readingLine, up: true, lowest: 6, highest: 100, step: 6)
                } onDecrement: {
                    settings.readingLine = SettingsPanes.stepped(settings.readingLine, up: false, lowest: 6, highest: 100, step: 6)
                }
                .help("The band on the line being read in a paragraph of many lines, in percent of the accent colour. Off, j and k go a paragraph at a time.")
                .fromVault("appearance.reading_line", settings)
            } header: {
                Text("Text")
            } footer: {
                Text("The reader and the editor share the font, the size and the width. Persian always uses Vazirmatn.")
            }
            Section("Notes") {
                Picker("Notes open folded", selection: $settings.foldSections) {
                    Text("As the vault says").tag(AppSettings.FoldSections.vault)
                    Text("Always").tag(AppSettings.FoldSections.always)
                    Text("Never").tag(AppSettings.FoldSections.never)
                }
                .help("A note opens with its sections folded, each heading saying what is under it. A note whose sections you fold or open yourself stays as you left it. The vault says so with reader.folded in its .daftar.toml.")
                .fromVault("appearance.fold_sections", settings)
                Toggle("Section bar in the reader", isOn: $settings.sectionBar)
                    .help("The heading path of the place being read, at the top of the note. A click on a heading goes to it.")
                    .fromVault("appearance.section_bar", settings)
                Toggle("Preview a link under the pointer", isOn: $settings.linkPreview)
                    .help("Resting the pointer on a link to a note shows the note's title and its first lines in a small card.")
                    .fromVault("appearance.link_preview", settings)
                Toggle("Load pictures from the web", isOn: $settings.remoteImages)
                    .help("Off, a picture from another site is a placeholder until you click it, so opening a note tells no site.")
                    .fromVault("appearance.remote_images", settings)
            }
            Section {
                Toggle("Table of contents", isOn: $settings.exportContents)
                    .fromVault("export.contents", settings)
                Toggle("Landscape", isOn: $settings.exportLandscape)
                    .fromVault("export.landscape", settings)
            } header: {
                Text("Export as PDF")
            } footer: {
                Text("What the export panel starts with: the headings before the note, each with its page, and the page on its side. The panel keeps its last choice here.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings › Files & Search: what the lists leave out, search by meaning, and WakaTime.
struct FilesSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                HiddenNamesField(settings: settings)
                    .fromVault("files.hidden", settings)
                Toggle("Show hidden files", isOn: $settings.showHidden)
                    .fromVault("files.show_hidden", settings)
            } header: {
                Text("Hidden files")
            } footer: {
                Text("Files with these names, in any folder, and Obsidian's excluded files are not in the file tree, quick open, search or the graph. A link to one still opens it.")
            }
            Section {
                Toggle("Search by meaning", isOn: $settings.meaningSearch)
                    .fromVault("meaning.search", settings)
                Stepper(settings.meaningRefresh == 0 ? "Keep the index fresh: never" : "Keep the index fresh: \(settings.meaningRefresh) min after a change",
                    value: $settings.meaningRefresh, in: 0...240, step: 5)
                    .disabled(!settings.meaningSearch)
                    .fromVault("meaning.refresh_minutes", settings)
            } header: {
                Text("Search by meaning")
            } footer: {
                Text("“By meaning” under the search and “Related notes” in the inspector, with daftar-cli's model on this Mac. The model (531 MB) is downloaded once, when you ask.")
            }
            Section {
                Toggle("Send reading and writing time to WakaTime", isOn: $settings.wakatime)
                TextField("wakatime-cli", text: $settings.wakatimeCLI, prompt: Text("Found on its own"))
                    .help("wakatime.cli: empty finds wakatime-cli in ~/.wakatime or Homebrew.")
                    .disabled(!settings.wakatime)
            } header: {
                Text("WakaTime")
            } footer: {
                Text(WakaTime.cli(settings.wakatimeCLI) == nil
                    ? "wakatime-cli is not installed: brew install wakatime-cli. The key is read from ~/.wakatime.cfg."
                    : "Uses wakatime-cli and the key in ~/.wakatime.cfg. The note's path and the vault's name leave this Mac.")
            }
        }
        .formStyle(.grouped)
    }
}

/// `files.hidden` as names with commas between them, written when the field
/// is submitted or left, so a comma being typed is not taken away.
struct HiddenNamesField: View {
    let settings: AppSettings
    @ViewState private var text = ""

    var body: some View {
        TextField("Hidden files", text: $text, prompt: Text("CLAUDE.md, AGENTS.md"))
            .onSubmit(save)
            .onAppear { text = settings.hiddenNames.joined(separator: ", ") }
            .onDisappear(perform: save)
            .onChange(of: settings.hiddenNames) { _, names in text = names.joined(separator: ", ") }
    }

    private func save() {
        settings.hiddenNames = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

struct NotificationSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                Toggle("Announce meetings", isOn: $settings.meetingAlerts)
                    .fromVault("notifications.meetings", settings)
                Stepper("\(settings.meetingLead) minutes before", value: $settings.meetingLead, in: 0...60)
                    .disabled(!settings.meetingAlerts)
                    .fromVault("notifications.meeting_lead", settings)
            } header: {
                Text("Meetings")
            } footer: {
                Text("Meetings come from the week notes in Calendar/, which Daftar on the phone writes.")
            }
            Section {
                Toggle("Morning digest of the tasks due", isOn: $settings.taskDigest)
                    .fromVault("notifications.digest", settings)
                DatePicker("At", selection: digestTime, displayedComponents: .hourAndMinute)
                    .disabled(!settings.taskDigest)
                    .fromVault("notifications.digest_time", settings)
            } header: {
                Text("Tasks")
            }
            Section {
                ForEach(settings.notificationRules, id: \.id) { rule in
                    LabeledContent(rule.alertTitle, value: "\(rule.note.isEmpty ? "A query" : rule.note) at \(AppSettings.clock(rule.at))")
                }
            } header: {
                Text("Rules")
            } footer: {
                Text(settings.notificationRules.isEmpty
                    ? "None. A rule is a [notifications.rules.<id>] section of the settings file or the vault's .daftar.toml: at a time each day, an alert when a note has no heading for today, when a Tasks query has open tasks (query), or when a note has not changed for some days (quiet_days)."
                    : "Each rings at its time when its note has no heading for today, its query has open tasks, or its note has been quiet for its days. They are [notifications.rules.<id>] sections of the settings file or the vault's .daftar.toml.")
            }
            Section {
                Button("Open Notification Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.meetingAlerts) { replan() }
        .onChange(of: settings.meetingLead) { replan() }
        .onChange(of: settings.taskDigest) { replan() }
        .onChange(of: settings.digestTime) { replan() }
        .onChange(of: settings.notificationRules) { replan() }
    }

    private func replan() {
        Task { await Notifier.shared.plan(store: store) }
    }

    private var digestTime: Binding<Date> {
        Binding {
            Calendar.current.date(
                bySettingHour: store.settings.digestTime / 60, minute: store.settings.digestTime % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            store.settings.digestTime = (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
        }
    }
}

struct GitSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                Picker("Sync automatically", selection: $settings.syncInterval) {
                    Text("Off").tag(0)
                    Text("Every minute").tag(1)
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                    if ![0, 1, 5, 15].contains(settings.syncInterval) {
                        Text("Every \(settings.syncInterval) minutes").tag(settings.syncInterval)
                    }
                }
                .fromVault("git.sync_interval", settings)
                Toggle("Pull when the app starts", isOn: $settings.pullOnLaunch)
                    .fromVault("git.pull_on_launch", settings)
            } header: {
                Text("Sync")
            } footer: {
                Text(store.readOnly
                    ? "This vault is read-only on this Mac: a sync is a pull that only fast-forwards, with no commit and no push. Settings › Vault has the switch."
                    : "A sync commits, pulls with a rebase and pushes, with the system git and the clone's SSH key (Settings › Vault), else yours. Keep it off while Obsidian's git plugin syncs the same folder: two syncs at once can conflict.")
            }
            if let error = store.syncError {
                Section("Last error") {
                    Text(error).font(.callout.monospaced()).textSelection(.enabled)
                }
            } else if let last = store.lastSync {
                LabeledContent("Last sync", value: last.formatted(date: .abbreviated, time: .shortened))
            }
        }
        .formStyle(.grouped)
    }
}

/// Settings › Editor: writing, the two modes, and Neovim, whose rows are off until it is on.
struct EditorSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        let found = NeovimClient.locate(settings.nvimPath)
        let vim = settings.vimMode
        Form {
            Section("Writing") {
                Toggle("Hide the marks away from the cursor (live preview)", isOn: $settings.livePreview)
                    .fromVault("editor.live_preview", settings)
                Toggle("Show the format bar over a selection", isOn: $settings.formatBar)
                    .fromVault("editor.format_bar", settings)
                Toggle("Show a list of what to insert after a /", isOn: $settings.slashMenu)
                    .help("A / typed at the start of a word shows a list (a heading, a task, a callout, a table), filtered as you type. Off, a / is only a /.")
                    .fromVault("editor.slash_menu", settings)
                Toggle("Show the front matter as properties", isOn: $settings.propertiesForm)
                    .fromVault("editor.properties_form", settings)
                Toggle("Check spelling as you type", isOn: $settings.spellCheck)
                    .fromVault("editor.spell_check", settings)
                Toggle("Format the note when you leave the editor", isOn: $settings.formatOnSave)
                    .help("daftar-cli fmt, with the vault's .prettierrc: never while you type")
                    .fromVault("editor.format_on_save", settings)
            }
            Section("Modes") {
                Toggle("Keep the cursor's line in the middle (typewriter)", isOn: $settings.typewriter)
                    .fromVault("editor.typewriter", settings)
                Toggle("Dim all but the cursor's paragraph (focus)", isOn: $settings.focusMode)
                    .help("Every paragraph but the cursor's is drawn at 45%. Also View › Focus Mode.")
                    .fromVault("editor.focus", settings)
            }
            Section {
                Toggle("Edit with Neovim", isOn: $settings.vimMode)
                Group {
                    LabeledContent("nvim") {
                        Text(found?.path ?? "Not found").foregroundStyle(found == nil ? Palette.red : .secondary)
                    }
                    TextField("Path", text: $settings.nvimPath, prompt: Text("Found on its own"))
                    Picker("Configuration", selection: $settings.nvimConfig) {
                        Text("Mine (init.lua)").tag("user")
                        Text("Daftar's (\(SettingsView.daftarInit(settings)))").tag(SettingsView.daftarInit(settings))
                        Text("None (--clean)").tag("clean")
                        if !["user", "clean", SettingsView.daftarInit(settings)].contains(settings.nvimConfig) {
                            Text(settings.nvimConfig).tag(settings.nvimConfig)
                        }
                    }
                    Toggle("Slide the cursor", isOn: $settings.animateCursor)
                        .fromVault("editor.animate_cursor", settings)
                    Toggle("Leave a trail behind it", isOn: $settings.cursorTrail)
                        .disabled(!settings.animateCursor)
                        .fromVault("editor.cursor_trail", settings)
                    Picker("Cursor effect", selection: $settings.cursorEffect) {
                        ForEach(AppSettings.CursorEffect.allCases) { Text($0.title).tag($0) }
                    }
                    .fromVault("editor.cursor_effect", settings)
                    Picker("Option key as Meta", selection: $settings.optionAsMeta) {
                        Text("Neither").tag(VimKeys.OptionKey.none)
                        Text("Left").tag(VimKeys.OptionKey.left)
                        Text("Right").tag(VimKeys.OptionKey.right)
                        Text("Both").tag(VimKeys.OptionKey.both)
                    }
                    .fromVault("editor.option_as_meta", settings)
                    Toggle("Blur the note behind the menu and the command line", isOn: $settings.blurPanels)
                        .fromVault("editor.blur_panels", settings)
                }
                .disabled(!vim)
            } header: {
                Text("Neovim")
            } footer: {
                Text("Your Neovim owns the buffer and writes the file; the editor shows it, with its colours, images and right-to-left text. Your config sees g:daftar = 1. ⌘ shortcuts stay with the app. The cursor moves as in Neovide; an Option key that is Meta sends <M-x> to Neovim and no longer types å or €. Reduce Motion stops the slide and the effects.")
            }
        }
        .formStyle(.grouped)
    }
}

struct TerminalSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                TextField("Shell", text: $settings.shell, prompt: Text(ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"))
                Stepper("Font size: \(settings.terminalFontSize) pt", value: $settings.terminalFontSize, in: 9...24)
                    .fromVault("terminal.font_size", settings)
            } header: {
                Text("Terminal")
            } footer: {
                Text("The terminal opens in the vault's folder with ⌃`. A change here applies to the next terminal.")
            }
        }
        .formStyle(.grouped)
    }
}
