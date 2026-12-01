import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// How long the main thread works to show each place, on a made-up vault
/// of 3,000 notes (`SyntheticVault`, about 8,000 tasks), in the debug build
/// the tests run. The budgets are a few times what the pages take on an
/// M4 Pro (in parentheses), so a loaded machine passes and a page that
/// makes every card again, or walks every task at each drawing, does not:
/// Ready took 5.4 s before it was lazy, and 85 ms at each drawing before
/// its groups were kept.
@MainActor
@Suite(.serialized) struct PageBudgetTests {
    /// The milliseconds [work] takes.
    static func milliseconds(_ work: () -> Void) -> Double {
        let start = ContinuousClock.now
        work()
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }

    @Test func eachPlaceShowsWithinItsBudget() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-budget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try SyntheticVault.write(to: root, notes: 3000)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        // The index of every note, the tree, the tags and the full-text search (400 ms).
        let open = Self.milliseconds { store.openSynchronously(root) }
        #expect(open < 3000, "open: \(open) ms")
        #expect(store.index.notes.count >= 3000)

        let model = WindowModel()
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 1200, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        // Each place the first time, and again with nothing changed: [first] and [again] are its budgets.
        func show<V: View>(_ name: String, _ view: V, first: Double, again: Double = 100) {
            let made = Self.milliseconds {
                host.rootView = AnyView(view.environment(store))
                host.layoutSubtreeIfNeeded()
            }
            #expect(made < first, "\(name): \(made) ms the first time")
            let redrawn = Self.milliseconds {
                host.rootView = AnyView(view.environment(store))
                host.layoutSubtreeIfNeeded()
            }
            #expect(redrawn < again, "\(name): \(redrawn) ms again")
        }
        show("Today", TodayView(model: model), first: 1500)  // 160 ms, 0.6 again
        show("Upcoming", UpcomingView(model: model), first: 500)  // 30 ms
        show("Inbox", InboxView(model: model), first: 600)  // 75 ms
        show("Ready", WorkListView(kind: .ready, model: model), first: 1500)  // 75 ms with the work items made (170)
        show("Waiting", WorkListView(kind: .waiting, model: model), first: 500)  // 12 ms
        show("Board", BoardView(model: model), first: 1500)  // 200 ms, 8 again
        show("Epics", EpicsBoardView(model: model), first: 500)  // 12 ms
        show("Review", ReviewView(model: model), first: 500)  // 10 ms
        show("Updates", UpdatesView(model: model), first: 500)  // 40 ms
        show("Sidebar", NavigationSplitView { SidebarView(model: model) } detail: { Text("Detail") }, first: 1500)  // 110 ms
        // The settings search at each key (0.6 ms).
        #expect(Self.milliseconds { _ = SettingsPanes.find("text") } < 50)
    }
}
