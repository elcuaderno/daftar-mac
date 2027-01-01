import AppKit
import DaftarCore
import SwiftUI

/// The Settings window (`docs/specs/redesign.md` in daftar-linux, section
/// 14): a sidebar of two groups, App and This Vault, each page a row; the
/// page's form, a section per section of the table; and a search over
/// every row's title, section, page, key and aliases. `SettingsPanes` in
/// the core is the table: each row is placed by it, never by hand, and a
/// test holds it against the settings file's template.
struct SettingsView: View {
    @Environment(VaultStore.self) private var store
    @ViewState private var page: SettingsPanes.Page? = .general
    @ViewState private var query = ""
    /// The row a search result was chosen for: its page scrolls to it and marks it for a while.
    @ViewState private var marked: String?

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                ForEach(SettingsPanes.Group.allCases, id: \.self) { group in
                    Section(group.title) {
                        ForEach(SettingsPanes.pages.filter { $0.page.group == group }, id: \.page) { entry in
                            Label(entry.page.title, systemImage: entry.page.symbol).tag(entry.page)
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search Settings")
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Self.content(of: page ?? .general, marked: $marked)
            } else {
                SettingsSearchResults(query: query) { row in
                    query = ""
                    page = row.page
                    marked = row.key
                }
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .tint(Palette.accent)
        .safeAreaInset(edge: .bottom) { SettingsProblem() }
        .modifier(NotificationReplan())
    }

    /// The page [page] of the window, with [marked] the row to show first.
    static func content(of page: SettingsPanes.Page, marked: Binding<String?> = .constant(nil)) -> some View {
        SettingsPageView(page: page, marked: marked)
    }

    /// The Neovim config beside Daftar's own settings file, as the file names it.
    static func daftarInit(_ settings: AppSettings) -> String {
        settings.url.deletingLastPathComponent().appending(path: "init.lua").path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// One page: a section for each of its sections, every row of the table
/// under it, and on a This Vault page first the line that says where the
/// vault keeps its settings.
struct SettingsPageView: View {
    var page: SettingsPanes.Page
    @Binding var marked: String?
    @Environment(VaultStore.self) private var store

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                if page.group == .vault { VaultSettingsHeader() }
                ForEach(SettingsPanes.sections(of: page), id: \.self) { section in
                    Section {
                        ForEach(SettingsPanes.rows(of: page, section: section)) { row in
                            SettingRow(row: row)
                                .id(row.key)
                                .padding(4)
                                .overlay {
                                    if marked == row.key {
                                        RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.accent, lineWidth: 2).allowsHitTesting(false)
                                    }
                                }
                        }
                        if page == .tasks, section == "Areas" { AreaProblemsView() }
                    } header: {
                        Text(section)
                    } footer: {
                        if let footer = SettingsFooters.text(page, section, store: store) { Text(footer) }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(page.title)
            .task(id: marked) {
                guard let key = marked else { return }
                withMotion(.snappy) { proxy.scrollTo(key, anchor: .center) }
                try? await Task.sleep(for: .seconds(2))
                if marked == key { marked = nil }
            }
        }
    }
}

/// The first line of a This Vault page: where the vault keeps its settings,
/// with Open .daftar.toml.
struct VaultSettingsHeader: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        let file = store.hasSettingsFile
        Section {
            HStack(alignment: .firstTextBaseline) {
                Text(SettingsPanes.vaultHeader(name: store.name, readOnly: store.readOnly, hasFile: file))
                    .subdued()
                Spacer()
                if file {
                    Button(EmptyAction.openDaftarToml.label) { openDaftarToml(store: store) }
                }
            }
        }
    }
}

/// The search's rows: each with its place, `Page › Section`, and its
/// control live; a click on the place opens the page at the row. No row
/// found is the Settings search's empty state.
struct SettingsSearchResults: View {
    var query: String
    var open: (SettingsPanes.Row) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        let found = SettingsPanes.find(query)
        if found.isEmpty {
            EmptyStateView(state: EmptyStates.settingsSearch(query)) { action in
                if action == .openDaftarToml { openDaftarToml(store: store) }
            }
        } else {
            Form {
                ForEach(found) { row in
                    Section {
                        SettingRow(row: row)
                    } header: {
                        Button(row.place) { open(row) }
                            .buttonStyle(.link)
                            .help("Open \(row.page.title) at this setting")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Search")
        }
    }
}

/// What is wrong with the vault's `[areas.<id>]` tables (`Areas.problems`,
/// as `daftar-cli doctor` names them), under the Areas row: a table that is
/// no area, a note or a folder an area names that the vault has not, a task
/// note two areas list. Nothing when all is well.
struct AreaProblemsView: View {
    @Environment(VaultStore.self) private var store
    @ViewState private var problems: [Areas.Problem] = []

    var body: some View {
        // A VStack, not a Group: a `.task` on an empty Group never runs.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(problems.map(\.description), id: \.self) { problem in
                Label {
                    Text(problem).textSelection(.enabled)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.yellow)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Problem: \(problem)")
            }
        }
        // Every file of the vault is looked at: once a change, off the main thread.
        .task(id: store.revision) {
            let areas = store.areas, files = store.index.files, folders = store.index.emptyFolders
            let found = await Task.detached(priority: .utility) { areas.problems(files: files, folders: folders) }.value
            guard !Task.isCancelled, found != problems else { return }
            problems = found
        }
    }
}

/// Opens the vault's `.daftar.toml` in the editor of the window in front,
/// at [key]'s line when the file has it.
@MainActor
func openDaftarToml(store: VaultStore, key: String? = nil) {
    let line = key.flatMap { SettingsPanes.line(of: $0, in: store.settings.vaultFile) }
    guard let model = ActiveWindow.shared.model else { return }
    model.openSettingsFile(line: line, store: store)
    model.tabs?.window?.makeKeyAndOrderFront(nil)
}

/// One row of the table: its control, its listed value, or its button.
struct SettingRow: View {
    var row: SettingsPanes.Row

