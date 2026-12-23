import Foundation
import Testing

@testable import DaftarCore

/// The task line's part of work items (`docs/specs/work-items.md` in
/// daftar-linux): the `ON_HOLD` type and the categories, the `waiting` and
/// `epic` fields, IDs and dependencies. The spec's tests 1 to 8, by name.
@Suite struct WorkItemFieldsTests {
    let today = Day(year: 2026, month: 12, day: 1)

    /// The four statuses every vault has and `[w]`, on hold.
    static let statuses = TaskStatuses(settings: ConfigFile(text: """
        [tasks.statuses.waiting]
        symbol = "w"
        name = "Waiting"
        next = "x"
        type = "ON_HOLD"
        category = "started"
        """))!

    @Test func inlineFieldsAreReadByKey() throws {
        let task = try #require(TaskLine.parse(
            "- [w] Ship [reason:: staging first] [waiting:: [[Alireza]]] [epic:: [[Bayat]]] ⏳ 2026-12-02", line: 0, section: ""))
        #expect(task.text == "Ship")
        #expect(task.reason == "staging first")
        #expect(task.waiting == "[[Alireza]]")
        #expect(task.epic == "[[Bayat]]")
        #expect(task.scheduled == "2026-12-02")
        let twice = try #require(TaskLine.parse("- [ ] A [waiting:: x] B [waiting:: y]", line: 0, section: ""))
        #expect(twice.text == "A B [waiting:: y]")
        #expect(twice.waiting == "x")
        // Read in any order and any case; any other key stays text.
        let split = InlineFields.split("T [Epic:: E] [due:: soon] [WAITING :: Sara]")
        #expect(split.text == "T [due:: soon]")
        #expect(split.fields == InlineFields(waiting: "Sara", epic: "E"))
        // The reason alone leaves the other fields in the text.
        #expect(TaskReason.split("A [waiting:: x] [reason:: r]") == ("A [waiting:: x]", "r"))
    }

    @Test func inlineFieldsAreWrittenInOrder() throws {
        let raw = "- [ ] T [epic:: [[Old]]] 📅 2026-12-05"
        var fields = try #require(TaskLine.fields(raw))
        fields.waiting = "Arian"
        fields.epic = "[[E]]"
        #expect(TaskLine.edited(raw, fields) == "- [ ] T [waiting:: Arian] [epic:: [[E]]] 📅 2026-12-05")
        fields.reason = "first"
        #expect(TaskLine.edited(raw, fields) == "- [ ] T [reason:: first] [waiting:: Arian] [epic:: [[E]]] 📅 2026-12-05")
        // The value rules of the reason: a bracket that does not balance is made round.
        fields.reason = nil
        fields.waiting = "a ] b"
        #expect(TaskLine.edited(raw, fields)?.contains("[waiting:: a ) b]") == true)
    }

    /// A second field with a key stays text when read, so a write of that
    /// key takes it out: else it comes first and is read back as the value.
    @Test func aWriteOfAFieldRoundTripsPastASecondFieldWithItsKey() throws {
        let statuses = Self.statuses
        let raw = "- [ ] A [waiting:: x] B [waiting:: y]"
        var fields = try #require(TaskLine.fields(raw))
        fields.waiting = "Arian"
        let edited = try #require(TaskLine.edited(raw, fields))
        #expect(edited == "- [ ] A B [waiting:: Arian]")
        #expect(TaskLine.parse(edited, line: 0, section: "")?.waiting == "Arian")
        let epics = "- [ ] T [epic:: [[Old]]] U [epic:: [[Other]]]"
        var epic = try #require(TaskLine.fields(epics))
        epic.epic = "[[E]]"
        #expect(TaskLine.parse(try #require(TaskLine.edited(epics, epic)), line: 0, section: "")?.epic == "[[E]]")
        // A field cleared takes its later copies with it, or the next one
        // would be read back as the value.
        epic.epic = nil
        let cleared = try #require(TaskLine.edited(epics, epic))
        #expect(cleared == "- [ ] T U")
        #expect(TaskLine.parse(cleared, line: 0, section: "")?.epic == nil)
        // A status change takes every waiting and reason field out.
        #expect(TaskLine.toggled(raw, today: today.description, statuses: statuses) == ["- [x] A B ✅ 2026-12-01"])
        #expect(TaskLine.settingStatus(raw, to: "/", today: today, statuses: statuses) == ["- [/] A B"])
        #expect(TaskLine.settingStatus("- [ ] A [reason:: r] [reason:: s] [epic:: E]", to: "-", today: today, statuses: statuses)
            == ["- [-] A [epic:: E] ❌ 2026-12-01"])
    }

    @Test func aStatusChangeDropsWaitingButKeepsTheEpic() {
        let statuses = Self.statuses
        let raw = "- [w] T [waiting:: Arian] [epic:: [[E]]] ⏳ 2026-11-20"
        #expect(TaskLine.settingStatus(raw, to: "/", today: today, statuses: statuses) == ["- [/] T [epic:: [[E]]] ⏳ 2026-11-20"])
        #expect(TaskLine.toggled(raw, today: today.description, statuses: statuses) == ["- [x] T [epic:: [[E]]] ⏳ 2026-11-20 ✅ 2026-12-01"])
        // A change that gives one keeps it; to the same status only it changes.
        #expect(TaskLine.settingStatus("- [ ] T", to: "/", waiting: "Sara", today: today, statuses: statuses) == ["- [/] T [waiting:: Sara]"])
        #expect(TaskLine.settingStatus(raw, to: "w", waiting: "Sara", today: today, statuses: statuses)
            == ["- [w] T [waiting:: Sara] [epic:: [[E]]] ⏳ 2026-11-20"])
        #expect(TaskLine.settingStatus(raw, to: "w", waiting: "Arian", today: today, statuses: statuses) == nil)
        // The next occurrence of a repeating task keeps its epic.
        #expect(TaskLine.toggled("- [ ] Pay [waiting:: Bank] [epic:: E] 🔁 every month 📅 2026-12-01", today: today.description, statuses: statuses)
            == ["- [ ] Pay [epic:: E] 🔁 every month 📅 2027-01-01", "- [x] Pay [epic:: E] 🔁 every month 📅 2026-12-01 ✅ 2026-12-01"])
    }

    @Test func onHoldIsOpenAndStarted() throws {
        let statuses = try #require(TaskStatuses(settings: ConfigFile(text: """
            [tasks.statuses.waiting]
            symbol = "w"
            name = "Waiting"
            next = "x"
            type = "ON_HOLD"
            category = "started"
            [tasks.statuses.shipped]
            symbol = "s"
            type = "DONE"
            category = "backlog"
            [tasks.statuses.someday]
            symbol = "z"
            type = "TODO"
            category = "backlog"
            """)))
        let waiting = statuses.status("w")
        #expect(waiting.type == .onHold)
        #expect(waiting.category == .started)
        #expect(!statuses.isClosed("w"))
        #expect(statuses.first(.onHold)?.symbol == "w")
        #expect(statuses.category("s") == .completed)
        #expect(statuses.category("z") == .backlog)
        // Without a category, the type's own.
        #expect(statuses.category(" ") == .unstarted)
        #expect(statuses.category("/") == .started)
        #expect(statuses.category("-") == .canceled)
        #expect(statuses.category("?") == .unstarted)
        #expect(TaskStatuses.defaults.first(.onHold) == nil)
    }

    @Test func aNewIdTakesTheNotesPrefix() throws {
        let prefixed = try Regex("^hu-[23456789abcdefghjkmnpqrstuvwxyz]{4}$")
        let bare = try Regex("^[23456789abcdefghjkmnpqrstuvwxyz]{6}$")
        #expect(TaskIds.prefix([("prefix", ["HU!"])]) == "hu")
        #expect(TaskIds.prefix([("prefix", ["!!"])]) == nil)
        #expect(TaskIds.prefix([]) == nil)
        for _ in 0..<50 {
            #expect(try prefixed.wholeMatch(in: TaskIds.draw(prefix: TaskIds.prefix([("prefix", ["HU!"])]), taken: { _ in false })) != nil)
            #expect(try bare.wholeMatch(in: TaskIds.draw(prefix: nil, taken: { _ in false })) != nil)
        }
        // A draw the vault has is drawn again.
        var draws = [0, 0, 0, 0, 1, 1, 1, 1].makeIterator()
        #expect(TaskIds.draw(prefix: "hu", taken: { $0 == "hu-2222" }, random: { _ in draws.next()! }) == "hu-3333")
        #expect(TaskIds.isID("a_b-9") && !TaskIds.isID("a b") && !TaskIds.isID("") && !TaskIds.isID("é"))
        #expect(TaskIds.list(" a1, ,zz ,") == ["a1", "zz"])
    }

    @Test func aRepeatingTaskKeepsItsIdOnTheOpenOccurrence() throws {
        #expect(TaskLine.toggled("- [ ] Pay 🔁 every month ⛔ a1 🆔 hu-k3f9 ⏳ 2026-12-01", today: today.description)
            == ["- [ ] Pay 🔁 every month ⛔ a1 🆔 hu-k3f9 ⏳ 2027-01-01", "- [x] Pay 🔁 every month ⏳ 2026-12-01 ✅ 2026-12-01"])
        let task = try #require(TaskLine.parse("- [ ] Pay 🔁 every month ⛔ a1, b_2 🆔 hu-k3f9 ⏳ 2026-12-01", line: 0, section: ""))
        #expect(task.id == "hu-k3f9")
        #expect(task.dependsOn == ["a1", "b_2"])
        #expect(TaskLine.parse("- [ ] T 🆔 a.b", line: 0, section: "")?.id == nil)
    }

    /// A `⛔` takes a list of IDs (3.3): a sentence after one is the task's
    /// text, not its dependencies.
    @Test func aBlockedListTakesOnlyIds() throws {
        let prose = try #require(TaskLine.parse(
            "- [ ] Talk to legal ⛔ the contract is stuck with their lawyers, ask again next week", line: 0, section: ""))
        #expect(prose.text == "Talk to legal ⛔ the contract is stuck with their lawyers, ask again next week")
        #expect(prose.dependsOn.isEmpty)
        #expect(TaskLine.withDependency("- [ ] Talk ⛔ ask again next week", "hu-k3f9") == "- [ ] Talk ⛔ ask again next week ⛔ hu-k3f9")
        let list = try #require(TaskLine.parse("- [ ] T ⛔ a1 , ,b_2, 📅 2026-12-05", line: 0, section: ""))
        #expect(list.text == "T" && list.dependsOn == ["a1", "b_2"] && list.due == "2026-12-05")
        // Many commas and then a word that is no ID: read at once, not in exponential time.
        let commas = "T ⛔ " + String(repeating: ", ", count: 60) + "!"
        #expect(TaskLine.parse("- [ ] \(commas)", line: 0, section: "")?.text == commas)
        let many = (0..<60).map { "hu-k\($0)" }.joined(separator: ",")
        #expect(TaskLine.parse("- [ ] T ⛔ \(many)", line: 0, section: "")?.dependsOn.count == 60)
    }

    /// A new ID's prefix is cut to 24 characters (3.2), so the ID stays
    /// within the 32 characters every app reads a signifier's value up to.
    /// An ID past 32 characters, written before the cut, still reads back.
    @Test func aLongPrefixIsCutAndALongIdIsReadBack() throws {
        let prefix = TaskIds.prefix([("prefix", ["Hatchup Platform Migration 2026"])])
        #expect(prefix == "hatchupplatformmigration")
        let id = TaskIds.draw(prefix: prefix, taken: { _ in false })
        #expect(id.count == 29)
        let raw = try #require(TaskLine.withID("- [ ] Pay ⏫ 🔁 every month ⏳ 2026-12-02", id))
        let task = try #require(TaskLine.parse(raw, line: 0, section: ""))
        #expect(task.id == id)
        #expect(task.text == "Pay")
        #expect(task.priority == "⏫")
        let long = "hatchupplatformmigration2026-abcd"
        #expect(TaskLine.parse("- [ ] Move the database 🆔 \(long) ⏳ 2026-12-02", line: 0, section: "")?.id == long)
        #expect(TaskLine.parse("- [ ] B ⛔ \(long)", line: 0, section: "")?.dependsOn == [long])
    }

    @Test func blockedAndBlocking() throws {
        let root = try Self.vault(["T.md": "- [ ] A 🆔 a1\n- [ ] B ⛔ a1, zz\n- [x] C 🆔 c1\n- [ ] D ⛔ c1\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        var work = Self.items(root)
        let (a, b, c, d) = (work.named("A"), work.named("B"), work.named("C"), work.named("D"))
        #expect(work.isBlocked(b) && work.blockers(b) == [a])
        #expect(work.isBlocking(a) && work.blockedBy(a) == [b])
        #expect(!work.isBlocked(d) && !work.isBlocking(c) && !work.isBlocked(a))
        // Ticking A lets B start.
        try VaultEdits.apply("T.md", in: root) { try VaultEdits.toggleTask(in: $0, line: 0, status: " ", today: today) }
        work = Self.items(root)
        #expect(!work.isBlocked(work.named("B")) && !work.isBlocking(work.named("A")))
    }

    /// A row is one element for VoiceOver, so its name says its marks (4.1),
    /// and its first blocker is the one an action opens.
    @Test func aRowsSpokenNameHasItsMarks() throws {
        let root = try Self.vault([
            "Epics/Bayat.md": "---\ntype: epic\n---\n",
            "T.md": "- [ ] Deploy staging 🆔 a1\n- [ ] Ship [waiting:: Alireza] [epic:: [[Bayat]]] ⛔ a1\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let work = Self.items(root)
        let ship = work.tasks[work.named("Ship")]
        #expect(work.spoken(ship, today: today) == "Ship, open, waiting for Alireza, blocked by Deploy staging, epic Bayat, in T")
        #expect(work.spoken(ship, showsEpic: false, today: today) == "Ship, open, waiting for Alireza, blocked by Deploy staging, in T")
        #expect(work.firstBlocker(ship)?.task.text == "Deploy staging")
        #expect(work.firstBlocker(work.tasks[work.named("Deploy staging")]) == nil)
    }

    @Test func addingADependencyGivesTheBlockerAnId() throws {
        let root = try Self.vault(["T.md": "---\nprefix: hu\n---\n- [ ] A ⏳ 2026-12-02\n- [ ] B ⛔ x9 📅 2026-12-05\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let at = { (path: String, line: Int, text: String) in VaultEdits.TaskAt(path: path, line: line, text: text) }
        func read(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }
        let id = try VaultEdits.linkTasks(blocked: at("T.md", 4, "B"), blocker: at("T.md", 3, "A"), in: root) {
            TaskIds.draw(prefix: "hu", taken: { _ in false })
        }
        #expect(id.hasPrefix("hu-") && id.count == 7)
        let text = try read("T.md")
        #expect(text == "---\nprefix: hu\n---\n- [ ] A 🆔 \(id) ⏳ 2026-12-02\n- [ ] B ⛔ x9,\(id) 📅 2026-12-05\n")
        // Again: the blocker keeps its ID and the list does not take it twice.
        #expect(try VaultEdits.linkTasks(blocked: at("T.md", 4, "B"), blocker: at("T.md", 3, "A"), in: root) { "never" } == id)
        #expect(try read("T.md") == text)
        // A task blocking itself is refused, and so is a line that moved.
        #expect(throws: VaultEdits.Failure.blocksItself) {
            try VaultEdits.linkTasks(blocked: at("T.md", 3, "A"), blocker: at("T.md", 3, "A"), in: root) { "x" }
        }
        #expect(throws: VaultEdits.Failure.taskMoved) {
            try VaultEdits.linkTasks(blocked: at("T.md", 4, "B"), blocker: at("T.md", 3, "Z"), in: root) { "x" }
        }
        // Across notes, and taken away again: the blocker keeps its ID.
        try Data("- [ ] C\n".utf8).write(to: root.appending(path: "U.md"))
        _ = try VaultEdits.linkTasks(blocked: at("U.md", 0, "C"), blocker: at("T.md", 3, "A"), in: root) { "never" }
        #expect(try read("U.md") == "- [ ] C ⛔ \(id)\n")
        try VaultEdits.unlinkTasks(blocked: at("U.md", 0, "C"), id: id, in: root)
        #expect(try read("U.md") == "- [ ] C\n")
        // A 🆔 that is no ID is never written over, and nothing is made to wait on it.
        try Data("- [ ] D 🆔 a.b\n- [ ] E\n".utf8).write(to: root.appending(path: "V.md"))
        #expect(throws: VaultEdits.Failure.notAnID("a.b")) { try VaultEdits.addTaskID(at("V.md", 0, "D"), in: root) { "d1" } }
        #expect(throws: VaultEdits.Failure.notAnID("a.b")) {
            try VaultEdits.linkTasks(blocked: at("V.md", 1, "E"), blocker: at("V.md", 0, "D"), in: root) { "d1" }
        }
        #expect(try read("V.md") == "- [ ] D 🆔 a.b\n- [ ] E\n")
        // An ID is added once, and kept.
        #expect(try VaultEdits.addTaskID(at("U.md", 0, "C"), in: root) { "c1" } == "c1")
        #expect(try VaultEdits.addTaskID(at("U.md", 0, "C"), in: root) { "never" } == "c1")
        #expect(try read("U.md") == "- [ ] C 🆔 c1\n")
        // The line-level edits.
        #expect(TaskLine.withDependency("- [ ] B 📅 2026-12-05", "a1") == "- [ ] B ⛔ a1 📅 2026-12-05")
        #expect(TaskLine.withDependency("- [ ] B ⛔ x9, a1", "a1") == nil)
        #expect(TaskLine.withoutDependency("- [ ] B ⛔ x9, a1", "a1") == "- [ ] B ⛔ x9")
        #expect(TaskLine.withoutDependency("- [ ] B ⛔ a1", "zz") == nil)
        #expect(TaskLine.withID("- [ ] A 🆔 a1", "b2") == nil)
    }

    // MARK: Helpers

    /// A vault of [files] in a new temporary folder.
    static func vault(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "work-\(UUID().uuidString)")
        for (path, text) in files {
            let file = root.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        return root
    }

    /// The vault at [root] read, with `[w]` on hold.
    static func items(_ root: URL) -> WorkItems {
        WorkItems(index: index(root), statuses: statuses)
    }

    static func index(_ root: URL) -> VaultIndex {
        var index = VaultIndex()
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        for file in files where file.pathExtension == "md" {
            let path = String(file.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(base.count))
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            index.notes[path] = NoteEntry(path: path, modified: Date(), parsed: NoteParser.parse(text))
            index.files.insert(path)
        }
        index.statuses = statuses
        index.derive()
        return index
    }
}

extension WorkItems {
    /// The task whose text is [text].
    func named(_ text: String) -> Int {
        tasks.firstIndex { $0.task.text == text } ?? -1
    }
}
