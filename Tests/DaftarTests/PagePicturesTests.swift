import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The work pages drawn off screen, light and dark, on a made-up vault:
/// `DAFTAR_VIEWS_PICTURE=/tmp/x swift test --filter PagePicturesTests`.
@MainActor
@Suite(.serialized, .enabled(if: viewsPicture != nil)) struct PagePicturesTests {
    @Test func pages() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-pictures-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "Tasks"), withIntermediateDirectories: true)
        let today = Day.today()
        let tasks = """
            # Work

            ## Launch
            - [ ] Send the contract to Sara 📅 \(today.adding(days: -2))
            - [ ] Book the train to Madrid 📅 \(today)
            - [/] Write the release notes
            - [ ] Plan the offsite ⏳ \(today.adding(days: -4))
            - [w] Hear back from the bank [waiting:: Arian]
            - [ ] Review the budget 📅 \(today.adding(days: 3))
            - [x] Ship the beta ✅ \(today.adding(days: -1))
            """
        try tasks.write(to: root.appending(path: "Tasks/Work.md"), atomically: true, encoding: .utf8)
        try "## \(today)\n\n- Call the dentist\n- Read the paper on queues\n".write(to: root.appending(path: "Scratchpad.md"), atomically: true, encoding: .utf8)
        // The life pages: trackers, dates and a shopping list (`LifePagesTests` has their rules).
        let weights = (0..<12).map { "- \(today.adding(days: -$0 * 7)): \(80 + $0 % 4).\($0) Kg" }.reversed().joined(separator: "\n")
        let walks = (0..<20).filter { $0 % 3 > 0 }.map { "- \(today.adding(days: -$0)): Walk" }.reversed().joined(separator: "\n")
        try "\(weights)\n\n## Walks\n\n\(walks)\n".write(to: root.appending(path: "Log.md"), atomically: true, encoding: .utf8)
        try "## Papers\n\n- Card [expires:: \(today.adding(days: 20)) Residence card]\n- Old [expires:: \(today.adding(days: -40))]\n- [yearly:: 1990-05-04 Sara's birthday]\n"
            .write(to: root.appending(path: "House.md"), atomically: true, encoding: .utf8)
        try "## Food\n\n- [ ] Bread\n- [ ] نان\n- [x] Milk ✅ \(today.adding(days: -9))\n\n## House\n\n- [ ] Lamp\n"
            .write(to: root.appending(path: "Tasks/Shopping.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appending(path: "Learning/Databases"), withIntermediateDirectories: true)
        try String(repeating: "word ", count: 1500).write(to: root.appending(path: "Learning/Databases/Write-Ahead Log.md"), atomically: true, encoding: .utf8)
        try """
            [tonight]
            folders = ["Learning"]

            [shopping]
            note = "Tasks/Shopping.md"

            [trackers.weight]
            name = "Weight"
            note = "Log.md"
            kind = "number"
            unit = "Kg"
            line = "- {date:YYYY-MM-DD}: {value} Kg"

            [trackers.walk]
            name = "Exercise"
            note = "Log.md"
            heading = "Walks"
            kind = "text"
            options = ["A", "B", "Walk"]
            line = "- {date:YYYY-MM-DD}: {value}"

            """.write(to: root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        await store.tonight.refresh(store)
        let model = WindowModel()
        func column<V: View>(_ view: V) -> some View {
            view.padding(32).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Color(nsColor: .windowBackgroundColor)).environment(store)
        }
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            _ = try await OffScreen.draw(column(TodayPage(model: model)), size: CGSize(width: 900, height: 900), dark: dark, wait: 900, named: "today" + suffix)
            _ = try await OffScreen.draw(column(InboxPage(model: model)), size: CGSize(width: 900, height: 420), dark: dark, wait: 600, named: "inbox" + suffix)
            _ = try await OffScreen.draw(column(UpcomingPage(model: model)), size: CGSize(width: 900, height: 520), dark: dark, wait: 600, named: "upcoming" + suffix)
            _ = try await OffScreen.draw(column(TrackersPage(model: model)), size: CGSize(width: 900, height: 700), dark: dark, wait: 600, named: "trackers" + suffix)
            _ = try await OffScreen.draw(column(DatesAheadPage(model: model)), size: CGSize(width: 900, height: 520), dark: dark, wait: 600, named: "dates" + suffix)
            _ = try await OffScreen.draw(column(ShoppingListPage(model: model)), size: CGSize(width: 900, height: 620), dark: dark, wait: 600, named: "shopping" + suffix)
            model.lateReview = LateReview(store: store, focus: nil)
            _ = try await OffScreen.draw(column(GuidedReviewPage(model: model)), size: CGSize(width: 900, height: 420), dark: dark, wait: 600, named: "late" + suffix)
            model.lateReview?.showWeek(true, store: store)
            _ = try await OffScreen.draw(column(GuidedReviewPage(model: model)), size: CGSize(width: 900, height: 520), dark: dark, wait: 600, named: "week" + suffix)
            let empty = EmptyStates.upcoming()
            _ = try await OffScreen.draw(column(VStack(alignment: .leading, spacing: 24) {
                PageHeaderView(title: "Upcoming", summary: "0 tasks in 7 days")
                EmptyStateView(state: empty) { _ in }
            }), size: CGSize(width: 900, height: 420), dark: dark, wait: 500, named: "empty" + suffix)
        }
    }
}
