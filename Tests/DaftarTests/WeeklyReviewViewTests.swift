import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// Go › Weekly Review on a made-up vault in a temporary folder.
@MainActor
@Suite struct WeeklyReviewViewTests {
    @Test func weeklyReviewOpensThisWeeksNoteOrItsPreview() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Reviews"), withIntermediateDirectories: true)
        try "# Week\n".write(to: root.appending(path: "Reviews/2026-10-31 to 2026-11-06.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        let model = WindowModel()
        model.openWeeklyReview(store: store, today: Day("2026-11-12")!)
        #expect(model.path == "Reviews/2026-10-31 to 2026-11-06.md")
        #expect(model.page == nil)
        // On Saturday, before CI wrote it: the Weekly Review page on the one written today.
        model.openWeeklyReview(store: store, today: Day("2026-11-14")!)
        #expect(model.page == .weeklyReview && model.reviewWeek == Day("2026-11-14")!)
        #expect(model.page?.title == "Weekly Review")
        // Its row in the sidebar is Review's.
        #expect(SidebarPlaces.item(of: .weeklyReview) == .place(.review))
    }

    @Test func aFailedReviewSaysWhy() {
        #expect(WeeklyReviewPage.failure("daftar-cli: Reviews/2026-11-07 to 2026-11-13.md is there already\n") == "Reviews/2026-11-07 to 2026-11-13.md is there already")
        #expect(WeeklyReviewPage.failure("error: unrecognized subcommand 'review'\n").hasPrefix("The weekly review needs daftar-cli 0.8.0 or later"))
    }

    /// The page has the one header: its title, the week and its counts, the
    /// week switch (no week after this one) and Open Note for a written review.
    @Test func thePageHasTheHeaderAndTheWeekSwitch() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-review-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "Reviews"), withIntermediateDirectories: true)
        let today = Day.today()
        let day = WeeklyReview.day(for: today), (from, to) = WeeklyReview.span(writtenOn: day)
        try "# Week\n".write(to: root.appending(path: WeeklyReview.path(writtenOn: day)), atomically: true, encoding: .utf8)
        try "- [x] shipped ✅ \(from)\n- [ ] late 📅 \(to)\n".write(to: root.appending(path: "Work.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        let model = WindowModel()
        model.showWeeklyReview(writtenOn: day)
        let views = try AccessibilityTests()
        let found = try await views.elements(WeeklyReviewPage(model: model).environment(store), size: CGSize(width: 1000, height: 700))
        let words = found.map { $0.name.isEmpty ? $0.value : $0.name }
        #expect(words.contains("Weekly Review"), "\(words)")
        #expect(words.contains { $0.hasSuffix(" · 1 done · 1 overdue") }, "\(words)")
        for button in ["Previous Week", "Next Week", "Open Note"] { #expect(words.contains(button), "\(button): \(words)") }
        _ = try await OffScreen.draw(WeeklyReviewPage(model: model).environment(store), size: CGSize(width: 1000, height: 360), named: "weekly-review")
        _ = try await OffScreen.draw(WeeklyReviewPage(model: model).environment(store), size: CGSize(width: 1000, height: 360), dark: true, named: "weekly-review-dark")
    }

    /// ⌘S saves the review only from the tab in front: a tab behind keeps
    /// its page in the window, and a hidden button's key still runs.
    @Test func saveIsOffInATabBehind() {
        let tabs = WindowTabs()
        let review = tabs.tabs[0]
        review.showWeeklyReview(writtenOn: WeeklyReview.day(for: .today()))
        #expect(!WeeklyReviewPage.savesOff(previewed: true, saving: false, readOnly: false, shown: review.isShown))
        tabs.add()
        #expect(!review.isShown)
        #expect(WeeklyReviewPage.savesOff(previewed: true, saving: false, readOnly: false, shown: review.isShown))
        tabs.select(review)
        #expect(!WeeklyReviewPage.savesOff(previewed: true, saving: false, readOnly: false, shown: review.isShown))
        #expect(WeeklyReviewPage.savesOff(previewed: false, saving: false, readOnly: false, shown: true))
        #expect(WeeklyReviewPage.savesOff(previewed: true, saving: true, readOnly: false, shown: true))
        #expect(WeeklyReviewPage.savesOff(previewed: true, saving: false, readOnly: true, shown: true))
    }
}
