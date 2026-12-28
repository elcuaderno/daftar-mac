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

        // About Daftar (`AboutCommands`): one window, not kept across launches,
        // with no item of its own in the Window menu.
        Window(CommandTable.mac("app.about").title(on: .mac), id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .commandsRemoved()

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
            _ = (store.revision, store.loading, store.root, store.settings.dockBadge, store.settings.spotlight, store.settings.notificationRules,
                store.settings.tonight, store.tonight.asked, store.settings.trackers)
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
            // A tonight rule names another note each night, and a tracker or a
            // date is due on another day, with no change of the vault to say
            // so; a minute late, so an alert at four has rung.
            while store.settings.notificationRules.contains(where: \.turnsDaily) {
                try? await Task.sleep(for: .seconds(TonightsRead.turn(after: Date()).timeIntervalSinceNow + 60))
                guard !Task.isCancelled, store.root != nil, !store.loading else { return }
                await plan(store)
            }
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
            store?.focusBook.write()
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
