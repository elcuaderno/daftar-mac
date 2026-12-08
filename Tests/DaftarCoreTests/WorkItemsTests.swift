import Foundation
import Testing

@testable import DaftarCore

/// Work items over the vault (`docs/specs/work-items.md` in daftar-linux):
/// the settings, epics and their progress, the Epics board and its move,
/// Ready and Waiting, the queries, and the board's Waiting column. The
/// spec's tests 9 to 14 and 17, by name.
@Suite struct WorkItemsTests {
    let today = Day(year: 2026, month: 12, day: 1)

    func items(_ files: [String: String]) throws -> WorkItems {
        let root = try WorkItemFieldsTests.vault(files)
        defer { try? FileManager.default.removeItem(at: root) }
        return WorkItemFieldsTests.items(root)
    }

    func texts(_ work: WorkItems, _ list: [Int]) -> [String] { list.map { work.tasks[$0].task.text } }

    @Test func theSettingsAreTheWorkTable() {
        #expect(WorkSettings(settings: .resolved(vault: "", computer: "")) == WorkSettings())
        let settings = WorkSettings(settings: .resolved(vault: """
            [work]
            archive_folder = "Old"
            archive_after_days = 30
            epic_statuses = ["Idea", "doing", "shipped"]
            epic_closed = ["shipped", "gone"]
            reason_max = "long"
            """, computer: ""))
        #expect(settings.archiveFolder == "Old")
        #expect(settings.archiveAfterDays == 30)
        #expect(settings.epicStatuses == ["idea", "doing", "shipped"])
        // A closed status that is no status is left out; a value of the wrong type is the default.
        #expect(settings.epicClosed == ["shipped"])
        #expect(settings.reasonMax == 120)
        #expect(settings.epicStatus(" Doing ") == "doing")
        #expect(settings.epicStatus("later") == "idea")
        // Out of range, and a folder that leaves the vault, are as not there.
        let wrong = WorkSettings(settings: .resolved(vault: "[work]\narchive_after_days = 40000\nreason_max = 0\ntasks_folder = \"../x\"\n", computer: ""))
        #expect(wrong == WorkSettings())
    }

