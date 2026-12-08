import Foundation
import Testing

@testable import DaftarCore

/// Wave 2 of the redesign in the core (`docs/specs/redesign.md` in
/// daftar-linux): the areas and the focus, the counts under a focus, the
/// Inbox page, the shorter Today, the new Undo receipts, Settings by group
/// and the queries' areas: the spec's tests 1 to 7, 11, 14, 16 to 21, 48,
/// 51, 58 to 62 and 64, by name. Today is 2026-12-01, a Tuesday.
@Suite struct RedesignWaveTwoTests {
    let today = Day(year: 2026, month: 12, day: 1)

    /// The areas of the vault in section 2.4.
    static let vaultAreas = """
        [areas.hatchup]
        name = "HatchUp"
        tasks = ["Tasks/HatchUp.md"]
        folders = ["Companies/Hatchup"]
        order = 1

        [areas.avee]
        name = "Avee Health"
        tasks = ["Tasks/Avee Health.md"]
        folders = ["Companies/Avee Health"]
        order = 2

        [areas.baly]
        name = "Baly"
        tasks = ["Tasks/Baly.md"]
        folders = ["Companies/Baly"]
        order = 3

        [areas.rahacloud]
        name = "RahaCloud"
        tasks = ["Tasks/RahaCloud.md"]
        folders = ["Companies/Raha Cloud"]
        order = 4

        [areas.bitbarg]
        name = "Bitbarg"
        tasks = ["Tasks/Bitbarg.md"]
        folders = ["Companies/Bitbarg"]
        order = 5

        [areas.snapp]
        name = "Snapp"
        tasks = ["Tasks/Snapp!.md"]
        folders = ["Companies/Snapp"]
        order = 6

        [areas.jobs]
        name = "Job search"
        tasks = ["Tasks/Interviews.md"]
        jobs = true
        icon = "briefcase"
        color = "green"
        order = 7

        [areas.personal]
        name = "Personal"
        tasks = ["Tasks/Personal.md", "Tasks/Loans.md", "Tasks/Shopping.md"]
        icon = "house"
        color = "pink"
        order = 8

        """

    /// The tasks of test 17.
    static let seventeen = [
        "- [ ] A 📅 2026-11-28", "- [ ] B ⏳ 2026-12-01", "- [/] C", "- [/] D ⏳ 2026-11-25", "- [ ] E ⏳ 2026-11-27",
        "- [w] F [waiting:: Arian] ⏳ 2026-11-20", "- [ ] G [reason:: visa first] ⏳ 2026-11-26", "- [ ] H 📅 2026-12-03",
        "- [w] I ⏳ 2026-12-10", "- [ ] J",
    ]

    let statuses = WorkItemFieldsTests.statuses

    func vault(_ files: [String: String]) throws -> (root: URL, index: VaultIndex) {
        let root = try WorkItemFieldsTests.vault(files)
        return (root, WorkItemFieldsTests.index(root))
    }

    func tasks(_ lines: [String], path: String) -> [VaultTask] {
        NoteParser.parse(lines.joined(separator: "\n") + "\n").tasks.map { VaultTask(path: path, task: $0) }
    }

    // MARK: Areas and the focus

