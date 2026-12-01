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
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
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
            let empty = EmptyStates.upcoming()
            _ = try await OffScreen.draw(column(VStack(alignment: .leading, spacing: 24) {
                PageHeaderView(title: "Upcoming", summary: "0 tasks in 7 days")
                EmptyStateView(state: empty) { _ in }
            }), size: CGSize(width: 900, height: 420), dark: dark, wait: 500, named: "empty" + suffix)
        }
    }
}
