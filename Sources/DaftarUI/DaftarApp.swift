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
        // The window's own tabs (`WindowTabs`), where AppKit had its window tabs' commands.
        CommandGroup(after: .windowArrangement) {
            Button("Show Previous Tab") { window?.tabs?.step(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            Button("Show Next Tab") { window?.tabs?.step(1) }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            Button("Move Tab to New Window") {
                if let window { window.tabs?.moveToNewWindow(window) { openWindow(id: "main") } }
            }
            .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            Button("Merge All Windows") { window?.tabs?.mergeAll() }
                .disabled(window == nil || WindowTabs.all.count < 2)
        }
        CommandGroup(after: .pasteboard) {
            Button("Copy Block Link") { window?.copyBlockLink(store: store) }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(window?.showsText != true)
            Divider()
            Button("Find…") { window?.find(.showFindInterface) }
                .keyboardShortcut("f")
                .disabled(window?.showsText != true)
            Button("Search in Vault") { window?.searchRequests += 1 }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(window == nil || store.root == nil)
            Button("Find Next") { window?.find(.nextMatch) }
                .keyboardShortcut("g")
                .disabled(window?.showsText != true)
            Button("Find Previous") { window?.find(.previousMatch) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(window?.showsText != true)
            Button("Replace in Vault…") { window?.vaultReplace = ReplaceTarget(folder: "") }
                .disabled(store.readOnly)
                .keyboardShortcut("h", modifiers: [.command, .shift])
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
                Button("Open Vault…") { chooseVault(store) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            Divider()
            Button("Quick Open…") { window?.openSwitcher() }
                .keyboardShortcut("p")
                .disabled(window == nil)
            Button("Command Palette…") { window?.palette = true }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Quick Capture…") { QuickCaptureController.shared.show() }
        }
        // ⌘P is the file switcher, as in Obsidian; nothing here prints.
        CommandGroup(replacing: .printItem) {}
        CommandGroup(after: .sidebar) {
            Button("Show Inspector") { window?.inspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Show Terminal") { window?.terminal.toggle() }
                .keyboardShortcut("`", modifiers: .control)
            Button("Show Graph") { window?.graph = true }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(window == nil)
            Button("Translate…") { window?.translate(store: store) }
                .keyboardShortcut("t", modifiers: [.command, .control])
                .disabled(window?.showsText != true)
            Button(ReadAloud.shared.isSpeaking ? "Stop Reading Aloud" : "Read Aloud") { window?.readAloud() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!ReadAloud.shared.isSpeaking && window?.showsText != true)
            Button("Apple Intelligence…") { window?.assistant = true }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(window?.showsText != true)
            Divider()
            Button(window?.editing == true ? "Read" : "Edit") { window?.editing.toggle() }
                .keyboardShortcut("e")
                .disabled(window?.showsText != true || store.readOnly)
            Button(window?.isSplit == true ? "Close Split" : "Split Right") { window?.toggleSplit() }
                .keyboardShortcut("\\")
                .disabled(window == nil || window?.showsPage == true)
            Toggle("Show Hidden Files", isOn: Bindable(store.settings).showHidden)
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Divider()
            // On a picture the same keys zoom the picture, as in Preview.
            Button(window?.showsImage == true ? "Zoom In" : "Bigger Text") {
                if let window, window.showsImage { window.zoomImage("in") } else { store.settings.textSize = min(store.settings.textSize + 1, 28) }
            }
            .keyboardShortcut("+")
            Button(window?.showsImage == true ? "Zoom Out" : "Smaller Text") {
                if let window, window.showsImage { window.zoomImage("out") } else { store.settings.textSize = max(store.settings.textSize - 1, 10) }
            }
            .keyboardShortcut("-")
            Button("Actual Size") {
                if let window, window.showsImage { window.zoomImage("actual") } else { store.settings.textSize = 14 }
            }
            .keyboardShortcut("0")
            Button("Zoom to Fit") { window?.zoomImage("fit") }
                .keyboardShortcut("9")
                .disabled(window?.showsImage != true)
        }
        CommandMenu("Go") {
            Button("Back") { window?.goBack() }
                .keyboardShortcut("[")
                .disabled(!(window?.canGoBack ?? false))
            Button("Forward") { window?.goForward() }
                .keyboardShortcut("]")
                .disabled(!(window?.canGoForward ?? false))
            Divider()
            Button("Home") { window?.goHome() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(window == nil || window?.showsHome == true)
            Button("Today") { window?.showsToday = true }
                .keyboardShortcut("1")
            Button("Board") { window?.showsBoard = true }
                .keyboardShortcut("2")
            Button(store.periodic.period.current) { window?.openPeriodicNote(store: store) }
                .keyboardShortcut("3")
                .disabled(window == nil || store.root == nil)
            Button("Previous \(store.periodic.period.noun)") {
                if let window, let path = window.periodicNeighbour(-1, store: store) { window.open(path, store: store) }
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(window?.periodicNeighbour(-1, store: store) == nil)
            Button("Next \(store.periodic.period.noun)") {
                if let window, let path = window.periodicNeighbour(1, store: store) { window.open(path, store: store) }
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(window?.periodicNeighbour(1, store: store) == nil)
            Button("Weekly Review") { window?.openWeeklyReview(store: store) }
                .keyboardShortcut("4")
                .disabled(window == nil || store.root == nil)
            Button("Review Cards") { window?.showsDrill = true }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Job Search") { window?.showsJobs = true }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            Divider()
            Button(store.readOnly ? "Pull" : "Sync Now") { Task { await store.sync() } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!store.isRepository)
            Button("Resolve Sync Conflicts…") { window?.conflicts = true }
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
            store?.viewMemory.write()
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

/// The menu bar: what is on today, without opening a window.
struct MenuBarView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let today = Day.today()
        let meetings = store.calendarDays(from: today, count: 1).first?.meetings ?? []
        let upcoming = meetings.filter { ($0.end ?? .distantFuture) > Date() }
        let groups = store.taskGroups(today: today, days: 0)
        VStack(alignment: .leading, spacing: 10) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                .accessibilityAddTraits(.isHeader)
            if upcoming.isEmpty {
                Text("No more meetings today.").foregroundStyle(.secondary)
            }
            ForEach(upcoming) { MeetingRow(meeting: $0) }
            Divider()
            Text(Self.summary(groups))
                .font(.callout).foregroundStyle(.secondary)
            // What has a deadline first: a missed one, then today's.
            ForEach(groups.overdue.prefix(4)) { task in
                TaskRow(task: task, color: Palette.red) { show(task.path, line: task.task.line) }
            }
            ForEach(groups.today.prefix(8)) { task in
                TaskRow(task: task) { show(task.path, line: task.task.line) }
            }
            Divider()
            Button("Quick Capture…") { QuickCaptureController.shared.show() }
                .buttonStyle(.borderless)
            HStack {
                Button("Open Daftar") { show("today") }
                Spacer()
                SettingsLink { Text("Settings…") }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 360)
        .tint(Palette.accent)
    }

    /// "3 due today · 1 overdue · 12 slipped", the parts that are none left out after the first.
    static func summary(_ groups: VaultStore.TaskGroups) -> String {
        var parts = ["\(groups.today.count) due today"]
        if !groups.overdue.isEmpty { parts.append("\(groups.overdue.count) overdue") }
        if !groups.slipped.isEmpty { parts.append("\(groups.slipped.count) slipped") }
        return parts.joined(separator: " · ")
    }

    private func show(_ path: String, line: Int? = nil) {
        NSApp.activate()
        if NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) == false { openWindow(id: "main") }
        let value = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        if let url = URL(string: "daftar://open?path=" + value + (line.map { "&line=\($0)" } ?? "")) { NSWorkspace.shared.open(url) }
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
            Button("New Note") { window?.fileAction = .newNote(folder: window?.currentFolder ?? "") }
                .keyboardShortcut("n")
                .disabled(window == nil || store.readOnly)
            Button("New Folder…") { window?.fileAction = .newFolder(parent: window?.currentFolder ?? "") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(window == nil || store.readOnly)
            Button("Scratchpad") { window?.openScratchpad(store: store) }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(window == nil || store.root == nil)
            Button("New Tab") {
                let note = store.settings.newTab == .note && window?.showsPage != true ? window?.path : nil
                window?.openTab(note, store: store)
            }
                .keyboardShortcut("t")
                .disabled(window == nil || store.root == nil)
            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Rename…") { if let path = window?.path { window?.fileAction = .rename(path) } }
                .keyboardShortcut("r")
                .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
            Button("Move to…") { if let path = window?.path { window?.fileAction = .move(path) } }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
            Button("Extract Selection to New Note…") {
                NSApp.sendAction(#selector(NoteTextView.extractSelection(_:)), to: nil, from: nil)
            }
            .keyboardShortcut("x", modifiers: [.command, .option])
            .disabled(window?.editing != true || window?.showsPage == true)
            Button("Move to Trash…") { if let path = window?.path { window?.fileAction = .delete(path) } }
                .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
            Button("Show History…") { window?.history = true }
                .keyboardShortcut("y", modifiers: [.command, .option])
                .disabled(window?.showsText != true || !store.isRepository)
            Button("New Task…") { window?.newTask(store: store) }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(window == nil || store.root == nil || store.readOnly)
            Button("Sort Tasks") { window?.sortTasks(store: store) }
                .disabled(window?.showsText != true || store.readOnly)
            Button("Rename Heading…") { window?.renameHeading(store: store) }
                .disabled(window?.showsText != true || store.readOnly)
            Button("Move Section Up") { window?.moveSection(up: true, store: store) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(window?.showsText != true || store.readOnly)
            Button("Move Section Down") { window?.moveSection(up: false, store: store) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(window?.showsText != true || store.readOnly)
            Button("Sort Headings Under This") { window?.sortHeadings(store: store) }
                .disabled(window?.showsText != true || store.readOnly)
            Divider()
            Button("Export as PDF…") { window?.exportPDF(store: store) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(window?.showsText != true)
            Divider()
            Button(window?.path.map { store.bookmarks.contains($0) } == true ? "Remove Bookmark" : "Bookmark") {
                if let path = window?.path { store.toggleBookmark(path) }
            }
            .keyboardShortcut("d")
            .disabled(window?.path == nil || window?.showsPage == true || store.readOnly)
        }
    }
}
