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
/// makes every card again does not: Ready took 5.4 s before it was lazy.
/// The second drawing gives the page another window model with the same
/// state, so SwiftUI runs every body again, as after a change, and the page
/// shows what it keeps: Ready, with its groups worked out again at each
/// drawing, took 35 ms, over its budget of 25. A CI machine is shared and
/// two to four times slower, so there every budget is [slack] times longer:
/// still far under what a page that makes every card takes.
@MainActor
@Suite(.serialized) struct PageBudgetTests {
    /// How many times longer the budgets are on CI (GitHub sets `CI`).
    static let slack: Double = ProcessInfo.processInfo.environment["CI"] == "true" ? 8 : 1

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
        #expect(open < 3000 * Self.slack, "open: \(open) ms")
        #expect(store.index.notes.count >= 3000)

        let model = WindowModel()
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 1200, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        // Each place the first time, then drawn again with nothing in the vault changed: [first] and
        // [again] are its budgets. A view equal to the one before is not drawn again at all, so the
        // second drawing has another window model, and SwiftUI runs the page's body and its rows' again.
        func show<V: View>(_ name: String, first: Double, again: Double? = 50, _ view: (WindowModel) -> V) {
            let made = Self.milliseconds {
                host.rootView = AnyView(view(model).environment(store))
                host.layoutSubtreeIfNeeded()
            }
            #expect(made < first * Self.slack, "\(name): \(made) ms the first time")
            guard let again else { return }
            // The best of three: a shared machine can stop for a second in any one, and a slow page is slow in each.
            var redrawn = Double.infinity
            for _ in 0..<3 where redrawn >= again * Self.slack {
                redrawn = min(redrawn, Self.milliseconds {
                    host.rootView = AnyView(view(WindowModel()).environment(store))
                    host.layoutSubtreeIfNeeded()
                })
            }
            #expect(redrawn < again * Self.slack, "\(name): \(redrawn) ms again")
        }
        // Today draws the first 50 of Do today's 3,400 rows (2,100 overdue and 1,300 in progress here) until
        // Show all: drawing every row took 740 ms again. A key that moves the selection draws only what changed (12 ms).
        show("Today", first: 1500) { TodayView(model: $0) }  // 340 ms, 35 again
        for _ in 0..<3 {
            let moved = Self.milliseconds {
                _ = TodayKeys(model: model, store: store).perform(.move(1))
                host.layoutSubtreeIfNeeded()
            }
            #expect(moved < 150 * Self.slack, "Today: \(moved) ms for a key")
        }
        show("Upcoming", first: 500) { UpcomingView(model: $0) }  // 30 ms, 1 again
        show("Inbox", first: 600) { InboxView(model: $0) }  // 75 ms, 2 again
        // Ready's groups worked out again at each drawing: 35 ms.
        show("Ready", first: 1500, again: 25) { WorkListView(kind: .ready, model: $0) }  // 75 ms, 7 again
        show("Waiting", first: 500, again: 25) { WorkListView(kind: .waiting, model: $0) }  // 12 ms, 3 again
        show("Board", first: 1500, again: 150) { BoardView(model: $0) }  // 200 ms, 20 again
        show("Epics", first: 500) { EpicsBoardView(model: $0) }  // 12 ms, 1 again
        show("Review", first: 500) { ReviewView(model: $0) }  // 10 ms, 2 again
        show("Updates", first: 500) { UpdatesView(model: $0) }  // 40 ms, 1 again
        show("Sidebar", first: 1500) { model in NavigationSplitView { SidebarView(model: model) } detail: { Text("Detail") } }  // 110 ms, 5 again
        // The settings search at each key (0.6 ms).
        #expect(Self.milliseconds { _ = SettingsPanes.find("text") } < 50 * Self.slack)
    }
}
