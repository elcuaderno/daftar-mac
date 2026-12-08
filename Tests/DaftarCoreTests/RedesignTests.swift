import Foundation
import Testing

@testable import DaftarCore

/// The redesign's rules in the core (`docs/specs/redesign.md` in
/// daftar-linux): the places and their counts, Upcoming, the page header's
/// summary and the empty states' words, the spec's tests 9, 10, 12, 13, 15,
/// 23 to 25 and 40 to 47, by name. Today is 2026-12-01, a Tuesday.
@Suite struct RedesignTests {
    let today = Day(year: 2026, month: 12, day: 1)

    func tasks(_ lines: [String], path: String = "Tasks/Personal.md") -> [VaultTask] {
        NoteParser.parse(lines.joined(separator: "\n") + "\n").tasks.map { VaultTask(path: path, task: $0) }
    }

    func day(_ text: String) -> Day { Day(text)! }

    // MARK: The places

    @Test func thePlacesAreInTheirOrder() {
        let ids = { (sections: [(section: Place.Section, places: [Place])]) in sections.flatMap { $0.places.map(\.id) } }
        #expect(ids(SidebarRows().sections(areas: ["hatchup", "personal"])) == [
            "inbox", "today", "upcoming", "tasks", "job-search", "review", "area:hatchup", "area:personal", "area:none",
            "bookmarks", "updates", "files", "tags",
        ])
        // A vault with no areas has no Areas section.
        #expect(SidebarRows().sections().map(\.section) == [.now, .work, .notes])
        #expect(TaskView.allCases.map(\.id) == ["ready", "waiting", "board", "epics"])
    }

    @Test func aHiddenRowStaysHiddenAndAnEmptySectionGoes() {
        func rows(_ text: String) -> SidebarRows { SidebarRows(settings: .resolved(vault: text, computer: "")) }
        func places(_ rows: SidebarRows, _ section: Place.Section) -> [String]? {
            rows.sections(areas: ["baly"]).first { $0.section == section }?.places.map(\.id)
        }
        let hidden = rows("[sidebar]\nhidden = [\"upcoming\", \"nope\"]\n")
        #expect(places(hidden, .now) == ["inbox", "today"])
        #expect(hidden.hidden == ["upcoming"])
        #expect(places(rows("[sidebar]\nhidden = [\"bookmarks\", \"updates\", \"files\", \"tags\"]\n"), .notes) == nil)
        #expect(places(rows("[sidebar]\nhidden = [\"Area:Baly\"]\n"), .areas) == ["area:none"])
        #expect(rows("").tagsFolded)
        #expect(!rows("[sidebar]\ntags_folded = false\n").tagsFolded)
        #expect(rows("[sidebar]\ntags_folded = \"no\"\nhidden = \"upcoming\"\n").hidden.isEmpty)
        // Hide from Sidebar and Show Hidden Places.
        #expect(SidebarRows().hiding(.upcoming, true) == ["upcoming"])
        #expect(hidden.hiding(.upcoming, false).isEmpty)
        #expect(hidden.hiddenPlaces(in: .now) == [.upcoming])
    }

    @Test func daftarLinksOpenEveryPlace() throws {
        for id in ["inbox", "today", "upcoming", "tasks", "ready", "waiting", "board", "epics", "job-search", "review", "weekly-review", "review-cards", "updates"] {
            #expect(Destination(id: id)?.id == id, "\(id)")
        }
        #expect(Destination(id: "jobs") == .jobSearch)
        #expect(Destination(id: "drill") == .reviewCards)
        #expect(Destination(id: "nope") == nil)
        #expect(Destination.unknown("nope") == "No place is called “nope”.")
        #expect(Destination.updates.notBuilt(app: "macOS") == "Updates is not in Daftar for macOS yet")
        let table = try CommandTableTests.table()
        // Wave 2 built every place on the Mac; one not built opens Today with a notice that names the app.
        #expect(Destination.allCases.filter { !$0.isBuilt(on: .mac, table) }.isEmpty)
        #expect(Destination.jobSearch.isBuilt(on: .linux, table) == false)
        #expect(Place(id: "Area:None") == .area(nil) && Place(id: "area:") == nil)
    }

    static let inbox = "## 2026-11-30\n\n- Call the bank\n    - about the card\n- Book the dentist\n\nA loose paragraph.\n\n## 2026-12-01\n"
    static let hatchup = """
        - [ ] a 📅 2026-11-30
        - [ ] b ⏳ 2026-11-28
        - [ ] c 📅 2026-12-01
        - [ ] d ⏳ 2026-12-01 📅 2026-12-05
        - [/] e
        - [w] f [waiting:: Arian]
        - [x] g ✅ 2026-11-29

        """

    func counts(_ files: [String: String], jobs: String = "") throws -> PlaceCounts {
        let root = try WorkItemFieldsTests.vault(files)
        defer { try? FileManager.default.removeItem(at: root) }
        let index = WorkItemFieldsTests.index(root)
        let work = WorkItems(index: index, statuses: WorkItemFieldsTests.statuses)
        let keys = JobKeys(settings: .resolved(vault: jobs, computer: ""))
        let groups = TaskLists.groups(index.tasks, today: today, statuses: WorkItemFieldsTests.statuses)
        return PlaceCounts(
            today: today, inbox: files[Inbox.note], groups: groups, work: work, jobs: JobSearch(index: index, keys: keys), keys: keys,
            cardsDue: 0, files: index.files, updated: 2)
    }

    @Test func eachPlaceCountsWhatItsRowSays() throws {
        let files = [
            "Scratchpad.md": Self.inbox, "Tasks/HatchUp.md": Self.hatchup, "Companies/A/A.md": "---\njob_stage: applied\n---\n",
            "Companies/B/B.md": "---\njob_stage: screening\n---\n", "Companies/C/C.md": "---\njob_stage: rejected\n---\n",
        ]
        #expect(try counts(files) == PlaceCounts(inbox: 3, today: 2, overdue: 1, tasks: 5, waiting: 1, jobSearch: 1, review: 0, reviewDot: true, updates: 2))
        #expect(try counts(files).spokenToday == "2 tasks: 1 overdue, 1 due")
        #expect(try counts(files, jobs: "[jobs]\nwaiting = [\"applied\", \"screening\"]\n").jobSearch == 0)
        let reviewed = try counts(["Tasks/HatchUp.md": Self.hatchup, "Reviews/2026-11-21 to 2026-11-27.md": "# Week\n"])
        #expect(reviewed.inbox == 0 && !reviewed.reviewDot)
    }

    /// Section 3.8: the Today row is said with its parts, "Today, 5 tasks: 2 overdue, 3 due".
    @Test func theTodayRowSaysItsOverdueAndDueApart() {
        #expect(PlaceCounts(today: 5, overdue: 2).spokenToday == "5 tasks: 2 overdue, 3 due")
        #expect(PlaceCounts(today: 2, overdue: 2).spokenToday == "2 tasks overdue")
        #expect(PlaceCounts(today: 1).spokenToday == "1 task due")
    }

    @Test func theInboxItemsAreListItemsParagraphsAndBlocks() {
        let note = "## 2026-10-29\n\n- Ask the host about a managed database\n- [ ] Plan the secret rotation\n    with dynamic keys\n- Try the charts\n\n## 2026-10-30\n\nRead the paper on queues.\nIt is about lag.\n\nTo do in the cluster:\n\n- the playbooks\n- the network policy\n\n```sh\nkubectl get pods\n```\n"
        let items = Inbox.items(note).map { "\($0.line + 1) \($0.text) \($0.heading ?? "-")" }
        #expect(items == [
            "3 Ask the host about a managed database 2026-10-29", "4 [ ] Plan the secret rotation with dynamic keys 2026-10-29",
            "6 Try the charts 2026-10-29", "10 Read the paper on queues. It is about lag. 2026-10-30",
            "13 To do in the cluster: - the playbooks - the network policy 2026-10-30", "18 ```sh kubectl get pods ``` 2026-10-30",
        ])
        // Only the first line loses its list mark, as `inbox.rs` writes an item.
        #expect(Inbox.items(Self.inbox).map(\.text) == ["Call the bank - about the card", "Book the dentist", "A loose paragraph."])
        let text = "---\ntags: [inbox]\n---\nLoose line\n\n---\n\n## Later\n* one\n\n  still one\n\n* two\r\n"
        #expect(Inbox.items(text).map { "\($0.line + 1) \($0.text) \($0.heading ?? "-")" } == ["4 Loose line -", "9 one still one Later", "13 two Later"])
        #expect(Inbox.path(nil) == "Scratchpad.md" && Inbox.path(" ") == "Scratchpad.md")
        #expect(Inbox.path("Inbox/Later") == "Inbox/Later.md" && Inbox.path("/Inbox.md/") == "Inbox.md")
    }

    // MARK: Upcoming

    @Test func upcomingIsTheNextSevenDays() {
        // The spec writes `i` with its field after the date; a date is read only at
        // the line's end (as on Linux, whose test writes the field first).
        let upcoming = Upcoming(tasks([
            "- [ ] a 📅 2026-11-30", "- [ ] b ⏳ 2026-11-28", "- [ ] c ⏳ 2026-11-25 📅 2026-12-04", "- [ ] d 📅 2026-12-01",
            "- [ ] e ⏳ 2026-12-02", "- [ ] f 📅 2026-12-08", "- [ ] g 📅 2026-12-09", "- [x] h 📅 2026-12-03 ✅ 2026-11-30",
            "- [w] i [waiting:: Arian] ⏳ 2026-12-03", "- [ ] j 🛫 2026-12-05",
        ]), today: today, statuses: WorkItemFieldsTests.statuses)
        #expect(upcoming.days.map { "\($0.day) \($0.title): \($0.tasks.map(\.task.text).joined(separator: ", "))" } == [
            "2026-12-02 Tomorrow: e", "2026-12-03 Thursday, 3 December: i", "2026-12-04 Friday, 4 December: c", "2026-12-08 Tuesday, 8 December: f",
        ])
        #expect(upcoming.count == 4)
        #expect(PageHeader.summary(.upcoming(tasks: upcoming.count)) == "4 tasks in 7 days")
        // Inside a day the due tasks come first, then by priority.
        let day = Upcoming(tasks(["- [ ] p ⏳ 2026-12-02", "- [ ] q 📅 2026-12-02", "- [ ] r 🔼 📅 2026-12-02", "- [ ] s ⏫ ⏳ 2026-12-02"]), today: today)
        #expect(day.days.first?.tasks.map(\.task.text) == ["r", "q", "s", "p"])
        #expect(Upcoming(tasks(["- [ ] Later 📅 2027-01-01", "- [ ] Undated"]), today: today).isEmpty)
        #expect(Upcoming.lastDay(today) == self.day("2026-12-08"))
    }

    // MARK: The page header

    @Test func theSummaryCountsWhatThePageShows() throws {
        let root = try WorkItemFieldsTests.vault(["T.md": "- [ ] a\n- [ ] b ⏳ 2026-12-02\n- [ ] c 🛫 2026-11-30\n- [w] d\n- [ ] e [waiting:: Arian]\n- [ ] f ⛔ g1\n- [ ] g 🆔 g1\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let work = WorkItemFieldsTests.items(root)
        #expect(PageHeader.summary(PageHeader.ready(work, today: today)) == "4 tasks to do now · in 1 note")
        #expect(PageHeader.summary(PageHeader.waiting(work)) == "2 tasks waiting · on 1 person")
        #expect(PageHeader.summary(.epics(open: 1, closed: 0)) == "1 open")
        #expect(PageHeader.summary(.jobSearch(going: 3, closed: 71, booked: 1)) == "3 going · 71 closed · 1 booked in 14 days")
        #expect(PageHeader.summary(.updates(notes: 6)) == "6 notes changed since you read them")
        #expect(PageHeader.summary(.board(open: 31, closed: 6, allClosed: false, note: nil)) == "31 open · 6 closed in 14 days")
        #expect(PageHeader.summary(.board(open: 2, closed: 1, allClosed: true, note: "Work")) == "2 open · 1 closed · in Work")
        #expect(PageHeader.summary(.inbox(items: 4, oldest: day("2026-11-23"))) == "4 items · oldest Mon 23 Nov")
        #expect(PageHeader.summary(.weeklyReview(from: day("2026-11-23"), to: day("2026-11-29"), done: 18, cancelled: 2, overdue: 3))
            == "23 Nov to 29 Nov · 18 done · 2 cancelled · 3 overdue")
        #expect(PageHeader.summary(.reviewCards(due: 7, total: 212, session: nil)) == "7 due · 212 in the vault")
        #expect(PageHeader.summary(.reviewCards(due: 7, total: 212, session: (3, 7))) == "3 of 7")
        #expect(PageHeader.summary(.review(cards: 7, done: 18)) == "7 cards due · 18 done this week")
    }

    @Test func aZeroPartIsLeftOutButTheFirst() {
        #expect(PageHeader.summary(.ready(tasks: 0, notes: 0)) == "0 tasks to do now")
        #expect(PageHeader.summary(.board(open: 3, closed: 0, allClosed: false, note: nil)) == "3 open")
        #expect(PageHeader.summary(.waiting(tasks: 0, people: 0)) == "0 tasks waiting")
    }

    @Test func oneIsSingular() {
        #expect(PageHeader.summary(.ready(tasks: 1, notes: 1)) == "1 task to do now · in 1 note")
        #expect(PageHeader.summary(.inbox(items: 1, oldest: nil)) == "1 item")
        #expect(PageHeader.summary(.today(day: today, persian: nil, meetings: 1, overdue: 0, due: 0, free: nil)) == "Tuesday 1 December · 1 meeting")
        #expect(PageHeader.summary(.updates(notes: 1)) == "1 note changed since you read it")
    }

    @Test func todaysSummaryNamesTheDay() {
        func facts(_ persian: String?, _ meetings: Int, _ free: String?) -> PageFacts {
            .today(day: today, persian: persian, meetings: meetings, overdue: 0, due: 2, free: free)
        }
        #expect(PageHeader.summary(facts(nil, 0, nil)) == "Tuesday 1 December · 2 due")
        #expect(PageHeader.summary(facts("۱۰ آذر ۱۴۰۵", 0, nil)) == "Tuesday 1 December (۱۰ آذر ۱۴۰۵) · 2 due")
        #expect(PageHeader.summary(facts(nil, 3, "3h 30m")) == "Tuesday 1 December · 3 meetings · 2 due · free 3h 30m")
    }

    // MARK: Empty states

    @Test func everyPlaceHasOneEmptyState() {
        let cases: [(EmptyState, String, String, String, EmptyAction?)] = [
            (EmptyStates.inbox(path: "Scratchpad.md", exists: true), "inbox", "Inbox zero", "Everything you captured has found its note.", .capture),
            (EmptyStates.inbox(path: "Scratchpad.md", exists: false), "inbox", "No inbox yet",
             "Capture writes to `Scratchpad.md`, and each item waits here until it moves.", .capture),
            (EmptyStates.calendarNotSynced(folder: "Calendar"), "calendar", "Calendar not synced today",
             "There is no week note for today in `Calendar/`. Daftar on the phone writes it when it syncs.", .syncNow),
            (EmptyStates.upcoming(), "upcoming", "Nothing coming up", "No open task is due or scheduled in the next 7 days.", .newTask),
            (EmptyStates.noEpics(folder: "", firstStatus: "active"), "epics", "No epics",
             "An epic is a note whose front matter has `type: epic`; its tasks name it, sit under a heading that links to it, or are in it.",
             .newEpicNote(folder: "", text: "---\ntype: epic\nstatus: active\n---\n")),
            (EmptyStates.epicsClosed(9), "epics", "Every epic is closed", "9 closed epics are folded in Closed.", .showClosed),
            (EmptyStates.jobSearch(folder: "Companies", today: today), "jobs", "No applications",
             "An application is a note with a `job_stage` property, such as `job_stage: applied`.",
             .newNote(folder: "Companies", text: "---\njob_stage: applied\njob_applied: 2026-12-01\n---\n")),
            (EmptyStates.noCards(deck: "Learning/Interview-Preparation", weeklyReview: true), "cards", "No cards",
             "A card is a heading in `Learning/Interview-Preparation`, and its section is the answer.", .openWeeklyReview),
            (EmptyStates.noCardsDue(next: day("2026-12-02"), today: today, weeklyReview: true), "cards", "No cards are due",
             "The next is due tomorrow.", .openWeeklyReview),
            (EmptyStates.cardsDone(7, next: day("2026-12-02"), today: today), "cards", "Done for now", "7 cards reviewed. The next is due tomorrow.", .close),
            (EmptyStates.firstRun(), "vault", "Choose a vault", "A vault is a folder of Markdown notes, usually a Git repository.", .openVault),
            (EmptyStates.noNotes("org"), "vault", "This vault has no notes yet", "org holds no Markdown file.", .newNote(folder: "")),
            (EmptyStates.ready(waiting: 0, next: nil, today: today), "ready", "All clear", "No task can be started today.", .showUpcoming),
            (EmptyStates.waiting(onHold: "w"), "waiting", "Nothing waiting",
             "Mark a task `[w]`, or add `[waiting:: Name]` to it, to keep track of what others owe you.", .newTask),
        ]
        for (state, icon, title, line, action) in cases {
            #expect(state.icon == icon && state.title == title && state.line == line && state.action == action, "\(title)")
        }
        #expect(EmptyStates.written(day("2026-11-30"), today: today) == "Written yesterday")
        #expect(EmptyStates.written(today, today: today) == nil)
        #expect(EmptyAction.newNote(folder: "", name: "tram pass").label == "New Note “tram pass”")
    }

    @Test func theBoardSaysWhyItIsEmpty() {
        typealias Facts = EmptyStates.BoardFacts
        let checklists = EmptyStates.board(Facts(query: "call", checklistsWouldMatch: true))
        #expect(checklists.title == "No task matches “call”" && checklists.action == .showChecklists)
        let note = EmptyStates.board(Facts(query: "call", note: "Work"))
        #expect(note.line == "In Work. Clear the filter, or look in all notes." && note.action == .showAllNotes)
        #expect(EmptyStates.board(Facts(query: "call")).action == .clearFilter)
        #expect(EmptyStates.board(Facts(note: "Work")).title == "No open tasks in Work")
        #expect(EmptyStates.board(Facts(checklistsWouldShow: true)).title == "No dated tasks")
        let closed = EmptyStates.board(Facts(anyTask: true))
        #expect(closed.title == "Nothing open" && closed.action == .newTask)
        let none = EmptyStates.board(Facts())
        #expect(none.title == "No tasks" && none.action == .newTask)
        #expect(none.line == "A task is a line like `- [ ] Call Sara 📅 2026-11-02` in any note.")
        #expect(EmptyStates.board(Facts(query: "  call  ")).title == "No task matches “call”")
    }

    @Test func waitingNamesTheVaultsOnHoldSymbol() {
        #expect(EmptyStates.waiting(onHold: "w").line.hasPrefix("Mark a task `[w]`, or add"))
        #expect(EmptyStates.waiting(onHold: nil).line.hasPrefix("Add `[waiting:: Name]` to a task"))
        #expect(EmptyStates.waiting(onHold: nil).action == .newTask)
    }

    @Test func readySaysWhenTheNextTaskStarts() throws {
        let root = try WorkItemFieldsTests.vault(["T.md": "- [w] a\n- [ ] b ⏳ 2026-12-04\n- [ ] c ⛔ x1\n- [ ] d 🆔 x1 🛫 2026-12-02\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let work = WorkItemFieldsTests.items(root)
        #expect(work.ready(today: today).isEmpty)
        let state = EmptyStates.ready(work, today: today)
        #expect(state.line == "No task can be started today. 1 waits on someone. The next starts tomorrow.")
        #expect(state.action == .showUpcoming)
        #expect(EmptyStates.ready(waiting: 2, next: nil, today: today).line == "No task can be started today. 2 wait on someone.")
    }

    @Test func todaySaysTheNextDatedTask() {
        let state = EmptyStates.doToday(tasks(["- [ ] Pay rent 📅 2026-12-03", "- [ ] File taxes ⏳ 2026-12-10"]), today: today)
        // The relative day as the Mac writes it (`RelativeDay.label`): a day of this week by its name.
        #expect(state.title == "Nothing due today" && state.line == "Next: Pay rent Thu.")
        #expect(state.action == .showUpcoming)
        #expect(EmptyStates.doToday(tasks(["- [ ] Undated", "- [x] Done 📅 2026-12-02"]), today: today).line == "No open task has a date.")
    }

    @Test func searchOffersMeaningOrANewNote() {
        let meaning = EmptyStates.search("  tram pass ", meaning: true)
        #expect(meaning.title == "No results for “tram pass”" && meaning.action == .searchByMeaning)
        let plain = EmptyStates.search("  tram pass ", meaning: false)
        #expect(plain.action == .newNote(folder: "", name: "tram pass") && plain.action?.label == "New Note “tram pass”")
    }

    @Test func calendarNotSyncedOffersSync() {
        let state = EmptyStates.calendarNotSynced(folder: "Calendar")
        #expect(state.title == "Calendar not synced today" && state.action == .syncNow)
        #expect(EmptyStates.written(day("2026-11-30"), today: today) == "Written yesterday")
    }

    @Test func aReadOnlyVaultOffersNoWrite() {
        for state in [
            EmptyStates.board(.init()), EmptyStates.noEpics(folder: "", firstStatus: "active"), EmptyStates.upcoming(),
            EmptyStates.inbox(path: "Scratchpad.md", exists: true), EmptyStates.jobSearch(folder: "", today: today), EmptyStates.noNotes("org"),
        ] {
            #expect(state.writable(false).action == nil, "\(state.title)")
        }
        #expect(EmptyStates.calendarNotSynced(folder: "Calendar").writable(false).action == .syncNow)
        #expect(EmptyStates.doToday([], today: today).writable(false).action == .showUpcoming)
        #expect(EmptyStates.upcoming().writable(true).action == .newTask)
    }
}
