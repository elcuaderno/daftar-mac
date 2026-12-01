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
        // One group: a builder on the runner's Swift takes ten items at most.
        Group {
            FileCommands(window: window, store: store)
            EditorModeCommands(window: window, store: store)
            ProblemsCommands(window: window, store: store)
            FormatCommands(window: window, store: store)
            HelpCommands(window: window)
        }
        // The window's own tabs (`WindowTabs`), where AppKit had its window tabs' commands.
        CommandGroup(after: .windowArrangement) {
            Button("Show Previous Tab", systemImage: "arrow.left.square") { window?.tabs?.step(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            Button("Show Next Tab", systemImage: "arrow.right.square") { window?.tabs?.step(1) }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled((window?.tabs?.tabs.count ?? 1) < 2)
            // The tab bar's context menu has it too; here a keyboard and VoiceOver reach it.
            Button("Close Other Tabs", systemImage: "xmark.square") {
                if let window { window.tabs?.closeOthers(than: window) }
            }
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
            // The reader's `f` and `F`: no key here, or the letters could not be typed.
            Button("Link Hints", systemImage: "character.textbox") { window?.linkHints(newTab: false) }
                .disabled(window?.showsText != true || window?.editing == true)
            Button("Link Hints for a New Tab", systemImage: "plus.rectangle.on.rectangle") { window?.linkHints(newTab: true) }
                .disabled(window?.showsText != true || window?.editing == true)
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
            Button("Ready", systemImage: "checkmark.circle") { window?.showsReady = true }
                .keyboardShortcut("5")
            Button("Waiting", systemImage: "person.crop.circle.badge.clock") { window?.showsWaiting = true }
                .keyboardShortcut("6")
            Button("Epics", systemImage: "flag") { window?.showsEpics = true }
                .keyboardShortcut("e", modifiers: [.command, .shift])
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
                .keyboardShortcut("e", modifiers: [.command, .option, .shift])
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
