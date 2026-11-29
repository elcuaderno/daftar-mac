import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// The alerts are planned again at every change of the vault; a plan that
/// is the one before is not sent again, so a plan has to compare equal
/// when nothing it says changed.
@MainActor
@Suite struct NotifierPlanTests {
    @Test func theSamePlanComparesEqualAndAChangeDoesNot() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-notifier-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12)))
        let (at, day) = Notifier.nextDigest(minutes: 9 * 60, now: now)
        try "- [ ] Pay the rent 📅 \(day)\n".write(to: root.appending(path: "Tasks.md"), atomically: true, encoding: .utf8)
        let settings = AppSettings(url: root.appending(path: "config/config.toml"))
        settings.taskDigest = true
        settings.meetingAlerts = true
        settings.digestTime = 9 * 60
        let store = VaultStore(settings: settings, openVault: false)
        store.openSynchronously(root)
        let first = Notifier.plan(store: store, now: now)
        #expect(first.map(\.id) == ["digest"])
        #expect(first[0].title == "1 due today")
        #expect(first[0].at == Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at))
        #expect(!first[0].sound)
        #expect(Notifier.plan(store: store, now: now) == first)
        try "- [ ] Pay the rent 📅 \(day)\n- [ ] Call the bank 📅 \(day)\n".write(to: root.appending(path: "Tasks.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        #expect(Notifier.plan(store: store, now: now) != first)
        settings.taskDigest = false
        #expect(Notifier.plan(store: store, now: now).isEmpty)
    }

    /// A rule's alert is planned for its time while today's heading is
    /// missing, and taken away once the heading is written; a click opens the note.
    @Test func aRuleIsPlannedUntilTodaysHeadingIsWritten() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-notifier-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "config"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let rule = "[notifications]\nmeetings = false\ndigest = false\n\n[notifications.rules.log]\nnote = \"Log.md\"\nheading = \"YYYY-MM-DD\"\nat = \"21:00\"\n"
        try rule.write(to: root.appending(path: "config/config.toml"), atomically: true, encoding: .utf8)
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12)))
        try "# Log\n".write(to: root.appending(path: "Log.md"), atomically: true, encoding: .utf8)
        let settings = AppSettings(url: root.appending(path: "config/config.toml"))
        let store = VaultStore(settings: settings, openVault: false)
        store.openSynchronously(root)
        let plan = Notifier.plan(store: store, now: now)
        #expect(plan.map(\.id) == ["rule.log"])
        #expect(plan.first?.title == "Log")
        #expect(plan.first?.body == "No heading for today yet: 2026-03-02")
        #expect(plan.first?.userInfo == ["open": "Log.md"])
        #expect(plan.first?.at == DateComponents(year: 2026, month: 3, day: 2, hour: 21, minute: 0))
        try "# Log\n\n## 2026-03-02\n".write(to: root.appending(path: "Log.md"), atomically: true, encoding: .utf8)
        #expect(Notifier.plan(store: store, now: now).first?.at == DateComponents(year: 2026, month: 3, day: 3, hour: 21, minute: 0))
        #expect(Notifier.openURL("Diet/Food Diary.md")?.absoluteString == "daftar://open?path=Diet/Food%20Diary.md")
    }

    /// A vault in a temporary folder with [config] and the note Tasks.md.
    private func vault(_ tasks: String, config: String) throws -> (URL, VaultStore) {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-notifier-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "config"), withIntermediateDirectories: true)
        try config.write(to: root.appending(path: "config/config.toml"), atomically: true, encoding: .utf8)
        try tasks.write(to: root.appending(path: "Tasks.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        return (root, store)
    }

    /// With nothing due and something overdue the digest says what is overdue, and it can be acted on.
    @Test func theDigestWithNothingDueSaysWhatIsOverdue() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12)))
        let (_, day) = Notifier.nextDigest(minutes: 9 * 60, now: now)
        let (root, store) = try vault(
            "- [ ] Pay the rent 📅 \(day.adding(days: -3))\n- [ ] Water the plants ⏳ \(day.adding(days: -1))\n",
            config: "[notifications]\nmeetings = false\ndigest = true\ndigest_time = \"09:00\"\n")
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = Notifier.plan(store: store, now: now)
        #expect(plan.map(\.id) == ["digest"])
        #expect(plan.first?.title == "1 overdue, 1 slipped")
        #expect(plan.first?.body == "• Pay the rent (overdue)")
        #expect(plan.first?.category == Notifier.tasksCategory)
    }

    /// A snoozed alert is the person's: a new plan neither removes it nor finds the pending requests changed because of it.
    @Test func aSnoozedAlertOutlivesANewPlan() {
        #expect(Notifier.isPlanned("digest") && Notifier.isPlanned("rule.log") && Notifier.isPlanned("meeting.x"))
        #expect(Notifier.snoozedId("digest") == "snooze.digest" && Notifier.snoozedId("rule.log") == "snooze.rule.log")
        // Snoozed again, it replaces itself.
        #expect(Notifier.snoozedId("snooze.digest") == "snooze.digest")
        #expect(!Notifier.isPlanned("snooze.digest") && !Notifier.isPlanned("snooze.rule.log"))
        let pending = ["digest", "snooze.digest", "rule.log"].filter(Notifier.isPlanned)
        #expect(Set(pending) == ["digest", "rule.log"])
    }

    /// A query rule's alert about one task can tick it, and only while the task is the one it named.
    @Test func markDoneTicksTheTaskOnlyWhileItsLineIsTheSame() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12)))
        let config = "[notifications]\nmeetings = false\ndigest = false\n\n[notifications.rules.due]\nquery = [\"due before tomorrow\", \"not done\"]\nat = \"21:00\"\n"
        let (root, store) = try vault("# Bills\n- [ ] Pay the rent 📅 2026-03-02\n- [ ] Later 📅 2026-04-01\n", config: config)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Tasks.md")
        let alert = try #require(Notifier.plan(store: store, now: now).first)
        #expect(alert.category == Notifier.taskCategory)
        #expect(alert.userInfo == ["open": "today", "path": "Tasks.md", "line": "1", "status": " ", "text": "Pay the rent"])
        // The line was edited since: nothing is written.
        try "# Bills\n- [ ] Pay the gas 📅 2026-03-02\n- [ ] Later 📅 2026-04-01\n".write(to: file, atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        #expect(!Notifier.markDone(alert.userInfo, store: store))
        #expect(try String(contentsOf: file, encoding: .utf8).contains("- [ ] Pay the gas"))
        // Edited on disk and not yet in the index: the store's toggle reads the file and refuses.
        try "# Bills\n- [ ] Pay the rent 📅 2026-03-02\n- [ ] Later 📅 2026-04-01\n".write(to: file, atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        try "# Bills\n- [ ] Pay the bank 📅 2026-03-02\n- [ ] Later 📅 2026-04-01\n".write(to: file, atomically: true, encoding: .utf8)
        Notifier.markDone(alert.userInfo, store: store)
        #expect(try String(contentsOf: file, encoding: .utf8) == "# Bills\n- [ ] Pay the bank 📅 2026-03-02\n- [ ] Later 📅 2026-04-01\n")
        // As it was: ticked.
        try "# Bills\n- [ ] Pay the rent 📅 2026-03-02\n- [ ] Later 📅 2026-04-01\n".write(to: file, atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        #expect(Notifier.markDone(alert.userInfo, store: store))
        #expect(try String(contentsOf: file, encoding: .utf8).hasPrefix("# Bills\n- [x] Pay the rent 📅 2026-03-02 ✅ "))
        // Two tasks: a list, with no Mark Done.
        try "- [ ] Pay the rent 📅 2026-03-02\n- [ ] Call Ali 📅 2026-03-01\n".write(to: file, atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let list = try #require(Notifier.plan(store: store, now: now).first)
        #expect(list.category == Notifier.tasksCategory && list.userInfo == ["open": "today"])
    }
}
