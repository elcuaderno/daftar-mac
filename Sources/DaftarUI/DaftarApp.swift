import AppKit
import DaftarCore
import SwiftUI

public struct DaftarApp: App {
    public init() {}

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ViewState private var store = VaultStore()

    public var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 440)
                .onAppear {
                    delegate.store = store
                    QuickCaptureController.shared.store = store
                    VaultFollower.shared.follow(store)
                    MeaningService.shared.follow(store)
                }
                // The settings file can change under the app: follow it.
                .onChange(of: store.settings.syncInterval) { store.scheduleAutoSync() }
                .onChange(of: store.settings.hiddenNames) { store.refreshHidden() }
                .onChange(of: store.settings.showHidden) { store.refreshHidden() }
                .onChange(of: store.settings.vaultPath) { _, path in
                    if let path, path != store.root?.path { store.open(URL(filePath: path)) }
                }
        }
        .windowToolbarStyle(.unified)
        .handlesExternalEvents(matching: ["*"])
        .commands { AppCommands(store: store) }

        Settings {
            SettingsView().environment(store)
        }

        MenuBarExtra {
            MenuBarView().environment(store)
        } label: {
            // The menu bar's icon is there with no window open: quick capture
            // gets the store from it too.
            Group {
                if let icon = Resources.menuBarIcon {
                    Image(nsImage: icon)
                } else {
                    Image(systemName: "book.closed")
                }
            }
            .accessibilityLabel("Daftar")
            .onAppear {
                QuickCaptureController.shared.store = store
                VaultFollower.shared.follow(store)
                MeaningService.shared.follow(store)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menus. They read the focused window and the vault here, not in the
/// app's `body`: read there, every note opened, every Read or Edit and every
/// file that changed made SwiftUI work out the app's scenes again and give
/// each open window its root view again -- about 65 ms for each tab at each
/// new tab, and the same at each of those changes.
struct AppCommands: Commands {
    var store: VaultStore
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.window) private var focusedWindow
    /// The window the menu commands act on: the focused one, or else the one
    /// last in front. SwiftUI's focused value is empty while no Daftar window
    /// holds the focus -- after a sheet closes, or with a panel in front --
    /// and every command, ⌘P among them, would turn grey with nothing to do.
    private var window: WindowModel? { focusedWindow ?? ActiveWindow.shared.model }

    var body: some Commands {
        FileCommands(window: window, store: store)
        EditorModeCommands(window: window, store: store)
        ProblemsCommands(window: window, store: store)
        FormatCommands(window: window, store: store)
        HelpCommands(window: window)
        // The window's own tabs (`WindowTabs`), where AppKit had its window tabs' commands.
        CommandGroup(after: .windowArrangement) {
            Button("Show Previous Tab", systemImage: "arrow.left.square") { window?.tabs?.step(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            Button("Show Next Tab", systemImage: "arrow.right.square") { window?.tabs?.step(1) }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            Button("Move Tab to New Window", systemImage: "macwindow.badge.plus") {
                if let window { window.tabs?.moveToNewWindow(window) { openWindow(id: "main") } }
            }
            .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            Button("Merge All Windows", systemImage: "rectangle.stack") { window?.tabs?.mergeAll() }
                .disabled(window == nil || WindowTabs.all.count < 2)
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Block Link", systemImage: "link") { window?.copyBlockLink(store: store) }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(window?.showsText != true)
            Divider()
            Button("Find…", systemImage: "doc.text.magnifyingglass") { window?.find(.showFindInterface) }
                .keyboardShortcut("f")
                .disabled(window?.showsText != true && window?.showsBoard != true)
            Button("Search in Vault", systemImage: "magnifyingglass") { window?.searchRequests += 1 }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(window == nil || store.root == nil)
            Button("Find Next", systemImage: "chevron.down") { window?.find(.nextMatch) }
                .keyboardShortcut("g")
                .disabled(window?.showsText != true)
            Button("Find Previous", systemImage: "chevron.up") { window?.find(.previousMatch) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(window?.showsText != true)
            // ⌥⌘F, the key of Find and Replace in Xcode: ⇧⌘H is Highlight in the editor, which took the key first.
            Button("Replace in Vault…", systemImage: "text.magnifyingglass") { window?.vaultReplace = ReplaceTarget(folder: "") }
                .disabled(store.readOnly)
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(window == nil || store.root == nil)
        }
        CommandGroup(after: .newItem) {
            // The vaults this Mac knows, the one in use marked, a missing one off, then Open Vault….
            Menu("Switch Vault") {
                ForEach(store.listedVaults) { vault in
                    Toggle(vault.missing ? "\(vault.name) (missing)" : vault.name, isOn: Binding { vault.inUse } set: { _ in
                        store.open(URL(filePath: vault.path))
                    })
                    .disabled(vault.missing || vault.inUse)
                }
                Divider()
                Button("Open Vault…", systemImage: "folder") { chooseVault(store) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            Divider()
            Button("Quick Open…", systemImage: "magnifyingglass") { window?.openSwitcher() }
                .keyboardShortcut("p")
                .disabled(window == nil)
            Button("Command Palette…", systemImage: "command") { window?.palette = true }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Quick Capture…", systemImage: "tray.and.arrow.down") { QuickCaptureController.shared.show() }
        }
        // ⌘P is the file switcher, as in Obsidian; nothing here prints.
        CommandGroup(replacing: .printItem) {}
        CommandGroup(after: .sidebar) {
            Button(window?.inspector == true ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right") { window?.inspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(window == nil || window?.showsPage == true)
            Button(window?.terminal == true ? "Hide Terminal" : "Show Terminal", systemImage: "apple.terminal") { window?.terminal.toggle() }
                .keyboardShortcut("`", modifiers: .control)
                .disabled(window == nil)
            Button("Show Graph", systemImage: "point.3.connected.trianglepath.dotted") { window?.graph = true }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(window == nil)
            Button("Translate…", systemImage: "translate") { window?.translate(store: store) }
                .keyboardShortcut("t", modifiers: [.command, .control])
                .disabled(window?.showsText != true)
            Button(ReadAloud.shared.isSpeaking ? "Stop Reading Aloud" : "Read Aloud", systemImage: "speaker.wave.2") { window?.readAloud() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!ReadAloud.shared.isSpeaking && window?.showsText != true)
            Button("Apple Intelligence…", systemImage: "apple.intelligence") { window?.assistant = true }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(window?.showsText != true)
            Divider()
            Button(window?.editing == true ? "Read" : "Edit", systemImage: window?.editing == true ? "book" : "square.and.pencil") { window?.editing.toggle() }
                .keyboardShortcut("e")
                .disabled(window?.showsText != true || store.readOnly)
            Button(window?.isSplit == true ? "Close Split" : "Split Right", systemImage: "rectangle.split.2x1") { window?.toggleSplit() }
                .keyboardShortcut("\\")
                .disabled(window == nil || window?.showsPage == true)
            Button("Focus Other Pane", systemImage: "arrow.left.arrow.right") { window?.focusOtherPane() }
                .disabled(window?.isSplit != true || window?.showsPage == true)
            Toggle("Show Hidden Files", systemImage: "eye", isOn: Bindable(store.settings).showHidden)
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Divider()
            // On a picture the same keys zoom the picture, as in Preview.
            Button(window?.showsImage == true ? "Zoom In" : "Bigger Text", systemImage: "textformat.size.larger") {
                if let window, window.showsImage { window.zoomImage("in") } else { store.settings.textSize = min(store.settings.textSize + 1, 28) }
            }
            .keyboardShortcut("+")
            Button(window?.showsImage == true ? "Zoom Out" : "Smaller Text", systemImage: "textformat.size.smaller") {
                if let window, window.showsImage { window.zoomImage("out") } else { store.settings.textSize = max(store.settings.textSize - 1, 10) }
            }
            .keyboardShortcut("-")
            Button("Actual Size", systemImage: "1.magnifyingglass") {
                if let window, window.showsImage { window.zoomImage("actual") } else { store.settings.textSize = 14 }
            }
            .keyboardShortcut("0")
            Button("Zoom to Fit", systemImage: "arrow.up.left.and.arrow.down.right") { window?.zoomImage("fit") }
                .keyboardShortcut("9")
                .disabled(window?.showsImage != true)
        }
        CommandMenu("Go") {
            Button("Back", systemImage: "chevron.left") { window?.goBack() }
                .keyboardShortcut("[")
                .disabled(!(window?.canGoBack ?? false))
            Button("Forward", systemImage: "chevron.right") { window?.goForward() }
                .keyboardShortcut("]")
                .disabled(!(window?.canGoForward ?? false))
            Divider()
            Button("Home", systemImage: "house") { window?.goHome() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(window == nil || window?.showsHome == true)
            Button("Today", systemImage: "sun.max") { window?.showsToday = true }
                .keyboardShortcut("1")
            Button("Board", systemImage: "rectangle.split.3x1") { window?.showsBoard = true }
                .keyboardShortcut("2")
            Button(store.periodic.period.current, systemImage: "calendar") { window?.openPeriodicNote(store: store) }
                .keyboardShortcut("3")
                .disabled(window == nil || store.root == nil)
            Button("Previous \(store.periodic.period.noun)", systemImage: "arrow.left") {
                if let window, let path = window.periodicNeighbour(-1, store: store) { window.open(path, store: store) }
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(window?.periodicNeighbour(-1, store: store) == nil)
            Button("Next \(store.periodic.period.noun)", systemImage: "arrow.right") {
                if let window, let path = window.periodicNeighbour(1, store: store) { window.open(path, store: store) }
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(window?.periodicNeighbour(1, store: store) == nil)
            Button("Weekly Review", systemImage: "calendar.badge.checkmark") { window?.openWeeklyReview(store: store) }
                .keyboardShortcut("4")
                .disabled(window == nil || store.root == nil)
            Button("Review Cards", systemImage: "rectangle.on.rectangle.angled") { window?.showsDrill = true }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Job Search", systemImage: "briefcase") { window?.showsJobs = true }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            Button("Random Note", systemImage: "dice") { window?.openRandomNote(store: store) }
                .disabled(window == nil || store.root == nil)
            Divider()
            Button(store.readOnly ? "Pull" : "Sync Now", systemImage: "arrow.triangle.2.circlepath") { Task { await store.sync() } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!store.isRepository)
            Button("Resolve Sync Conflicts…", systemImage: "exclamationmark.triangle") { window?.conflicts = true }
                .disabled(!store.rebasing || window == nil)
        }
    }
}

/// What follows the vault for the whole app: the Dock badge, the planned
/// alerts and Spotlight. It belongs to the app, not to a window: started
/// from the menu bar icon, which is there from launch, it runs once for each
/// change however many windows are open, and with none open too -- a pull
/// that brings a moved meeting plans its alert again while every window is
/// closed.
@MainActor
final class VaultFollower {
    static let shared = VaultFollower()

    private weak var store: VaultStore?
    private var pending: Task<Void, Never>?
    private var badgeShown: Bool?
    /// How long after a change the badge and the alerts follow: changes come in runs.
    var delay: Duration = .seconds(2)
    /// The three things that follow, which a test replaces.
    var badge: (String?) -> Void = { NSApp?.dockTile.badgeLabel = $0 }
    var plan: (VaultStore) async -> Void = { await Notifier.shared.plan(store: $0) }
    var spotlight: (VaultStore) -> Void = { Spotlight.shared.follow($0) }

    /// Follows [store] from now on; asked again for the same store, it does nothing.
    func follow(_ store: VaultStore) {
        guard self.store !== store else { return }
        self.store = store
        observe()
        changed()
    }

    /// Hears the next change of what the three depend on, then listens again.
    private func observe() {
        guard let store else { return }
        withObservationTracking {
            _ = (store.revision, store.loading, store.root, store.settings.dockBadge, store.settings.spotlight, store.settings.notificationRules)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observe()
                self?.changed()
            }
        }
    }

    private func changed() {
        guard let store else { return }
        spotlight(store)
        // The badge's own switch shows at once; the vault's changes after a moment.
        if badgeShown != store.settings.dockBadge {
            badgeShown = store.settings.dockBadge
            updateBadge(store)
        }
        pending?.cancel()
        pending = Task { [delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, store.root != nil, !store.loading else { return }
            updateBadge(store)
            await plan(store)
        }
    }

    private func updateBadge(_ store: VaultStore) {
        guard store.settings.dockBadge, store.root != nil else { return badge(nil) }
        let groups = store.taskGroups(days: 0)
        let count = groups.today.count + groups.overdue.count
        badge(count > 0 ? String(count) : nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The vault, whose editors are saved before the app quits.
    weak var store: VaultStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppSettings.shared.applyPalette()
            AppSettings.shared.applyAppearance()
            AppSettings.shared.applyMenuBar()
            FullScreenEscape.install()
            // The tabs are Daftar's own (`WindowTabs`): AppKit's would make a new window a tab too.
            NSWindow.allowsAutomaticWindowTabbing = false
            TabClose.install()
            Notifier.shared.start()
            QuickCaptureController.shared.start()
            FormatKeys.install()
            DaftarServices.shared.start()
            PerfScript.runIfAsked { [weak self] in self?.store }
        }
    }

    /// The alerts and the menu bar stay when the last window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The editors save only a moment after the typing stops, and SwiftUI
    /// does not close their views on Quit: save them all first. Neovim gets
    /// a few seconds, so a stuck one cannot keep the app from quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            store?.places.write()
            store?.todayFolds.write()
            // The tabs of the window in front, for the next launch.
            store?.keepTabs(quitting: true)
            store?.treeBook.write()
            guard let store, !store.flushers.isEmpty || store.checks.formatting else { return .terminateNow }
            answered = false
            Task { @MainActor in
                await store.flushEditors()
                // Format on save, for the notes still in an editor.
                await store.checks.formatOpenNotes()
                self.answer(sender)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                self.answer(sender)
            }
            return .terminateLater
        }
    }

    /// No `daftar-cli` outlives the app: an index build, an audit or a
    /// review still running is ended, after format on save had its turn.
    func applicationWillTerminate(_ notification: Notification) {
        DaftarCLI.endAll()
        MainActor.assumeIsolated { NeovimKeeper.endAll() }
    }

    private var answered = false

    @MainActor private func answer(_ sender: NSApplication) {
        guard !answered else { return }
        answered = true
        sender.reply(toApplicationShouldTerminate: true)
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            VaultSettingsTab().tabItem { Label("Vault", systemImage: "books.vertical") }
            NotificationSettings().tabItem { Label("Notifications", systemImage: "bell.badge") }
            EditorSettings().tabItem { Label("Editor", systemImage: "character.cursor.ibeam") }
            GitSettings().tabItem { Label("Git", systemImage: "arrow.triangle.2.circlepath") }
            TerminalSettings().tabItem { Label("Terminal", systemImage: "apple.terminal") }
            CaptureSettings().tabItem { Label("Capture", systemImage: "square.and.pencil") }
            HomeSettings().tabItem { Label("Home", systemImage: "photo") }
        }
        .frame(width: 520)
        .tint(Palette.accent)
        .safeAreaInset(edge: .bottom) { SettingsProblem() }
    }

    /// The Neovim config beside Daftar's own settings file, as the file names it.
    static func daftarInit(_ settings: AppSettings) -> String {
        settings.url.deletingLastPathComponent().appending(path: "init.lua").path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// Why a change in this window was not kept in the settings file, when it was not.
private struct SettingsProblem: View {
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

private struct GeneralSettings: View {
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

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(AppSettings.Appearance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fromVault("appearance.theme", settings)
            Picker("Dark palette", selection: $settings.darkPalette) {
                ForEach(AppSettings.DarkPalette.allCases) { Text($0.title).tag($0) }
            }
            .fromVault("appearance.dark_palette", settings)
            Stepper("Text size: \(settings.textSize) pt", value: $settings.textSize, in: 10...28)
                .fromVault("appearance.text_size", settings)
            Picker("Font", selection: $settings.font) {
                ForEach(Self.textFonts(current: settings.font), id: \.self) { Text($0).tag($0) }
            }
            .fromVault("appearance.font", settings)
            Picker("Code font", selection: $settings.codeFont) {
                ForEach(Self.codeFonts(current: settings.codeFont), id: \.self) { Text($0).tag($0) }
            }
            .fromVault("appearance.code_font", settings)
            Picker("Notes open folded", selection: $settings.foldSections) {
                Text("As the vault says").tag(AppSettings.FoldSections.vault)
                Text("Always").tag(AppSettings.FoldSections.always)
                Text("Never").tag(AppSettings.FoldSections.never)
            }
            .help("A note opens with its sections folded, each heading saying what is under it. A note whose sections you fold or open yourself stays as you left it. The vault says so with reader.folded in its .daftar.toml.")
            .fromVault("appearance.fold_sections", settings)
            Toggle("Preview a link under the pointer", isOn: $settings.linkPreview)
                .help("Resting the pointer on a link to a note shows the note's title and its first lines in a small card.")
                .fromVault("appearance.link_preview", settings)
            Toggle("Section bar in the reader", isOn: $settings.sectionBar)
                .help("The heading path of the place being read, at the top of the note. A click on a heading goes to it.")
                .fromVault("appearance.section_bar", settings)
            Toggle("Load pictures from the web", isOn: $settings.remoteImages)
                .help("Off, a picture from another site is a placeholder until you click it, so opening a note tells no site.")
                .fromVault("appearance.remote_images", settings)
            Toggle("Persian calendar", isOn: $settings.persianCalendar)
                .help("The Solar Hijri date on the home page and Today, and the Jalali month in the day picker.")
                .fromVault("appearance.persian_calendar", settings)
            Picker("Holidays and feasts", selection: Binding { settings.place?.key ?? "" } set: { settings.calendarPlace = $0 }) {
                Text("None").tag("")
                ForEach(CalendarEvents.Place.allCases, id: \.self) { Text($0.name).tag($0.key) }
            }
            .help("Shown on Today, the home page and the day picker, each opening its note when the vault has one by that name.")
            .fromVault("calendar.place", settings)
            Toggle("Count today's tasks on the Dock icon", isOn: $settings.dockBadge)
                .fromVault("appearance.dock_badge", settings)
            Toggle("Show notes in Spotlight", isOn: $settings.spotlight)
                .help("The index is on this Mac only. Excluded files are left out.")
                .fromVault("appearance.spotlight", settings)
            Toggle("Hide the menu bar", isOn: $settings.hideMenuBar)
                .help("The menu bar comes back when the pointer reaches the top of the screen.")
                .fromVault("appearance.hide_menu_bar", settings)
            Toggle("Open the last tabs at launch", isOn: $settings.restoreTabs)
                .help("The tabs the window had when Daftar was quit, each note where you were reading. Off starts on the home page.")
                .fromVault("window.restore_tabs", settings)
            Section {
                HiddenNamesField(settings: settings)
                    .fromVault("files.hidden", settings)
                Toggle("Show hidden files", isOn: $settings.showHidden)
                    .fromVault("files.show_hidden", settings)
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
            } footer: {
                Text("“By meaning” under the search and “Related notes” in the inspector, with daftar-cli's model on this Mac. The model (531 MB) is downloaded once, when you ask.")
            }
            Section {
                Toggle("Send reading and writing time to WakaTime", isOn: $settings.wakatime)
            } footer: {
                Text(WakaTime.cli(settings.wakatimeCLI) == nil
                    ? "wakatime-cli is not installed: brew install wakatime-cli. The key is read from ~/.wakatime.cfg."
                    : "Uses wakatime-cli and the key in ~/.wakatime.cfg. The note's path and the vault's name leave this Mac.")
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
            Section {
                LabeledContent("Settings file") {
                    HStack {
                        Text(settings.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .foregroundStyle(.secondary).font(.callout.monospaced())
                        Button("Show in Finder") { settings.revealFile() }
                    }
                }
            } footer: {
                Text("Every setting is in this file. Edit it in any editor; the app follows the change at once.")
            }
        }
        .formStyle(.grouped)
    }
}

/// `files.hidden` as names with commas between them, written when the field
/// is submitted or left, so a comma being typed is not taken away.
private struct HiddenNamesField: View {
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

private struct NotificationSettings: View {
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
            } footer: {
                Text("Meetings come from the week notes in Calendar/, which Daftar on the phone writes.")
            }
            Section {
                Toggle("Morning digest of the tasks due", isOn: $settings.taskDigest)
                    .fromVault("notifications.digest", settings)
                DatePicker("At", selection: digestTime, displayedComponents: .hourAndMinute)
                    .disabled(!settings.taskDigest)
                    .fromVault("notifications.digest_time", settings)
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

private struct GitSettings: View {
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

private struct EditorSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        let found = NeovimClient.locate(settings.nvimPath)
        Form {
            Section {
                Toggle("Hide the marks away from the cursor (live preview)", isOn: $settings.livePreview)
                    .fromVault("editor.live_preview", settings)
                Toggle("Show the format bar over a selection", isOn: $settings.formatBar)
                    .fromVault("editor.format_bar", settings)
                Toggle("Show a list of what to insert after a /", isOn: $settings.slashMenu)
                    .help("A / typed at the start of a word shows a list (a heading, a task, a callout, a table), filtered as you type. Off, a / is only a /.")
                    .fromVault("editor.slash_menu", settings)
                Toggle("Show the front matter as properties", isOn: $settings.propertiesForm)
                    .fromVault("editor.properties_form", settings)
                Toggle("Keep the cursor's line in the middle (typewriter)", isOn: $settings.typewriter)
                    .fromVault("editor.typewriter", settings)
                Toggle("Dim all but the cursor's paragraph (focus)", isOn: $settings.focusMode)
                    .help("Every paragraph but the cursor's is drawn at 45%. Also View › Focus Mode.")
                    .fromVault("editor.focus", settings)
                Toggle("Check spelling as you type", isOn: $settings.spellCheck)
                    .fromVault("editor.spell_check", settings)
                Toggle("Format the note when you leave the editor", isOn: $settings.formatOnSave)
                    .help("daftar-cli fmt, with the vault's .prettierrc: never while you type")
                    .fromVault("editor.format_on_save", settings)
                Toggle("Edit with Neovim", isOn: $settings.vimMode)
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
            } footer: {
                Text("Your Neovim owns the buffer and writes the file; the editor shows it, with its colours, images and right-to-left text. Your config sees g:daftar = 1. ⌘ shortcuts stay with the app.")
            }
            Section {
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
            } header: {
                Text("Neovim")
            } footer: {
                Text("As in Neovide. An Option key that is Meta sends <M-x> to Neovim and no longer types å or €. Reduce Motion stops the slide and the effects.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct TerminalSettings: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                TextField("Shell", text: $settings.shell, prompt: Text(ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"))
                Stepper("Font size: \(settings.terminalFontSize) pt", value: $settings.terminalFontSize, in: 9...24)
                    .fromVault("terminal.font_size", settings)
            } footer: {
                Text("The terminal opens in the vault's folder with ⌃`. A change here applies to the next terminal.")
            }
        }
        .formStyle(.grouped)
    }
}

/// The menu bar: what is on today, without opening a window. The lists
/// share ten rows (`TaskLists.menu`) and each says what it left out.
struct MenuBarView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let today = Day.today()
        let meetings = store.calendarDays(from: today, count: 1).first?.meetings ?? []
        let upcoming = meetings.filter { ($0.end ?? .distantFuture) > Date() }
        // A week ahead, as the Today page asks: the same grouping, kept once, and what is next when nothing is due.
        let groups = store.taskGroups(today: today)
        let slices = TaskLists.menu(groups)
        VStack(alignment: .leading, spacing: 12) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                .accessibilityAddTraits(.isHeader)
            if upcoming.isEmpty {
                Label("No more meetings today", systemImage: "calendar")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(upcoming) { MeetingRow(meeting: $0, compact: true) }
                }
            }
            Divider()
            // A tick here has no window's notice: its Undo is this line.
            MenuBarUndo()
            if slices.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nothing due today").fontWeight(.semibold)
                        Text(TodayLayout.next(groups, today: today)).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(slices) { slice in
                VStack(alignment: .leading, spacing: 6) {
                    sliceHeader(slice)
                    ForEach(slice.tasks) { task in
                        TaskRow(task: task, color: Self.color(slice.kind)) { show(task.path, line: task.task.line) }
                            .contextMenu { TaskRowMenu(task: task, model: nil) }
                    }
                    if slice.hidden > 0 {
                        Button { show("today") } label: {
                            Text("and \(slice.hidden) more in Today").font(.caption)
                        }
                        .buttonStyle(.link)
                        .padding(.leading, 26)
                        .accessibilityLabel("\(slice.hidden) more \(slice.title.lowercased()) in Today")
                    }
                }
            }
            if !groups.slipped.isEmpty {
                Button { show("today") } label: {
                    Label(Spoken.count(groups.slipped.count, "slipped task"), systemImage: "hourglass").font(.caption)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Scheduled for a day that has passed, with no due date")
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 360)
        .tint(Palette.accent)
    }

    private func sliceHeader(_ slice: TaskLists.MenuSlice) -> some View {
        let color = Self.color(slice.kind)
        return HStack(spacing: 6) {
            Text(slice.title).font(.caption.weight(.bold)).foregroundStyle(color)
            Text("\(slice.total)")
                .font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(color)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(color.opacity(0.14), in: Capsule())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(slice.title), \(Spoken.count(slice.total, "task"))")
        .accessibilityAddTraits(.isHeader)
    }

    /// Quick Capture, Open Daftar and Settings as labelled icons; Quit in the menu at the end.
    private var footer: some View {
        let shortcut = QuickCaptureController.shared.shortcut
        return HStack(spacing: 4) {
            Button { QuickCaptureController.shared.show() } label: {
                FooterLabel(title: "Capture", symbol: "square.and.pencil")
            }
            .help(shortcut.isEmpty ? "Quick Capture" : "Quick Capture (\(shortcut))")
            .accessibilityLabel("Quick Capture")
            Button { show("today") } label: { FooterLabel(title: "Open", symbol: "macwindow") }
                .help("Open Daftar on Today")
                .accessibilityLabel("Open Daftar")
            SettingsLink { FooterLabel(title: "Settings", symbol: "gearshape") }
                .help("Daftar's settings")
                .accessibilityLabel("Settings")
            Spacer(minLength: 0)
            Menu {
                Button("Quit Daftar") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
        .buttonStyle(.plain)
    }

    /// The colour of each list, as on the Today page.
    static func color(_ kind: TaskLists.MenuSlice.Kind) -> Color {
        switch kind {
        case .inProgress: Palette.purple
        case .overdue: Palette.red
        case .today: Palette.accent
        }
    }

    private func show(_ path: String, line: Int? = nil) {
        NSApp.activate()
        if NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) == false { openWindow(id: "main") }
        let value = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        if let url = URL(string: "daftar://open?path=" + value + (line.map { "&line=\($0)" } ?? "")) { NSWorkspace.shared.open(url) }
    }
}

/// A button of the popover's footer: an icon over a short word.
private struct FooterLabel: View {
    var title: String
    var symbol: String
    @ViewState private var hovered = false

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 15)).frame(height: 18)
            Text(title).font(.caption2)
        }
        .foregroundStyle(hovered ? Palette.accent : .secondary)
        .frame(width: 64, height: 42)
        .background(.quaternary.opacity(hovered ? 0.8 : 0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

/// File › New Note (⌘N) and the commands on the open note. ⌘N makes a
/// note, as in Obsidian, so New Window moves to ⌥⌘N.
struct FileCommands: Commands {
    var window: WindowModel?
    var store: VaultStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Note", systemImage: "square.and.pencil") { window?.fileAction = .newNote(folder: window?.currentFolder ?? "") }
                .keyboardShortcut("n")
                .disabled(window == nil || store.readOnly)
            Button("New Folder…", systemImage: "folder.badge.plus") { window?.fileAction = .newFolder(parent: window?.currentFolder ?? "") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(window == nil || store.readOnly)
            Button("Scratchpad", systemImage: "note.text") { window?.openScratchpad(store: store) }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(window == nil || store.root == nil)
            Button("New Tab", systemImage: "plus.rectangle.on.rectangle") {
                let note = store.settings.newTab == .note && window?.showsPage != true ? window?.path : nil
                window?.openTab(note, store: store)
            }
                .keyboardShortcut("t")
                .disabled(window == nil || store.root == nil)
            Button("Reopen Closed Tab", systemImage: "arrow.uturn.backward.square") { window?.tabs?.reopenClosed(store: store) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(window?.tabs?.canReopen != true)
            Button("New Window", systemImage: "macwindow.badge.plus") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Rename…", systemImage: "character.cursor.ibeam") { if let path = window?.path { window?.fileAction = .rename(path) } }
                .keyboardShortcut("r")
                .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
            Button("Move to…", systemImage: "folder.badge.gearshape") { if let path = window?.path { window?.fileAction = .move(path) } }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
            Button("Extract Selection to New Note…", systemImage: "rectangle.portrait.and.arrow.right") {
                NSApp.sendAction(#selector(NoteTextView.extractSelection(_:)), to: nil, from: nil)
            }
            .keyboardShortcut("x", modifiers: [.command, .option])
            .disabled(window?.editing != true || window?.showsPage == true)
            Button("Move to Trash…", systemImage: "trash") { if let path = window?.path { window?.fileAction = .delete(path) } }
                .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
            Button("Show History…", systemImage: "clock.arrow.circlepath") { window?.history = true }
                .keyboardShortcut("y", modifiers: [.command, .option])
                .disabled(window?.showsText != true || !store.isRepository)
            Button("New Task…", systemImage: "checklist") { window?.newTask(store: store) }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(window == nil || store.root == nil || store.readOnly)
            Button("Sort Tasks", systemImage: "arrow.up.arrow.down") { window?.sortTasks(store: store) }
                .disabled(window?.showsText != true || store.readOnly)
            Button("Rename Heading…", systemImage: "number.square") { window?.renameHeading(store: store) }
                .disabled(window?.showsText != true || store.readOnly)
            Button("Move Section Up", systemImage: "arrow.up.to.line") { window?.moveSection(up: true, store: store) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(window?.showsText != true || store.readOnly)
            Button("Move Section Down", systemImage: "arrow.down.to.line") { window?.moveSection(up: false, store: store) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(window?.showsText != true || store.readOnly)
            Button("Sort Headings Under This", systemImage: "textformat.abc") { window?.sortHeadings(store: store) }
                .disabled(window?.showsText != true || store.readOnly)
            Button("Set Icon…", systemImage: "face.smiling") { if let path = window?.path { window?.iconTarget = IconTarget(path: path, folder: false) } }
                .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
            Divider()
            Button("Copy Link", systemImage: "link") { window?.copyLink() }
                .disabled(window?.path == nil || window?.showsPage == true)
            Button("Show in Finder", systemImage: "folder") { window?.showInFinder(store: store) }
                .disabled(window?.path == nil || window?.showsPage == true)
            Button("Open in Obsidian", systemImage: "arrow.up.forward.app") { if let path = window?.path { openInObsidian(path, store: store) } }
                .disabled(window?.path == nil || window?.showsPage == true)
            Button("Export as PDF…", systemImage: "doc.richtext") { window?.exportPDF(store: store) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(window?.showsText != true)
            Divider()
            Button(window?.path.map { store.bookmarks.contains($0) } == true ? "Remove Bookmark" : "Bookmark", systemImage: "star") {
                if let path = window?.path { store.toggleBookmark(path) }
            }
            .keyboardShortcut("d")
            .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
        }
    }
}