    @Test func areasAreReadFromTheSettings() throws {
        let areas = Areas(vault: """
            [areas.hatchup]
            name = "HatchUp"
            tasks = ["Tasks/HatchUp.md"]
            folders = ["/Companies/Hatchup/"]
            color = "teal"
            order = 2

            [areas.jobs]
            jobs = true
            order = 1
            """)
        #expect(areas.ids == ["jobs", "hatchup"])
        #expect(areas.area("hatchup")?.folders == ["Companies/Hatchup"])
        #expect(areas.area("hatchup")?.color == "grey")
        #expect(areas.area("jobs")?.name == "jobs")
        for none in ["[areas.\"Avee Health\"]\ntasks = [\"Tasks/Avee Health.md\"]\n", "[areas.empty]\nname = \"Empty\"\n", "[areas.root]\nfolders = [\"\"]\n", ""] {
            #expect(Areas(vault: none).isEmpty, "\(none)")
        }
        #expect(Areas(vault: "[areas.\"Avee Health\"]\ntasks = [\"x.md\"]\n").ignored == [.badId("Avee Health")])
        // An area whose note is not there yet is an area with nothing open.
        let (root, index) = try vault(["Tasks/Other.md": "- [ ] x\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let bitbarg = Areas(vault: "[areas.bitbarg]\ntasks = [\"Tasks/Nope.md\"]\n")
        #expect(bitbarg.ids == ["bitbarg"])
        let counts = bitbarg.openCounts(index.tasks, jobs: JobNotes(index: index), statuses: statuses)
        #expect(counts.areas["bitbarg"] == nil && counts.none == 1)
        #expect(bitbarg.problems(files: index.files).map(\.description) == ["area bitbarg: no note Tasks/Nope.md"])
        // Areas are the shared section's only.
        #expect(Areas(vault: "[macos.areas.x]\ntasks = [\"Tasks/X.md\"]\n").isEmpty)
        // A value of the wrong type is the default.
        let odd = try #require(Areas(vault: "[areas.a]\njobs = \"yes\"\ntasks = [\"a.md\"]\norder = 5000\nname = \"  \"\ncolor = \"Pink\"\n").list.first)
        #expect(odd.jobs == false && odd.order == 0 && odd.name == "a" && odd.color == "pink")
    }

    @Test func aNoteBelongsToItsTaskFileThenItsFolder() {
        let areas = Areas(vault: Self.vaultAreas), jobs = JobNotes()
        #expect(areas.area(of: "Tasks/HatchUp.md", jobs: jobs)?.id == "hatchup")
        #expect(areas.area(of: "Companies/Hatchup/Bayat Staff Panel.md", jobs: jobs)?.id == "hatchup")
        #expect(areas.area(of: "tasks/snapp!.md", jobs: jobs)?.id == "snapp")
        for none in ["Companies/HatchupX/a.md", "Tasks/Teaching.md", "Tasks/Elaheh Interviews.md"] {
            #expect(areas.area(of: none, jobs: jobs) == nil, "\(none)")
        }
        #expect(areas.area(of: "Tasks/Loans.md", jobs: jobs)?.id == "personal")
    }

    @Test func theJobSearchTakesApplicationsAndTheirFolders() throws {
        let (root, index) = try vault([
            "Companies/Langfuse/Langfuse.md": "---\njob_stage: rejected\n---\n", "Companies/Langfuse/Interview Preparation.md": "# Prep\n",
            "Companies/Acme.md": "---\njob_stage: applied\n---\n", "Companies/Other.md": "# Other\n",
            "Companies/Snapp/Snapp.md": "---\njob_stage: applied\n---\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: Self.vaultAreas)
        #expect(areas.area(of: "Companies/Langfuse/Langfuse.md", index: index)?.id == "jobs")
        #expect(areas.area(of: "Companies/Langfuse/Interview Preparation.md", index: index)?.id == "jobs")
        #expect(areas.area(of: "Companies/Acme.md", index: index)?.id == "jobs")
        #expect(areas.area(of: "Companies/Other.md", index: index) == nil)
        #expect(areas.area(of: "Companies/Snapp/Snapp.md", index: index)?.id == "snapp")
    }

    @Test func theMostSpecificFolderWins() {
        let areas = Areas(vault: "[areas.a]\nfolders = [\"Companies\"]\n\n[areas.b]\nfolders = [\"Companies/Snapp\"]\n")
        #expect(areas.area(of: "Companies/Snapp/x.md", jobs: JobNotes())?.id == "b")
        #expect(areas.area(of: "Companies/Baly/x.md", jobs: JobNotes())?.id == "a")
        let tasks = Areas(vault: "[areas.a]\nfolders = [\"Companies\"]\ntasks = [\"Companies/Snapp/Tasks.md\"]\n\n[areas.b]\nfolders = [\"Companies/Snapp\"]\n")
        #expect(tasks.area(of: "Companies/Snapp/Tasks.md", jobs: JobNotes())?.id == "a")
        let shared = Areas(vault: "[areas.a]\ntasks = [\"Tasks/X.md\"]\norder = 1\n\n[areas.b]\ntasks = [\"Tasks/X.md\"]\norder = 2\n")
        #expect(shared.area(of: "Tasks/X.md", jobs: JobNotes())?.id == "a")
        #expect(shared.problems(files: ["Tasks/X.md"]) == [.shared(path: "Tasks/X.md", first: "a", second: "b")])
    }

    @Test func aTaskIsInItsNotesArea() throws {
        let (root, index) = try vault(["Tasks/HatchUp.md": "- [ ] T [epic:: [[Personal Epic]]]\n", "Personal/Personal Epic.md": "---\ntype: epic\n---\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: "[areas.hatchup]\ntasks = [\"Tasks/HatchUp.md\"]\n\n[areas.personal]\nfolders = [\"Personal\"]\n")
        let jobs = JobNotes(index: index)
        #expect(areas.narrowed(index.tasks, to: .area("hatchup"), jobs: jobs).map(\.path) == ["Tasks/HatchUp.md"])
        #expect(areas.area(of: "Personal/Personal Epic.md", jobs: jobs)?.id == "personal")
    }

    @Test func theFocusNarrowsTasks() throws {
        let (root, index) = try vault(["Tasks/HatchUp.md": "- [ ] h\n", "Tasks/Personal.md": "- [ ] p\n", "Tasks/Teaching.md": "- [ ] t\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: Self.vaultAreas), jobs = JobNotes(index: index)
        let texts = { (scope: AreaScope?) in areas.narrowed(index.tasks, to: scope, jobs: jobs).map(\.task.text).sorted() }
        #expect(texts(.area("hatchup")) == ["h"])
        #expect(texts(AreaScope.none) == ["t"])
        #expect(texts(nil) == ["h", "p", "t"])
        // Ready and Waiting narrow the same.
        let work = WorkItems(index: index, statuses: statuses)
        let keep = { (path: String) in areas.holds(path, in: .area("hatchup"), jobs: jobs) }
        #expect(work.ready(today: today, within: keep).flatMap { $0.tasks.map { work.tasks[$0].task.text } } == ["h"])
        let counts = areas.openCounts(index.tasks, jobs: jobs, statuses: statuses)
        #expect(counts.areas["hatchup"] == 1 && counts.areas["personal"] == 1 && counts.none == 1)
    }

    @Test func aForgottenAreaClearsTheFocus() {
        let areas = Areas(vault: Self.vaultAreas)
        #expect(areas.kept("bayat") == nil)
        #expect(areas.kept("hatchup") == .area("hatchup"))
        #expect(areas.kept("none") == AreaScope.none)
        #expect(Areas(vault: "").kept("hatchup") == nil)
        #expect(areas.scope("HatchUp") == .area("hatchup") && areas.scope("avee health") == .area("avee") && areas.scope("nope") == nil)
        #expect(areas.name(of: .none) == "No area")
    }

    // MARK: The counts

    @Test func eachPlaceCountsWhatItsRowSays() throws {
        let (root, index) = try vault(["Tasks/HatchUp.md": RedesignTests.hatchup])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: "[areas.hatchup]\ntasks = [\"Tasks/HatchUp.md\"]\n")
        #expect(areas.openCounts(index.tasks, jobs: JobNotes(index: index), statuses: statuses).areas["hatchup"] == 6)
    }

    @Test func theFocusNarrowsTheWorkCounts() throws {
        let (root, index) = try vault(["Scratchpad.md": RedesignTests.inbox, "Tasks/HatchUp.md": RedesignTests.hatchup, "Tasks/Baly.md": "- [ ] z 📅 2026-12-01\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: "[areas.hatchup]\ntasks = [\"Tasks/HatchUp.md\"]\n\n[areas.baly]\ntasks = [\"Tasks/Baly.md\"]\n")
        let jobs = JobNotes(index: index)
        func todayCount(_ scope: AreaScope?) -> Int {
            let groups = TaskLists.groups(areas.narrowed(index.tasks, to: scope, jobs: jobs), today: today, statuses: statuses)
            return groups.overdue.count + groups.today.count
        }
        #expect(todayCount(nil) == 3)
        #expect(todayCount(.area("hatchup")) == 2)
        #expect(areas.openCounts(index.tasks, jobs: jobs, statuses: statuses).areas["baly"] == 1)
        #expect(Inbox.items(RedesignTests.inbox).count == 3)
    }

    @Test func theInboxListsItsItemsAndOpensTheNote() {
        let groups = Inbox.grouped(RedesignTests.inbox)
        #expect(groups.count == 1 && groups[0].heading == "2026-11-30")
        #expect(groups[0].items.map(\.shown) == ["Call the bank about the card", "Book the dentist", "A loose paragraph."])
        #expect(groups[0].items[1].line == 4)
        #expect(Inbox.grouped("## A\n\n- one\n\n## B\n\n- two\n").map(\.heading) == ["B", "A"])
    }

    // MARK: Today

    func counts(_ groups: TaskLists.Groups, timeline: Bool, jobs: Bool) -> TodayLayout.Counts {
        var counts = TodayLayout.Counts(groups)
        counts.timeline = timeline
        counts.jobs = jobs
        return counts
    }

    @Test func theShortTodayHasItsPartsInOrder() {
        let busy = TaskLists.groups(tasks(["- [ ] a 📅 2026-11-20", "- [ ] b 📅 2026-11-21", "- [ ] c ⏳ 2026-11-22"], path: "a.md"), today: today, statuses: statuses)
        #expect(TodayLayout.sections(counts(busy, timeline: true, jobs: true)) == [.timeline, .doToday, .jobs, .slippedWaiting, .links])
        let calm = TaskLists.Groups()
        #expect(TodayLayout.sections(counts(calm, timeline: true, jobs: true)) == [.timeline, .calm, .jobs, .links])
        #expect(TodayLayout.sections(counts(calm, timeline: false, jobs: true)) == [.meetings, .calm, .jobs, .links])
        #expect(TodayLayout.sections(counts(busy, timeline: true, jobs: false)) == [.timeline, .doToday, .slippedWaiting, .links])
        // The full layout is macOS 0.32.2's order for the same counts.
        #expect(TodayLayout.sections(counts(busy, timeline: true, jobs: true), layout: .full) == [.timeline, .overdue, .slipped, .jobs, .review])
        var noCalendar = counts(calm, timeline: false, jobs: false)
        noCalendar.calendar = false
        #expect(TodayLayout.sections(noCalendar) == [.calm, .links])
    }

    @Test func doTodayListsEachTaskOnce() {
        let groups = TaskLists.groups(tasks(Self.seventeen, path: "Tasks/Personal.md"), today: today, statuses: statuses)
        let listed = groups.doToday(today: today)
        #expect(listed.map(\.task.task.text) == ["A", "B", "D", "C"])
        #expect(listed.first?.part.mark == "3d late")
        #expect(groups.slipped.map(\.task.text) == ["E"])
        #expect(groups.waitingByWho.map { "\($0.who): \($0.tasks.map(\.task.text).joined())" } == ["Arian: F", "Someone: G"])
        #expect(!(listed.map(\.task) + groups.slipped + groups.waiting).contains { ["H", "I", "J"].contains($0.task.text) })
        let chips = TodayLayout.chips(inProgress: groups.inProgressOnly.count, slipped: groups.slipped.count, waiting: groups.waiting.count, cards: 0)
        #expect(chips.map(\.text) == ["2 in progress", "1 slipped", "2 waiting"])
        #expect(TodayLayout.chips(inProgress: 0, slipped: 0, waiting: 0, cards: 1).map(\.text) == ["1 card due"])
    }

    /// Slipped and waiting's groups show five rows before `Show all N`, Do today fifty, as Linux's `SHOWN`.
    @Test func aListShowsItsFirstRowsUntilShowAll() {
        let rows = Array(0..<60)
        #expect(TodayLayout.firstRows(rows, whole: false) == (Array(0..<5), 55))
        #expect(TodayLayout.firstRows(rows, whole: false, shown: TodayLayout.doTodayShown) == (Array(0..<50), 10))
        #expect(TodayLayout.firstRows(rows, whole: true, shown: TodayLayout.doTodayShown) == (rows, 0))
        #expect(TodayLayout.firstRows(Array(0..<50), whole: false, shown: TodayLayout.doTodayShown) == (Array(0..<50), 0))
    }

    @Test func theFocusNarrowsToday() throws {
        let (root, index) = try vault([
            "Tasks/Personal.md": Self.seventeen.joined(separator: "\n") + "\n", "Tasks/HatchUp.md": "- [ ] K 📅 2026-12-01\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: Self.vaultAreas), jobs = JobNotes(index: index)
        let groups = TaskLists.groups(areas.narrowed(index.tasks, to: .area("hatchup"), jobs: jobs), today: today, statuses: statuses)
        #expect(groups.doTodayTasks(today: today).map(\.task.text) == ["K"])
        #expect(groups.slipped.isEmpty && groups.waiting.isEmpty)
        #expect(!TodayLayout.showsJobs(focus: .area("hatchup"), jobsArea: areas.jobsArea?.id))
        #expect(TodayLayout.showsJobs(focus: .area("jobs"), jobsArea: areas.jobsArea?.id))
        #expect(TodayLayout.showsJobs(focus: nil, jobsArea: areas.jobsArea?.id))
        #expect(!TodayLayout.showsJobs(focus: AreaScope.none, jobsArea: areas.jobsArea?.id))
    }

    @Test func theJobPartSaysWhenNothingIsBooked() throws {
        let now = LocalTime(day: today, seconds: 9 * 3600)
        let (root, index) = try vault(["Companies/Acme/Acme.md": "---\njob_stage: interviewing\njob_next: 2026-11-10T15:30\n---\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TodayLayout.jobPart(JobSearch(index: index), now: now) == .nothingBooked)
        let (ahead, aheadIndex) = try vault([
            "Companies/Acme/Acme.md": "---\njob_stage: interviewing\njob_next: 2026-11-10T15:30\n---\n",
            "Companies/Globex/Globex.md": "---\njob_stage: screening\njob_next: 2026-12-09T14:00\n---\n",
        ])
        defer { try? FileManager.default.removeItem(at: ahead) }
        guard case .next(let application, let more)? = TodayLayout.jobPart(JobSearch(index: aheadIndex), now: now) else {
            Issue.record("no event")
            return
        }
        #expect(application.company == "Globex" && more == 0)
        #expect(TodayLayout.jobPart(JobSearch(index: VaultIndex()), now: now) == nil)
    }

    @Test func theLinksNameTheNewestReview() throws {
        let files = ["Reviews/2026-11-14 to 2026-11-20.md", "Reviews/2026-11-21 to 2026-11-27.md", "Notes.md"]
        let newest = try #require(WeeklyReview.newest(in: files))
        #expect(newest == "Reviews/2026-11-21 to 2026-11-27.md")
        let span = try #require(WeeklyReview.span(ofPath: newest))
        #expect(TodayLayout.reviewLink(from: span.from, to: span.to) == "Weekly review · 21 to 27 Nov")
        #expect(TodayLayout.reviewLink(from: Day(year: 2026, month: 11, day: 28), to: Day(year: 2026, month: 12, day: 4)) == "Weekly review · 28 Nov to 4 Dec")
        #expect(WeeklyReview.newest(in: ["Notes.md"]) == nil)
        let link = TodayLayout.holidayLink([(Day(year: 2026, month: 12, day: 6), "Constitution Day"), (Day(year: 2026, month: 12, day: 8), "Immaculate Conception")])
        #expect(link == "Next holiday: Constitution Day, Sun 6 Dec +1")
        #expect(TodayLayout.holidayLink([]) == nil)
    }

    @Test func theLayoutIsTheSetting() {
        func layout(_ text: String) -> TodayLayout.Layout {
            TodayLayout.Layout(setting: ResolvedSettings.resolved(vault: text, computer: "").string("today.layout"))
        }
        #expect(layout("[today]\nlayout = \"full\"\n") == .full)
        for short in ["[today]\nlayout = \"Full\"\n", "[today]\nlayout = \"compact\"\n", ""] { #expect(layout(short) == .short, "\(short)") }
    }

    // MARK: Empty states

    @Test func theFocusSaysWhatItHides() throws {
        let (root, index) = try vault(["Tasks/Personal.md": "- [ ] p\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: Self.vaultAreas), jobs = JobNotes(index: index)
        let work = WorkItems(index: index, statuses: statuses)
        let narrowed = work.ready(today: today) { areas.holds($0, in: .area("hatchup"), jobs: jobs) }
        #expect(narrowed.isEmpty && !work.ready(today: today).isEmpty)
        let state = EmptyStates.narrowed("HatchUp", icon: "ready")
        #expect(state.title == "Nothing in HatchUp" && state.line == "The focus shows HatchUp only." && state.action == .clearFocus)
        let updates = EmptyStates.updates()
        #expect(updates.title == "All read" && updates.line == "No note changed since you last read it." && updates.action == nil)
        #expect(EmptyStates.settingsSearch(" zzz ").title == "No setting matches “zzz”")
        #expect(EmptyStates.settingsSearch("zzz").action == .openDaftarToml)
    }

    // MARK: Undo

    @Test func eachEditSaysWhatItDid() throws {
        let epic = "---\ntype: epic\nstatus: active\n---\n# Pathinnova\n"
        let moved = try #require(EditUndo.receipt(path: "Pathinnova.md", old: epic, new: epic.replacingOccurrences(of: "active", with: "done"),
                                                  what: .epicMove(epic: "Pathinnova", status: "Done"), today: today))
        #expect(moved.said == "Moved Pathinnova to Done." && moved.action == "Move Epic")
        #expect(try EditUndo.reverted(epic.replacingOccurrences(of: "active", with: "done"), moved) == epic)
        let job = "---\njob_stage: applied\n---\n# Perk\n"
        let staged = try #require(EditUndo.receipt(path: "Companies/Perk/Perk.md", old: job, new: job.replacingOccurrences(of: "applied", with: "screening"),
                                                   what: .jobMove(company: "Perk", stage: "Screening"), today: today))
        #expect(staged.said == "Moved Perk to Screening." && staged.action == "Move Application")
        // A move and a rename, and a trash, say what they did.
        #expect(MoveUndo.words(from: "A.md", to: "Folder/A.md", folder: false, notes: 1) == ("Moved A to Folder. 1 note's links follow.", "Move Note"))
        #expect(MoveUndo.words(from: "A.md", to: "Folder/A.md", folder: false, notes: 2).said == "Moved A to Folder. 2 notes' links follow.")
        #expect(MoveUndo.words(from: "Folder/A.md", to: "Folder/B.md", folder: false, notes: 0) == ("Renamed A to B.", "Rename Note"))
        #expect(MoveUndo.words(from: "Old", to: "New", folder: true, notes: 0) == ("Renamed Old to New.", "Rename Folder"))
        #expect(TrashUndo.words("Plan.md", links: 2) == "Moved Plan to the Trash. 2 notes link here; their links show as missing.")
        #expect(TrashUndo.refusal("Plan.md", taken: true) == "Plan.md is there again; nothing was undone.")
    }

    @Test func aMoveIsRefusedWhenAnythingChangedSince() {
        let move = MoveUndo(moves: ["A.md": "Folder/A.md"], touched: ["B.md": (before: "[[A]]\n", after: "[[Folder/A]]\n")], folder: nil, said: "", action: "Move Note")
        var files: Set<String> = ["Folder/A.md", "B.md"]
        var texts = ["B.md": "[[Folder/A]]\n"]
        #expect(move.refusal(exists: files.contains, text: { texts[$0] }) == nil)
        texts["B.md"] = "[[Folder/A]] and more\n"
        #expect(move.refusal(exists: files.contains, text: { texts[$0] }) == "B changed since; nothing was undone.")
        texts["B.md"] = "[[Folder/A]]\n"
        files.insert("A.md")
        #expect(move.refusal(exists: files.contains, text: { texts[$0] }) == "A could not go back: A.md is taken; nothing was undone.")
        #expect(move.reversed == ["Folder/A.md": "A.md"])
        // A change of case only: on a disk that folds case the old name is the file itself.
        let renamed = MoveUndo(moves: ["a.md": "A.md"], touched: [:], folder: nil, said: "", action: "Rename Note")
        #expect(renamed.refusal(exists: { $0.lowercased() == "a.md" }, text: { _ in nil }) == nil)
        // A folder: gone from its new place, or its old place taken.
        let folder = MoveUndo(moves: ["Old/x.md": "New/x.md"], touched: [:], folder: ("Old", "New"), said: "", action: "Rename Folder")
        #expect(folder.refusal(exists: ["New", "New/x.md"].contains, text: { _ in nil }) == nil)
        #expect(folder.refusal(exists: ["New/x.md"].contains, text: { _ in nil }) == "New is not there any more; nothing was undone.")
        #expect(folder.refusal(exists: ["Old", "New", "New/x.md"].contains, text: { _ in nil }) == "New could not go back: Old is taken; nothing was undone.")
    }

    // MARK: Settings by group

    @Test func everyTemplateKeyHasARowOrAReason() {
        #expect(SettingsPanes.missing(in: ConfigFile.template) == [])
        for key in ["sidebar.hidden", "sidebar.tags_folded", "today.layout", "areas.hatchup.name", "tasks.statuses.waiting.symbol"] {
            #expect(SettingsPanes.row(of: key) != nil, "\(key)")
        }
        #expect(SettingsPanes.missing(in: "[editor]\nsparkle = true\n") == ["editor.sparkle"])
    }

    @Test func aSettingIsFoundByTitleSectionKeyOrAlias() throws {
        let keys = { (query: String) in SettingsPanes.find(query).map(\.key) }
        #expect(keys("dark").contains("appearance.theme") && keys("dark").contains("appearance.dark_palette"))
        #expect(keys("sync interval") == ["git.sync_interval"])
        #expect(keys("font size").contains("appearance.text_size"))
        #expect(keys("inbox").contains("scratchpad.note"))
        #expect(keys("hide").contains("sidebar.hidden"))
        #expect(keys("zzz").isEmpty)
        let sync = keys("Sync")
        for key in ["git.sync_interval", "git.pull_on_launch", "git.name", "git.email"] { #expect(sync.contains(key), "\(key)") }
        let positions = sync.compactMap { key in SettingsPanes.rows.firstIndex { $0.key == key } }
        #expect(positions == positions.sorted())
        let zoom = SettingsPanes.find("zoom")
        #expect(zoom.map(\.key) == ["appearance.text_size"])
        #expect(zoom.first?.place == "Appearance › Text")
    }

    @Test func everySectionHasATitle() {
        #expect(SettingsPanes.rows.allSatisfy { !$0.section.isEmpty && !$0.title.isEmpty })
    }

    @Test func theGroupsComeInOrder() {
        let groups = SettingsPanes.pages.map(\.page.group)
        let first = groups.firstIndex(of: .vault) ?? 0
        #expect(first > 0 && groups[..<first].allSatisfy { $0 == .app } && groups[first...].allSatisfy { $0 == .vault })
        var last = 0
        for row in SettingsPanes.rows {
            let at = SettingsPanes.Page.allCases.firstIndex(of: row.page)!
            #expect(at >= last, "\(row.key)")
            last = at
        }
    }

    @Test func theMarkSaysWhereTheValueComesFrom() {
        let vault = "[appearance]\ntheme = \"dark\"\n"
        #expect(SettingsPanes.Mark.of("appearance.theme", .resolved(vault: vault, computer: "")) == .fromVault)
        #expect(SettingsPanes.Mark.of("appearance.theme", .resolved(vault: vault, computer: "vault_settings = [\"appearance.theme\"]\n")) == .keptOnDevice)
        #expect(SettingsPanes.Mark.of("terminal.shell", .resolved(vault: "", computer: "")) == .deviceOnly)
        #expect(SettingsPanes.Mark.of("vault", .resolved(vault: "", computer: "")) == .deviceOnly)
        #expect(SettingsPanes.Mark.of("okf.actor", .resolved(vault: "", computer: "")) == .deviceOnly)
        #expect(SettingsPanes.Mark.of("git.sync_interval", .resolved(vault: "", computer: "")) == nil)
    }

    @Test func theVaultHeaderSaysWhereItIsKept() {
        #expect(SettingsPanes.vaultHeader(name: "org", readOnly: false, hasFile: true) == "Kept in org/.daftar.toml and shared with your other devices at the next sync.")
        #expect(SettingsPanes.vaultHeader(name: "org", readOnly: true, hasFile: true) == "Read from org/.daftar.toml; this clone does not write it.")
        #expect(SettingsPanes.vaultHeader(name: "org", readOnly: false, hasFile: false) == "org has no .daftar.toml yet; the first change makes it.")
    }

    @Test func aListedRowShowsWhatTheFileWrites() throws {
        let areas = try #require(SettingsPanes.row(of: "areas"))
        #expect(SettingsPanes.listedValue(areas, vault: "[areas.x]\ntasks = [\"a.md\"]\n[other]\nk = 1\n") == ["areas.x.tasks = [\"a.md\"]"])
        let vault = "[git]\nsync_interval = 5\n\n[areas.x]\ntasks = [\"a.md\"]\n"
        #expect(SettingsPanes.line(of: "areas", in: vault) == 4)
        #expect(SettingsPanes.line(of: "git.sync_interval", in: vault) == 1)
        #expect(SettingsPanes.line(of: "work", in: vault) == nil)
    }

    // MARK: Queries

    @Test func theQueryKnowsAreas() throws {
        let (root, index) = try vault(["Tasks/HatchUp.md": "- [ ] h\n", "Tasks/Personal.md": "- [ ] p\n", "Tasks/Teaching.md": "- [ ] t\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let areas = Areas(vault: Self.vaultAreas)
        func run(_ source: String) -> TaskQueryAnswer { TaskQueryAnswer(source, in: "Q.md", index: index, today: today, areas: areas) }
        #expect(run("area is hatchup").rows.map(\.text) == ["h"])
        #expect(run("area is not none").rows.map(\.text).sorted() == ["h", "p"])
        #expect(run("area is Personal").rows.map(\.text) == ["p"])
        #expect(run("group by area").rows.map { $0.groups.first ?? "" } == ["HatchUp", "Personal", "No area"])
        // The expression's task.area: the id, or null for No area.
        #expect(run("filter by function task.area === 'hatchup'").rows.map(\.text) == ["h"])
        #expect(run("filter by function task.area === null").rows.map(\.text) == ["t"])
    }

    // MARK: Robustness

    @Test func madeUpAreasNeverFail() {
        let areas = Areas(vault: "[areas.a]\nfolders = [\"/\", \"a//b\", \"\"]\ntasks = [\" \"]\n[areas.\"\"]\ntasks = [\"x\"]\n[areas]\nx = 1\n")
        for path in ["", "/", "a", "a/b/c.md", "a//b/c.md", "🌱/x.md"] {
            #expect(areas.area(of: path, jobs: JobNotes()).map { areas.ids.contains($0.id) } ?? true)
        }
        let groups = TaskLists.groups(tasks(Self.seventeen + ["- [ ] K 📅 nope", "- [-] L 📅 2026-11-01"], path: "x.md"), today: today, statuses: statuses)
        let parts = groups.doTodayTasks(today: today).map(\.id) + groups.slipped.map(\.id) + groups.waiting.map(\.id)
        #expect(Set(parts).count == parts.count)
    }
}