    @Test func theEpicComesFromFieldParentHeadingOrNote() throws {
        let tasks = """
            ## [[E1]]

            - [ ] a
                - [ ] b
            - [ ] c [epic:: [[E2]]]
                - [ ] d

            ## [[E1]] and more

            - [ ] e

            ## [[NotAnEpic]]

            - [ ] f

            ### Under it

            - [ ] g [epic:: E1]
            - [ ] h [epic:: NotAnEpic]

            """
        let work = try items([
            "E1.md": "---\ntype: epic\n---\n# E1\n",
            "E2.md": "---\nType: \"Epic\"\n---\n# E2\n\n- [ ] inside\n",
            "NotAnEpic.md": "# Not\n",
            "Tasks/T.md": tasks,
        ])
        for (text, wanted) in [("a", "E1"), ("b", "E1"), ("c", "E2"), ("d", "E2"), ("inside", "E2"), ("g", "E1")] {
            #expect(work.epic(work.named(text))?.name == wanted, "\(text)")
        }
        for text in ["e", "f", "h"] { #expect(work.epic(work.named(text)) == nil, "\(text)") }
        #expect(!work.epicFieldResolves(work.named("h")) && work.epicFieldResolves(work.named("c")))
        #expect(work.parent(work.named("b")) == work.named("a"))
        #expect(work.parent(work.named("c")) == nil)
    }

    @Test func aPlainListItemEndsATasksTree() throws {
        let work = try items(["T.md": "- [x] a\n- plain\n    - [ ] b\n- [ ] c\n    - plain under c\n        - [ ] d\n    words of c\n    - [ ] e\n\n## H\n\n    - [ ] f\n"])
        let parent = { (text: String) in work.parent(work.named(text)).map { work.tasks[$0].task.text } }
        #expect(parent("b") == nil)
        #expect(parent("d") == "c")
        #expect(parent("e") == "c")
        // A heading ends every tree above it.
        #expect(parent("f") == nil)
    }

    @Test func anEpicsProgressLeavesCanceledOut() throws {
        let work = try items([
            "E.md": "---\ntype: epic\nstatus: active\n---\n- [x] one\n- [x] two\n- [-] three\n- [ ] four\n- [w] five\n- [ ] six ⛔ g1\n",
            "Other.md": "- [ ] seven 🆔 g1\n",
            "Only.md": "---\ntype: epic\n---\n- [-] gone\n",
        ])
        let progress = work.progress("E.md")
        #expect([progress.done, progress.canceled, progress.open, progress.total, progress.waiting, progress.blocked] as [Int] == [2, 1, 3, 5, 1, 1])
        #expect(progress.ratio == 0.4)
        let only = work.progress("Only.md")
        #expect(only.total == 0 && only.ratio == nil)
    }

    @Test func anEpicsSummaryLeavesOutWhatIsNone() throws {
        let work = try items([
            "E.md": "---\ntype: epic\nstatus: active\ntarget: 2026-12-20\n---\n- [x] a\n- [ ] b ⛔ c1\n- [w] c 🆔 c1\n",
            "Empty.md": "---\ntype: epic\n---\n",
        ])
        #expect(work.card("E.md")?.summary == "Epic · active · 1/3 done · 1 blocked · 1 waiting · target 2026-12-20")
        #expect(work.card("Empty.md")?.summary == "Epic · backlog")
        #expect(work.blockedMark(work.named("b")) == "c")
    }

    @Test func aBlockedRowsMarkNamesItsFirstOpenBlocker() throws {
        let long = "Write the long migration plan for the staging cluster"
        let work = try items(["T.md": "- [ ] \(long) 🆔 a1\n- [ ] B 🆔 b1\n- [ ] C ⛔ a1,b1\n- [ ] D ⛔ b1\n- [x] E 🆔 e1\n- [ ] F ⛔ e1\n"])
        #expect(work.blockedMark(work.named("C")) == "Write the long migration plan for the st… +1")
        #expect(work.blockedMark(work.named("D")) == "B")
        #expect(work.blockedMark(work.named("F")) == nil)
    }

    @Test func aNewIdIsDrawnUntilNoTaskHasIt() throws {
        let root = try WorkItemFieldsTests.vault(["T.md": "---\nprefix: \"HU!\"\n---\n- [ ] A 🆔 hu-2222\n", "U.md": "- [ ] B\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let index = WorkItemFieldsTests.index(root)
        var draws = [0, 0, 0, 0, 1, 1, 1, 1].makeIterator()
        #expect(WorkItems.newID(index: index, path: "T.md", random: { _ in draws.next()! }) == "hu-3333")
        let id = WorkItems.newID(index: index, path: "U.md")
        #expect(id.count == 6 && id.allSatisfy(TaskIds.alphabet.contains))
    }

    @Test func theEpicsBoardHasAColumnPerStatus() throws {
        let board = try items([
            "Ctx/Later.md": "---\ntype: epic\nstatus: active\n---\n",
            "Ctx/Soon.md": "---\ntype: epic\nstatus: active\ntarget: 2026-12-20\nid: EP-1\n---\n",
            "Ctx/Odd.md": "---\ntype: epic\nstatus: Shipped\n---\n",
            "Ctx/Over.md": "---\ntype: epic\nstatus: done\n---\n",
        ]).board()
        #expect(board.columns.map(\.status) == ["backlog", "planned", "active"])
        #expect(board.closed.map(\.status) == ["done", "dropped"])
        #expect(board.columns[2].cards.map(\.epic.name) == ["Soon", "Later"])
        #expect(board.columns[0].cards.map(\.epic.name) == ["Odd"])
        #expect(board.closed[0].cards.map(\.epic.name) == ["Over"])
        let soon = board.columns[2].cards[0].epic
        #expect(soon.context == "Ctx" && soon.tag == "EP-1" && soon.target == Day("2026-12-20"))
        #expect(board.closed[0].cards[0].epic.closed)
    }

    @Test func aMoveWritesOnlyTheStatusLine() throws {
        let settings = WorkSettings()
        let note = "---\ntype: epic\nstatus: \"active\"\n---\n# E\nstatus: active\n"
        let moved = try Epic.moved(note, from: "active", to: "done", settings: settings)
        #expect(moved == "---\ntype: epic\nstatus: \"done\"\n---\n# E\nstatus: active\n")
        #expect(throws: Epic.MoveFailure.moved) { try Epic.moved(moved, from: "active", to: "planned", settings: settings) }
        #expect(try Epic.moved("---\ntype: epic\n---\n", from: "backlog", to: "planned", settings: settings) == "---\ntype: epic\nstatus: planned\n---\n")
        #expect(try Epic.moved(note, from: "active", to: "active", settings: settings) == note)
    }

    @Test func readyAndWaiting() throws {
        let note = """
            - [ ] a
            - [ ] b ⏳ 2026-12-02
            - [ ] c 🛫 2026-11-30
            - [w] d
            - [ ] e [waiting:: Arian]
            - [ ] f ⛔ g1
            - [ ] g 🆔 g1
            - [w] h [waiting:: [[People/arian|Arian]]] ⏳ 2026-11-01
            - [x] i [waiting:: Arian]

            """
        let work = try items(["T.md": note])
        let ready = work.ready(today: today)
        #expect(ready.count == 1)
        #expect(texts(work, ready[0].tasks) == ["a", "c", "e", "g"])
        let waiting = work.waiting()
        #expect(waiting.map(\.who) == ["Arian", "Someone"])
        #expect(waiting.map { texts(work, $0.tasks) } == [["h", "e"], ["d"]])
        #expect(WorkItems.waitingName("[[Teams/Infra]]") == "Infra")
    }

    @Test func queriesForTheNewFields() throws {
        let work = try items([
            "Seven.md": "- [ ] A 🆔 a1\n- [ ] B ⛔ a1, zz\n- [x] C 🆔 c1\n- [ ] D ⛔ c1\n",
            "E1.md": "---\ntype: epic\n---\n",
            "E2.md": "---\ntype: epic\n---\n",
            "Tasks/T.md": "## [[E1]]\n\n- [ ] a\n    - [ ] b\n- [ ] c [epic:: [[E2]]]\n    - [ ] d\n\n## [[E1]] and more\n\n- [ ] e\n",
            "Thirteen.md": "- [ ] a\n- [ ] b ⏳ 2026-12-02\n- [ ] c 🛫 2026-11-30\n- [w] d\n- [ ] e [waiting:: Arian]\n- [ ] f ⛔ g1\n- [ ] g 🆔 g1\n",
        ])
        func run(_ source: String) -> [String] {
            let query = TasksQuery.parse(source)
            #expect(query.notUnderstood.isEmpty, "\(query.notUnderstood)")
            return query.run(work.tasks, today: today, view: work.queryView).map(\.task.text).sorted()
        }
        #expect(run("is blocked") == ["B", "f"])
        #expect(run("has id") == ["A", "C", "g"])
        #expect(run("is blocking") == ["A", "g"])
        #expect(run("waiting includes arian") == ["e"])
        #expect(run("epic includes E1") == ["a", "b"])
        #expect(run("status.category is started") == ["d"])
        #expect(run("status.type is on_hold") == ["d"])
        #expect(run("id is A1\nnot done") == ["A"])
        #expect(run("has waiting") == ["e"])
        #expect(run("filter by function task.isBlocked && task.dependsOn.includes('zz')") == ["B"])
        #expect(run("filter by function task.epic === 'E2'") == ["c", "d"])
        #expect(run("filter by function task.status.category === 'completed'") == ["C"])
        let byEpic = TasksQuery.parse("group by epic")
        #expect(Set(work.tasks.map { byEpic.groups(of: work.queryView($0))[0] }) == ["E1", "E2", "No epic"])
        let byWaiting = TasksQuery.parse("group by waiting")
        let thirteen = Set(work.tasks.filter { $0.path == "Thirteen.md" }.map { byWaiting.groups(of: work.queryView($0))[0] })
        #expect(thirteen.contains("Arian") && thirteen.contains("Someone"))
        #expect(TasksQuery.parse("group by status.category").groups(of: work.queryView(work.tasks[work.named("D")])) == ["unstarted"])
    }

    @Test func aWaitingColumnStandsBeforeDoneInAVaultWithOnHold() {
        let statuses = WorkItemFieldsTests.statuses
        let task = { (raw: String, line: Int) in VaultTask(path: "Tasks/Work.md", task: TaskLine.parse(raw, line: line, section: "")!) }
        let tasks = [task("- [w] Release [waiting:: Arian]", 0), task("- [/] Build", 1)]
        let columns = TaskBoard.columns(tasks, by: .status, today: today, statuses: statuses)
        #expect(columns.map(\.id) == ["todo", "doing", "waiting", "done", "cancelled"])
        #expect(columns[2].tasks.map(\.task.text) == ["Release"])
        #expect(columns[2].drop == .waiting("w"))
        // Without one, no Waiting column.
        #expect(!TaskBoard.columns(tasks, by: .status, today: today, statuses: .defaults).contains { $0.id == "waiting" })
        // A drop on its own status writes only who it waits for.
        let moved = { (raw: String, who: String?) in TaskBoard.moved(raw, to: .waiting(" ", who: who), today: today, statuses: statuses) }
        #expect(moved("- [ ] T 📅 2026-10-27", "Arian") == ["- [ ] T [waiting:: Arian] 📅 2026-10-27"])
        #expect(moved("- [ ] T [waiting:: Arian]", nil) == ["- [ ] T"])
        #expect(moved("- [ ] T", nil) == nil)
        #expect(moved("- [/] T [reason:: r]", "Sara") == ["- [ ] T [waiting:: Sara]"])
    }

    /// Made-up task lines, from pieces put together by a fixed sequence:
    /// reading them, the epic, blocked, and writing a field or a dependency
    /// never fail, and a write changes its line alone.
    @Test func madeUpTaskLinesNeverFail() throws {
        let pieces = [
            "- [ ] ", "    - [w] ", "> - [x] ", "a", "[[E]]", "[epic:: ", "[waiting:: ", "[reason:: ", "]", "]]", "[", "⛔ ", "🆔 ",
            "a1", ",", " ", "📅 2026-12-0", "1", "🔁 every week", "::", "é", "^b", "\t", "[epic:: [[E]]]",
        ]
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        var lines: [String] = []
        for _ in 0..<600 { lines.append((0...next(10)).map { _ in pieces[next(pieces.count)] }.joined()) }
        for raw in lines {
            _ = TaskLine.parse(raw, line: 0, section: "")
            var changes = [TaskLine.withDependency(raw, "a1"), TaskLine.withoutDependency(raw, "a1"), TaskLine.withID(raw, "hu-2345"),
                           TaskLine.settingStatus(raw, to: "/", waiting: "x ] y", today: today)?.last]
            if var fields = TaskLine.fields(raw) {
                fields.epic = "[[E"
                changes.append(TaskLine.edited(raw, fields))
            }
            for change in changes.compactMap({ $0 }) { #expect(!change.contains("\n"), "\(raw) became \(change)") }
            let text = "# H\n\(raw)\n- [ ] after\n"
            if let after = try? VaultEdits.editLine(in: text, line: 1, expected: TaskLine.parse(raw, line: 1, section: "")?.text ?? "",
                                                   { TaskLine.withDependency($0, "zz") }) {
                let before = text.components(separatedBy: "\n"), now = after.components(separatedBy: "\n")
                #expect(before.count == now.count)
                #expect(zip(before, now).enumerated().allSatisfy { $0.offset == 1 || $0.element.0 == $0.element.1 })
            }
        }
        let work = try items(["E.md": "---\ntype: epic\n---\n", "T.md": lines.map { $0 + "\n" }.joined()])
        for i in work.tasks.indices {
            _ = (work.epic(i), work.isBlocked(i), work.isBlocking(i), work.queryTask(i), work.blockedMark(i))
        }
        _ = (work.ready(today: today), work.waiting(), work.board())
    }
}