    var body: some View {
        switch row.kind {
        case .control: SettingControl(key: row.key)
        case .listed: ListedSetting(row: row)
        case .other: OtherSetting(key: row.key)
        }
    }
}

/// A key with no control: its value as the vault's file writes it, read-only, and Open .daftar.toml at its line.
struct ListedSetting: View {
    var row: SettingsPanes.Row
    @Environment(VaultStore.self) private var store

    var body: some View {
        let values = SettingsPanes.listedValue(row, vault: store.settings.vaultFile)
        LabeledContent {
            HStack(alignment: .firstTextBaseline) {
                Text(values.isEmpty ? "Not set in the vault" : values.joined(separator: "\n"))
                    .font(values.isEmpty ? .callout : .callout.monospaced())
                    .subdued()
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
                Button(EmptyAction.openDaftarToml.label) { openDaftarToml(store: store, key: row.key) }
                    .disabled(!store.hasSettingsFile)
            }
        } label: {
            Text(row.title)
        }
    }
}

/// A row that is no key of the file: the shortcuts sheet, this Mac's settings file, the clone's git config.
struct OtherSetting: View {
    var key: String
    @Environment(VaultStore.self) private var store

    var body: some View {
        switch key {
        case "shortcuts":
            LabeledContent("Keyboard shortcuts") {
                Button(CommandTable.mac("help.shortcuts").title) { ActiveWindow.shared.model?.shortcuts = true }
            }
        case "config":
            LabeledContent("This Mac's settings") {
                HStack {
                    Text(store.settings.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .subdued().font(.callout.monospaced())
                    Button("Show in Finder") { store.settings.revealFile() }
                }
            }
        default:
            CloneSettingsRows(part: key)
        }
    }
}

/// The control of one key of the settings file, as its row places it.
struct SettingControl: View {
    var key: String
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        switch key {
        // App › General.
        case "window.restore_tabs":
            Toggle("Open the last tabs at launch", isOn: $settings.restoreTabs)
                .help("The tabs the window had when Daftar was quit, each note where you were reading. Off starts on the home page.")
                .fromVault(key, settings)
        case "appearance.dock_badge":
            Toggle("Count today's tasks on the Dock icon", isOn: $settings.dockBadge).fromVault(key, settings)
        case "appearance.hide_menu_bar":
            Toggle("Hide the menu bar", isOn: $settings.hideMenuBar)
                .help("The menu bar comes back when the pointer reaches the top of the screen.")
                .fromVault(key, settings)
        case "appearance.spotlight":
            Toggle("Show notes in Spotlight", isOn: $settings.spotlight)
                .help("The index is on this Mac only. Excluded files are left out.")
                .fromVault(key, settings)
        // App › Appearance.
        case "appearance.theme":
            Picker("Theme", selection: $settings.appearance) {
                ForEach(AppSettings.Appearance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fromVault(key, settings)
        case "appearance.light_palette":
            Picker("Light palette", selection: $settings.lightPalette) {
                ForEach(AppSettings.LightPalette.allCases) { Text($0.title).tag($0) }
            }
            .help("Nítido has the strongest contrast.")
            .fromVault(key, settings)
        case "appearance.dark_palette":
            Picker("Dark palette", selection: $settings.darkPalette) {
                ForEach(AppSettings.DarkPalette.allCases) { Text($0.title).tag($0) }
            }
            .help("Carbón and Nítido noche are on black; Nítido noche has the strongest contrast.")
            .fromVault(key, settings)
        case "appearance.font":
            Picker("Font", selection: $settings.font) {
                ForEach(Self.textFonts(current: settings.font), id: \.self) { Text($0).tag($0) }
            }
            .fromVault(key, settings)
        case "appearance.code_font":
            Picker("Code font", selection: $settings.codeFont) {
                ForEach(Self.codeFonts(current: settings.codeFont), id: \.self) { Text($0).tag($0) }
            }
            .fromVault(key, settings)
        case "appearance.text_size":
            Stepper("Text size: \(settings.textSize) pt", value: $settings.textSize, in: 10...28).fromVault(key, settings)
        case "appearance.text_width":
            Stepper(Self.textWidthTitle(settings.textWidth)) {
                settings.textWidth = SettingsPanes.stepped(settings.textWidth, up: true, lowest: 20, highest: 60)
            } onDecrement: {
                settings.textWidth = SettingsPanes.stepped(settings.textWidth, up: false, lowest: 20, highest: 60)
            }
            .help("The widest a line of text is, in the reader and the editor, in em of the text size: 35 is about 70 letters. Down from 20 it is the whole window.")
            .fromVault(key, settings)
        case "appearance.block_width":
            Stepper(Self.blockWidthTitle(settings.blockWidth)) {
                settings.blockWidth = SettingsPanes.stepped(settings.blockWidth, up: true, lowest: 40, highest: 120, step: 5)
            } onDecrement: {
                settings.blockWidth = SettingsPanes.stepped(settings.blockWidth, up: false, lowest: 40, highest: 120, step: 5)
            }
            .help("The widest a table, a code block or a picture may grow past the text, in em: 60 is about 120 letters. Down from 40 they keep to the text's width.")
            .fromVault(key, settings)
        case "appearance.reading_line":
            Stepper(Self.readingLineTitle(settings.readingLine)) {
                settings.readingLine = SettingsPanes.stepped(settings.readingLine, up: true, lowest: 6, highest: 100, step: 6)
            } onDecrement: {
                settings.readingLine = SettingsPanes.stepped(settings.readingLine, up: false, lowest: 6, highest: 100, step: 6)
            }
            .help("The band on the line being read in a paragraph of many lines, in percent of the accent colour. Off, j and k go a paragraph at a time.")
            .fromVault(key, settings)
        // App › Reading.
        case "appearance.fold_sections":
            Picker("Notes open folded", selection: $settings.foldSections) {
                Text("As the vault says").tag(AppSettings.FoldSections.vault)
                Text("Always").tag(AppSettings.FoldSections.always)
                Text("Never").tag(AppSettings.FoldSections.never)
            }
            .help("A note opens with its sections folded, each heading saying what is under it. A note whose sections you fold or open yourself stays as you left it. The vault says so with reader.folded in its .daftar.toml.")
            .fromVault(key, settings)
        case "appearance.section_bar":
            Toggle("Section bar in the reader", isOn: $settings.sectionBar)
                .help("The heading path of the place being read, at the top of the note. A click on a heading goes to it.")
                .fromVault(key, settings)
        case "appearance.reading_caret":
            Toggle("Caret in the reader", isOn: $settings.readingCaret)
                .help("A caret on one letter of the line being read: h and l move it a letter at a time, w and b a word, 0 and $ to the line's ends, j and k a line.")
                .fromVault(key, settings)
        case "appearance.link_preview":
            Toggle("Preview a link under the pointer", isOn: $settings.linkPreview)
                .help("Resting the pointer on a link to a note shows the note's title and its first lines in a small card.")
                .fromVault(key, settings)
        case "appearance.remote_images":
            Toggle("Load pictures from the web", isOn: $settings.remoteImages)
                .help("Off, a picture from another site is a placeholder until you click it, so opening a note tells no site.")
                .fromVault(key, settings)
        case "export.contents":
            Toggle("Table of contents", isOn: $settings.exportContents).fromVault(key, settings)
        case "export.landscape":
            Toggle("Landscape", isOn: $settings.exportLandscape).fromVault(key, settings)
        // App › Editor.
        case "editor.live_preview":
            Toggle("Hide the marks away from the cursor (live preview)", isOn: $settings.livePreview).fromVault(key, settings)
        case "editor.format_bar":
            Toggle("Show the format bar over a selection", isOn: $settings.formatBar).fromVault(key, settings)
        case "editor.slash_menu":
            Toggle("Show a list of what to insert after a /", isOn: $settings.slashMenu)
                .help("A / typed at the start of a word shows a list (a heading, a task, a callout, a table), filtered as you type. Off, a / is only a /.")
                .fromVault(key, settings)
        case "editor.properties_form":
            Toggle("Show the front matter as properties", isOn: $settings.propertiesForm).fromVault(key, settings)
        case "editor.spell_check":
            Toggle("Check spelling as you type", isOn: $settings.spellCheck).fromVault(key, settings)
        case "editor.format_on_save":
            Toggle("Format the note when you leave the editor", isOn: $settings.formatOnSave)
                .help("daftar-cli fmt, with the vault's .prettierrc: never while you type")
                .fromVault(key, settings)
        case "editor.typewriter":
            Toggle("Keep the cursor's line in the middle (typewriter)", isOn: $settings.typewriter).fromVault(key, settings)
        case "editor.focus":
            Toggle("Dim all but the cursor's paragraph (focus)", isOn: $settings.focusMode)
                .help("Every paragraph but the cursor's is drawn at 45%. Also View › Use Focus Mode.")
                .fromVault(key, settings)
        case "editor.vim_mode":
            Toggle("Edit with Neovim", isOn: $settings.vimMode).fromVault(key, settings)
        case "editor.nvim":
            let found = NeovimClient.locate(settings.nvimPath)
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("nvim") {
                    Text(found?.path ?? "Not found").foregroundStyle(found == nil ? Palette.red : .secondary)
                }
                TextField("Path", text: $settings.nvimPath, prompt: Text("Found on its own"))
            }
            .disabled(!settings.vimMode)
            .fromVault(key, settings)
        case "editor.nvim_config":
            Picker("Configuration", selection: $settings.nvimConfig) {
                Text("Mine (init.lua)").tag("user")
                Text("Daftar's (\(SettingsView.daftarInit(settings)))").tag(SettingsView.daftarInit(settings))
                Text("None (--clean)").tag("clean")
                if !["user", "clean", SettingsView.daftarInit(settings)].contains(settings.nvimConfig) {
                    Text(settings.nvimConfig).tag(settings.nvimConfig)
                }
            }
            .disabled(!settings.vimMode)
            .fromVault(key, settings)
        case "editor.animate_cursor":
            Toggle("Slide the cursor", isOn: $settings.animateCursor).disabled(!settings.vimMode).fromVault(key, settings)
        case "editor.cursor_trail":
            Toggle("Leave a trail behind it", isOn: $settings.cursorTrail)
                .disabled(!settings.vimMode || !settings.animateCursor)
                .fromVault(key, settings)
        case "editor.cursor_effect":
            Picker("Cursor effect", selection: $settings.cursorEffect) {
                ForEach(AppSettings.CursorEffect.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!settings.vimMode)
            .fromVault(key, settings)
        case "editor.option_as_meta":
            Picker("Option key as Meta", selection: $settings.optionAsMeta) {
                Text("Neither").tag(VimKeys.OptionKey.none)
                Text("Left").tag(VimKeys.OptionKey.left)
                Text("Right").tag(VimKeys.OptionKey.right)
                Text("Both").tag(VimKeys.OptionKey.both)
            }
            .disabled(!settings.vimMode)
            .fromVault(key, settings)
        case "editor.blur_panels":
            Toggle("Blur the note behind the menu and the command line", isOn: $settings.blurPanels)
                .disabled(!settings.vimMode)
                .fromVault(key, settings)
        // App › Notifications.
        case "notifications.meetings":
            Toggle("Announce meetings", isOn: $settings.meetingAlerts).fromVault(key, settings)
        case "notifications.meeting_lead":
            Stepper("\(settings.meetingLead) minutes before", value: $settings.meetingLead, in: 0...60)
                .disabled(!settings.meetingAlerts)
                .fromVault(key, settings)
        case "notifications.digest":
            Toggle("Morning digest of the tasks due", isOn: $settings.taskDigest).fromVault(key, settings)
        case "notifications.digest_time":
            DatePicker("At", selection: digestTime, displayedComponents: .hourAndMinute)
                .disabled(!settings.taskDigest)
                .fromVault(key, settings)
        // App › Capture.
        case "capture.hotkey":
            let spec = HotKeySpec.parse(settings.captureHotkey)
            let problem = QuickCaptureController.shared.model.hotKeyProblem
            VStack(alignment: .leading, spacing: 6) {
                TextField("Shortcut", text: $settings.captureHotkey, prompt: Text("Off"))
                LabeledContent("Keys") {
                    Text(spec?.symbols ?? "Off").foregroundStyle(problem == nil ? .secondary : Palette.red)
                }
                if let problem { Text(problem).font(.caption).foregroundStyle(Palette.red) }
            }
            .fromVault(key, settings)
        case "capture.target":
            TextField("Note", text: $settings.captureTarget, prompt: Text("daily")).fromVault(key, settings)
        case "capture.heading":
            TextField("Under the heading", text: $settings.captureHeading, prompt: Text("The end of the note")).fromVault(key, settings)
        case "scratchpad.note":
            TextField("Inbox note", text: $settings.scratchpadNote, prompt: Text("Scratchpad.md")).fromVault(key, settings)
        // App › Terminal.
        case "terminal.shell":
            TextField("Shell", text: $settings.shell, prompt: Text(ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")).fromVault(key, settings)
        case "terminal.font_size":
            Stepper("Font size: \(settings.terminalFontSize) pt", value: $settings.terminalFontSize, in: 9...24).fromVault(key, settings)
        // App › Privacy.
        case "wakatime.enabled":
            Toggle("Send reading and writing time to WakaTime", isOn: $settings.wakatime).fromVault(key, settings)
        case "wakatime.cli":
            TextField("wakatime-cli", text: $settings.wakatimeCLI, prompt: Text("Found on its own"))
                .help("wakatime.cli: empty finds wakatime-cli in ~/.wakatime or Homebrew.")
                .disabled(!settings.wakatime)
                .fromVault(key, settings)
        // This Vault › Vaults.
        case "vault":
            VStack(alignment: .leading, spacing: 8) {
                ForEach(store.listedVaults.filter(\.inUse)) { VaultRow(vault: $0) }
                Button("Open Vault…") { chooseVault(store) }
                    .help("Opens a folder as the vault in use, and adds it to this list")
            }
            .fromVault(key, settings)
        case "vaults":
            VStack(alignment: .leading, spacing: 8) {
                let others = store.listedVaults.filter { !$0.inUse }
                if others.isEmpty { Text("No other vault").subdued() }
                ForEach(others) { VaultRow(vault: $0) }
            }
            .fromVault(key, settings)
        case "vault_settings":
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Use the settings the vault carries", isOn: $settings.followsVault)
                    .help("vault_settings in the settings file. Off, no setting of the app is read from any vault.")
                if !settings.declinedKeys.isEmpty {
                    LabeledContent("Declined here") { Self.keys(settings.declinedKeys) }
                }
                if !settings.fromVault.isEmpty {
                    LabeledContent("From the vault") { Self.keys(settings.fromVault.sorted()) }
                }
                if !settings.refusedByVault.isEmpty {
                    LabeledContent("Not taken") { Self.keys(settings.refusedByVault) }
                        .help("A vault never sets a key that names a program, a file outside the vault, or what leaves this Mac.")
                }
            }
            .fromVault(key, settings)
        // This Vault › Sync.
        case "git.sync_interval":
            Picker("Sync automatically", selection: $settings.syncInterval) {
                Text("Off").tag(0)
                Text("Every minute").tag(1)
                Text("Every 5 minutes").tag(5)
                Text("Every 15 minutes").tag(15)
                if ![0, 1, 5, 15].contains(settings.syncInterval) {
                    Text("Every \(settings.syncInterval) minutes").tag(settings.syncInterval)
                }
            }
            .fromVault(key, settings)
        case "git.pull_on_launch":
            Toggle("Pull when the app starts", isOn: $settings.pullOnLaunch).fromVault(key, settings)
        // This Vault › Tasks.
        case "today.layout":
            Toggle("Today: Show every section", isOn: Binding { settings.todayLayout == .full } set: { settings.todayLayout = $0 ? .full : .short })
                .help("Off, Today keeps its four parts: the meetings and the timeline, Do today, the job search's next event, and Slipped and waiting. On, every section is its own card.")
                .fromVault(key, settings)
        // This Vault › Calendar.
        case "appearance.persian_calendar":
            Toggle("Persian calendar", isOn: $settings.persianCalendar)
                .help("The Solar Hijri date on the home page and Today, and the Jalali month in the day picker.")
                .fromVault(key, settings)
        case "calendar.place":
            Picker("Holidays and feasts", selection: Binding { settings.place?.key ?? "" } set: { settings.calendarPlace = $0 }) {
                Text("None").tag("")
                ForEach(CalendarEvents.Place.allCases, id: \.self) { Text($0.name).tag($0.key) }
            }
            .help("Shown on Upcoming, the home page and the day picker, each opening its note when the vault has one by that name.")
            .fromVault(key, settings)
        // This Vault › Files.
        case "files.hidden":
            HiddenNamesField(settings: settings).fromVault(key, settings)
        case "files.show_hidden":
            Toggle("Show hidden files", isOn: $settings.showHidden).fromVault(key, settings)
        case "meaning.search":
            Toggle("Search by meaning", isOn: $settings.meaningSearch).fromVault(key, settings)
        case "meaning.refresh_minutes":
            Stepper(settings.meaningRefresh == 0 ? "Keep the index fresh: never" : "Keep the index fresh: \(settings.meaningRefresh) min after a change",
                value: $settings.meaningRefresh, in: 0...240, step: 5)
                .disabled(!settings.meaningSearch)
                .fromVault(key, settings)
        // This Vault › Home.
        case "home.image":
            HomePictureControl().fromVault(key, settings)
        case "home.new_tab":
            Picker("New tab opens", selection: $settings.newTab) {
                Text("The home page").tag(AppSettings.NewTab.home)
                Text("The same note").tag(AppSettings.NewTab.note)
            }
            .fromVault(key, settings)
        case "sidebar.hidden":
            SidebarRowsControl().fromVault(key, settings)
        case "sidebar.tags_folded":
            // Changed here, it is how Tags is now: the fold the person left goes.
            Toggle("Tags start folded", isOn: Binding { settings.tagsFolded } set: {
                settings.tagsFolded = $0
                store.treeBook.tags = nil
            })
            .fromVault(key, settings)
        // This Vault › Concepts.
        case "okf.actor":
            TextField("Verify as", text: $settings.okfActor, prompt: Text("The name of your git email"))
                .help("okf.actor: Mark as Verified signs a concept as human:<this name>")
                .fromVault(key, settings)
        default:
            Text(key).subdued()
        }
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

    static func keys(_ keys: [String]) -> some View {
        Text(keys.joined(separator: ", ")).font(.callout.monospaced()).subdued()
            .multilineTextAlignment(.trailing).textSelection(.enabled)
    }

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
}

/// The words under a section of the window: what its rows do, where it is not plain.
enum SettingsFooters {
    @MainActor
    static func text(_ page: SettingsPanes.Page, _ section: String, store: VaultStore) -> String? {
        switch (page, section) {
        case (.general, "This Mac"): "Every setting of this Mac is in this file. Edit it in any editor; the app follows the change at once."
        case (.appearance, "Text"): "The reader and the editor share the font, the size and the width. With SF Pro, a note's title and headings are in Literata; any other font is used for them too. Persian always uses Vazirmatn."
        case (.reading, "Export as PDF"):
            "What the export panel starts with: the headings before the note, each with its page, and the page on its side. The panel keeps its last choice here."
        case (.editor, "Neovim"):
            "Your Neovim owns the buffer and writes the file; the editor shows it, with its colours, images and right-to-left text. Your config sees g:daftar = 1. ⌘ shortcuts stay with the app. The cursor moves as in Neovide; an Option key that is Meta sends <M-x> to Neovim and no longer types å or €. Reduce Motion stops the slide and the effects."
        case (.notifications, "Meetings"): "Meetings come from the week notes in Calendar/, which Daftar on the phone writes."
        case (.notifications, "Rules"):
            "A rule is a [notifications.rules.<id>] section of the settings file or the vault's .daftar.toml: at a time each day, an alert when a note has no heading for today, when a Tasks query has open tasks (query), when a note has not changed for some days (quiet_days), with the note to read tonight (tonight = true), when a tracker has nothing logged (tracker), or some days before a date marked in a note (ahead)."
        case (.capture, "Capture"):
            "The shortcut opens the capture panel from any app; it is written as ctrl+opt+n, cmd+shift+space or f13, and empty turns it off. “daily” is today's note, as \(CommandTable.mac("go.periodic-note").key) opens it; a path such as Inbox.md names one note. The heading may hold the day, ## {{date:YYYY-MM-DD}}, so one note gets a section for each day. Return adds the line, ⌘↩ adds it as a task."
        case (.capture, "Scratchpad"):
            "Go to Inbox (\(CommandTable.mac("go.inbox").key)) lists the items of this note, and Open Scratchpad opens it, made empty when it is not there yet. To capture into it, name it as the note above."
        case (.terminal, "Terminal"): "The terminal opens in the vault's folder with ⌃`. A change here applies to the next terminal."
        case (.privacy, "WakaTime"):
            WakaTime.cli(store.settings.wakatimeCLI) == nil
                ? "wakatime-cli is not installed: brew install wakatime-cli. The key is read from ~/.wakatime.cfg."
                : "Uses wakatime-cli and the key in ~/.wakatime.cfg. The note's path and the vault's name leave this Mac."
        case (.vaults, "Vaults"):
            "One vault is open at a time. Switch changes to another in the running app: the notes you are editing are saved first, and each vault keeps its tabs and reading places. Forget takes a vault out of this list and touches no file."
        case (.vaults, "This clone"):
            "These belong to this clone alone, in its git config (.git/config), and are never committed. An empty field takes the key away. With no name or email here, the vault's own (git.name and git.email in its .daftar.toml) sign the commits, then your git config's."
        case (.vaults, "Settings from the vault"):
            "A vault may carry settings of the app in the .daftar.toml at its root, and its value wins over this Mac's. To keep this Mac's own value for one, right-click its control, or name its key in vault_settings in the settings file."
        case (.sync, "Sync"):
            store.readOnly
                ? "This vault is read-only on this Mac: a sync is a pull that only fast-forwards, with no commit and no push."
                : "A sync commits, pulls with a rebase and pushes, with the system git and the clone's SSH key, else yours."
        case (.tasks, "Areas"):
            "An area is a table [areas.<id>] of the vault's .daftar.toml: its task notes, its folders and whether the job search is its. The focus (\(CommandTable.mac("go.focus").key)) shows one area at a time."
        case (.files, "Files"):
            "Files with these names, in any folder, and Obsidian's excluded files are not in the file tree, quick open, search or the graph. A link to one still opens it."
        case (.files, "Search by meaning"):
            "“By meaning” under the search and “Related notes” in the inspector, with daftar-cli's model on this Mac. The model (531 MB) is downloaded once, when you ask."
        case (.home, "Home page"):
            "The picture fills the page a window or a pane shows with no note open. PNG, JPEG, HEIC or WebP. A picture in the vault is kept as its path in the vault. Tonight's read is a card with one note a night, here and on Today, from the folders of [tonight] in the vault's .daftar.toml."
        case (.home, "Sidebar"): "A row can be hidden, never moved. A hidden area keeps its place in the focus's menu and the palette."
        case (.concepts, "Concepts"):
            "A note with a type in its properties is a concept, as the Open Knowledge Format has it: the inspector shows who confirmed it and whether it is stale, and Mark as Verified adds your name and the time."
        default: nil
        }
    }
}

/// `sidebar.hidden` as a switch for each place and area of the sidebar.
struct SidebarRowsControl: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        let settings = store.settings
        let rows = settings.sidebarRows
        let areas = settings.areas
        VStack(alignment: .leading, spacing: 4) {
            Text("Shown in the sidebar")
            ForEach(SidebarRows().sections(areas: areas.ids), id: \.section) { section in
                ForEach(section.places, id: \.self) { place in
                    Toggle(SidebarPlaces.title(place, areas: areas), isOn: Binding { !rows.hides(place) } set: { shown in
                        settings.sidebarHidden = settings.sidebarRows.hiding(place, !shown)
                    })
                    .padding(.leading, 12)
                }
            }
        }
    }
}

/// `home.image`: the picture, chosen in a panel or cleared.
struct HomePictureControl: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        let settings = store.settings
        let url = Home.pictureURL(settings.homeImage, vault: store.root)
        let missing = url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? !settings.homeImage.isEmpty
        LabeledContent("Picture") {
            HStack(spacing: 10) {
                ZStack {
                    Palette.background
                    if let url, !missing { HomePicture(url: url) }
                }
                .frame(width: 96, height: 60)
                .clipShape(.rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.homeImage.isEmpty ? "None" : settings.homeImage)
                        .subdued().lineLimit(1).truncationMode(.middle)
                    if missing { Text("Not found").font(.caption).foregroundStyle(Palette.red) }
                }
                Spacer(minLength: 0)
                Button("Choose…") { choose() }
                Button("Clear") { settings.homeImage = "" }
                    .disabled(settings.homeImage.isEmpty)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP, .image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.settings.homeImage = store.vaultPath(of: url) ?? (url.path as NSString).abbreviatingWithTildeInPath
    }
}

/// The notifications are planned again when a setting they read changes, from any page of the window.
private struct NotificationReplan: ViewModifier {
    @Environment(VaultStore.self) private var store

    func body(content: Content) -> some View {
        let settings = store.settings
        content
            .onChange(of: settings.meetingAlerts) { replan() }
            .onChange(of: settings.meetingLead) { replan() }
            .onChange(of: settings.taskDigest) { replan() }
            .onChange(of: settings.digestTime) { replan() }
            .onChange(of: settings.notificationRules) { replan() }
    }

    private func replan() {
        Task { await Notifier.shared.plan(store: store) }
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
