import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The guided review, the trackers, Dates Ahead and the shopping list as the
/// app writes them: through the store, with Undo, on a made-up vault in a
/// temporary folder. The rules themselves are tested in the core.
@MainActor
@Suite(.serialized) struct LifePagesTests {
    let today = Day.today()

    /// A vault with [files], and [config] in its `.daftar.toml`.
    private func vault(_ files: [String: String], config: String = "") throws -> (URL, VaultStore) {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-life-\(UUID().uuidString)")
        for (path, text) in files.merging([".daftar.toml": config], uniquingKeysWith: { $1 }) {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        return (root, store)
    }

    @Test func theReviewWritesEachAnswerAndUndoBringsItsTaskBack() throws {
        let late = [-40, -30, -20, -10, -5].map { today.adding(days: $0) }
        let note = "- [ ] Rent 🔁 every month 📅 \(late[0])\n- [ ] Call 📅 \(late[1])\n- [ ] Read ⏳ \(late[2])\n- [ ] Paint ⏳ \(late[3])\n- [ ] Sell ⏳ \(late[4])\n"
        let (root, store) = try vault(["Tasks.md": note])
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WindowModel()
        model.reviewLate(store: store)
        #expect(model.page == .lateReview)
        let review = try #require(model.lateReview)
        #expect(review.session.current?.task.task.text == "Rent" && review.session.place == (1, 5))

        // Done: the repeating task leaves a line more, and the next is found under it.
        review.answer(.done, store: store)
        #expect(review.session.current?.task.task.text == "Call" && review.session.current?.task.task.line == 2)
        ReviewKey.week.run(model: model, store: store)
        ReviewKey.someday.run(model: model, store: store)
        #expect(store.text(of: "Tasks.md")?.contains("- [ ] Read\n") == true)
        review.answer(.dropped(reason: "no wall"), store: store)
        #expect(store.text(of: "Tasks.md")?.contains("- [-] Paint [reason:: no wall]") == true)
        #expect(review.session.summary == "1 moved, 1 done, 1 dropped, 1 someday")

        // Undo brings the dropped task back as the one shown.
        #expect(store.undoLastEdit())
        review.followUndo(store)
        #expect(review.session.current?.task.task.text == "Paint")
        #expect(review.session.summary == "1 moved, 1 done, 1 someday")
        review.skip(store)
        #expect(review.session.current?.task.task.text == "Sell")
        ReviewKey.today.run(model: model, store: store)
        #expect(review.session.showsWeek)
        #expect(store.text(of: "Tasks.md")?.contains("- [ ] Sell ⏳ \(today)\n") == true)

        model.finishReview(store: store)
        #expect(model.lateReview == nil && model.page == nil && store.notice == "2 moved, 1 done, 1 someday")
    }

    /// The index follows an edit a moment later: the lightest day must not wait for it.
    @Test func aRunOfThisWeekSpreadsTheTasks() throws {
        let day = today.adding(days: -3)
        let (root, store) = try vault(["Tasks.md": "- [ ] A ⏳ \(day)\n- [ ] B ⏳ \(day)\n- [ ] C ⏳ \(day)\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WindowModel()
        model.reviewLate(store: store)
        for _ in 0..<3 { ReviewKey.week.run(model: model, store: store) }
        #expect(store.text(of: "Tasks.md") == "- [ ] A ⏳ \(today.adding(days: 1))\n- [ ] B ⏳ \(today.adding(days: 2))\n- [ ] C ⏳ \(today.adding(days: 3))\n")
    }

    @Test func aTaskChangedMeanwhileIsNotWrittenAndIsPassedOver() throws {
        let day = today.adding(days: -3)
        let (root, store) = try vault(["Tasks.md": "- [ ] A ⏳ \(day)\n- [ ] B ⏳ \(day)\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WindowModel()
        model.reviewLate(store: store)
        let changed = "- [ ] A, by train ⏳ \(day)\n- [ ] B ⏳ \(day)\n"
        try changed.write(to: root.appending(path: "Tasks.md"), atomically: true, encoding: .utf8)
        model.lateReview?.answer(.day(today), store: store)
        #expect(store.text(of: "Tasks.md") == changed)
        #expect(store.noticeKind == .failure)
        #expect(model.lateReview?.session.current?.task.task.text == "B")
    }

    @Test func threeStarsAndNoMore() throws {
        let day = today.adding(days: 1)
        let (root, store) = try vault(["Tasks.md": (1...4).map { "- [ ] T\($0) 📅 \(day)\n" }.joined()])
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WindowModel()
        model.reviewLate(store: store)
        let review = try #require(model.lateReview)
        #expect(review.session.showsWeek)
        for task in review.week(store).all { review.choose(task, store: store) }
        #expect(store.text(of: "Tasks.md") == "- [ ] T1 ⏫ 📅 \(day)\n- [ ] T2 ⏫ 📅 \(day)\n- [ ] T3 ⏫ 📅 \(day)\n- [ ] T4 📅 \(day)\n")
        review.choose(review.week(store).all[0], store: store)
        review.choose(review.week(store).all[3], store: store)
        #expect(store.text(of: "Tasks.md")?.hasPrefix("- [ ] T1 📅 \(day)\n") == true)
        #expect(store.text(of: "Tasks.md")?.hasSuffix("- [ ] T4 ⏫ 📅 \(day)\n") == true)
    }

    private let weight = "[trackers.weight]\nname = \"Weight\"\nnote = \"Log.md\"\nkind = \"number\"\nunit = \"Kg\"\nline = \"- {date:YYYY-MM-DD}: {value} Kg\"\n"

    @Test func aDayIsLoggedChangedAndTakenBack() throws {
        let yesterday = today.adding(days: -1)
        let (root, store) = try vault(["Log.md": "- \(yesterday): 81 Kg\n"], config: weight)
        defer { try? FileManager.default.removeItem(at: root) }
        let tracker = try #require(store.settings.trackers.first)
        #expect(store.trackerEntries()["weight"]?.map(\.value) == ["81"])
        store.log(tracker, "۸۰٫۸")
        #expect(store.text(of: "Log.md") == "- \(yesterday): 81 Kg\n- \(today): 80.8 Kg\n")
        #expect(store.trackerEntries()["weight"]?.last?.value == "80.8")
        #expect(store.notice == "Logged Weight." && store.undoable.last?.action == "Log Weight")
        #expect(store.undoLastEdit())
        #expect(store.text(of: "Log.md") == "- \(yesterday): 81 Kg\n")
        var written = true
        store.log(tracker, "about 80") { written = $0 }
        #expect(!written && store.noticeKind == .failure)
        #expect(store.text(of: "Log.md") == "- \(yesterday): 81 Kg\n")
    }

    @Test func aTrackerWithNoNoteSaysWhichAndMakesNone() throws {
        let (root, store) = try vault(["A.md": ""], config: weight)
        defer { try? FileManager.default.removeItem(at: root) }
        store.log(store.settings.trackers[0], "80")
        #expect(store.notice == "No note Log.md.")
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Log.md").path))
    }

    @Test func anItemIsAddedOnceAndTheNoteIsMade() throws {
        let (root, store) = try vault(["A.md": ""], config: "[shopping]\nnote = \"Lists/Shop.md\"\n\n[tasks]\ndefault_scheduled = 3\n")
        defer { try? FileManager.default.removeItem(at: root) }
        store.addToShopping(["Eggs"])
        #expect(store.text(of: "Lists/Shop.md") == "- [ ] Eggs ➕ \(today)\n")
        store.addToShopping(["Milk"])
        store.addToShopping([" eggs "])
        #expect(store.text(of: "Lists/Shop.md") == "- [ ] Eggs ➕ \(today)\n- [ ] Milk ➕ \(today)\n")
        #expect(store.notice == "Eggs is on the list already.")
        #expect(store.undoLastEdit())
        #expect(store.text(of: "Lists/Shop.md") == "- [ ] Eggs ➕ \(today)\n")
    }

    @Test func theShoppingListIsOfferedOnlyWithItsNote() throws {
        let (root, store) = try vault(["A.md": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(store.settings.shoppingNote == nil)
        store.settings.follow(vault: "[shopping]\nnote = \"A.md\"\n", root: root)
        #expect(store.settings.shoppingNote == "A.md")
    }

    /// The keys of Today are left to every field of the page, whichever lost them first.
    @Test func twoFieldsOfTodayShareTheKeys() {
        let model = WindowModel()
        model.typing(true, in: "tracker weight")
        model.typing(false, in: "quick add")
        #expect(model.todayTyping)
        model.typing(false, in: "tracker weight")
        #expect(!model.todayTyping)
    }

    @Test func aTrackersAndADatesAlertArePlanned() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 7)))
        let rules = "[notifications]\nmeetings = false\ndigest = false\n\n[notifications.rules.w]\ntracker = \"weight\"\nat = \"08:00\"\n\n[notifications.rules.d]\nahead = [\"14\", \"1\"]\nat = \"10:00\"\n\n"
        let (root, store) = try vault(["Log.md": "", "House.md": "[expires:: 2027-01-10 Residence card]\n"], config: rules + weight)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = Notifier.plan(store: store, now: now)
        #expect(plan.map(\.title) == ["Weight", "Dates ahead"])
        #expect(plan.map(\.body) == ["Nothing logged today.", "Residence card in 14 days"])
        #expect(plan.map(\.userInfo) == [["open": "trackers"], ["open": "dates-ahead"]])
        #expect(plan.map(\.at.day) == [27, 27])
        // Logged for the 27th, it rings on the 28th.
        try "- 2026-12-27: 80 Kg\n".write(to: root.appending(path: "Log.md"), atomically: true, encoding: .utf8)
        #expect(Notifier.plan(store: store, now: now).map(\.at.day) == [28, 27])
        #expect(store.settings.notificationRules.map(\.turnsDaily) == [true, true])
    }

    /// Every page, and Today with its card and its line, is drawn: with something to show and with nothing.
    @Test func thePagesDraw() async throws {
        let day = today.adding(days: -40)
        let full = try vault(
            ["Tasks.md": "- [ ] A 📅 \(day)\n- [ ] B 📅 \(today.adding(days: 2))\n", "Log.md": "- \(today.adding(days: -2)): 81 Kg\n- \(today): 80 Kg\n",
             "House.md": "[expires:: \(today.adding(days: 9)) Card] [expires:: \(day) Old]\n", "Shop.md": "- [ ] Bread\n- [x] Milk\n"],
            config: "[shopping]\nnote = \"Shop.md\"\n\n" + weight)
        let empty = try vault(["A.md": ""])
        defer { for (root, _) in [full, empty] { try? FileManager.default.removeItem(at: root) } }
        for (_, store) in [full, empty] {
            let model = WindowModel()
            model.reviewLate(store: store)
            let size = CGSize(width: 800, height: 700)
            for page in [AnyView(TodayPage(model: model)), AnyView(GuidedReviewPage(model: model)), AnyView(TrackersPage(model: model)),
                AnyView(DatesAheadPage(model: model)), AnyView(ShoppingListPage(model: model))]
            {
                let bitmap = try await OffScreen.draw(page.environment(store), size: size, wait: 60)
                #expect(bitmap.pixelsWide > 0)
            }
        }
    }
}
