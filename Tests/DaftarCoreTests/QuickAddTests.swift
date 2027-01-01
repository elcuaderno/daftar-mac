import Foundation
import Testing

@testable import DaftarCore

/// The one-line New Task (`quick-add.md` in daftar-linux's `docs/specs/`, section 5).
@Suite struct QuickAddTests {
    /// A Wednesday.
    let today = Day("2026-12-09")!
    let areas = [
        QuickAdd.Target(id: "hatchup", name: "HatchUp", path: "Tasks/HatchUp.md"),
        QuickAdd.Target(id: "job-search", name: "Job search", path: "Tasks/Interviews.md"),
    ]

    func read(_ line: String, kept: [Range<Int>] = []) -> QuickAdd.Read { QuickAdd.read(line, today: today, areas: areas, kept: kept) }

    @Test func aLineWithNothingToReadIsItsText() {
        #expect(read("  Call   Sara about the trip ") == QuickAdd.Read(text: "Call Sara about the trip"))
        #expect(read("") == QuickAdd.Read(text: ""))
        #expect(read("به سارا زنگ بزن").text == "به سارا زنگ بزن")
    }

    @Test func theProposalsExampleReadsEveryPart() {
        let read = read("Call Sara tomorrow p2 @hatchup every week")
        #expect(read.text == "Call Sara")
        #expect(read.pieces.map(\.kind) == [.scheduled, .priority, .area, .recurring])
        #expect(read.pieces.map(\.value) == ["2026-12-10", "⏫", "hatchup", "every week"])
    }

    @Test(arguments: [
        ("today", "2026-12-09"), ("tonight", "2026-12-09"), ("tmr", "2026-12-10"), ("friday", "2026-12-11"), ("wed", "2026-12-09"), ("on mon", "2026-12-14"),
        ("thurs", "2026-12-10"), ("next friday", "2026-12-18"), ("next week", "2026-12-14"), ("in 3 days", "2026-12-12"), ("in a week", "2026-12-16"),
        ("in 2 months", "2027-02-09"), ("in 1 year", "2027-12-09"), ("2027-01-05", "2027-01-05"), ("dec 20", "2026-12-20"), ("3 March", "2027-03-03"), ("SEPT 1", "2027-09-01"),
    ])
    func daysAreReadFromToday(words: String, day: String) {
        #expect(read("x \(words)").value(.scheduled) == day)
        #expect(read("x \(words)").text == "x")
    }

    @Test func dueAndByWriteTheDueDate() {
        let rent = read("Pay rent due friday")
        #expect(rent.text == "Pay rent" && rent.value(.due) == "2026-12-11" && rent.value(.scheduled) == nil)
        #expect(read("Send it by dec 31").value(.due) == "2026-12-31")
        #expect(read("Find what is due") == QuickAdd.Read(text: "Find what is due"))
    }

    @Test func aRuleWithNoDateStartsOnItsFirstDay() {
        #expect(read("Water plants daily").value(.recurring) == "every day")
        #expect(read("Water plants daily").value(.scheduled) == "2026-12-09")
        #expect(read("Standup every monday").value(.recurring) == "every monday")
        #expect(read("Standup every monday").value(.scheduled) == "2026-12-14")
        #expect(read("Rent every 2 weeks").value(.recurring) == "every 2 weeks")
        #expect(read("Gym every weekday").value(.recurring) == "every weekday")
        #expect(read("Review every week friday").value(.scheduled) == "2026-12-11")
        #expect(read("Rent every month due friday").value(.scheduled) == nil)
    }

    @Test func onlyTheFirstOfEachKindIsRead() {
        let read = read("Move friday meeting to monday p1 p3")
        #expect(read.value(.scheduled) == "2026-12-11" && read.value(.priority) == "🔺")
        #expect(read.text == "Move meeting to monday p3")
    }

    @Test func anAreaIsNamedByItsIdOrName() {
        #expect(read("Prep @JobSearch").value(.area) == "job-search")
        #expect(read("Prep @job-search").value(.area) == "job-search")
        #expect(read("Mail @nobody").text == "Mail @nobody")
        #expect(read("Mail sara@example.com").text == "Mail sara@example.com")
    }

    @Test func aChipTurnedOffKeepsItsWords() throws {
        var kept = QuickAdd.Kept()
        let line = "Plan the monday meeting"
        kept.keep(try #require(read(line).pieces.first), in: line)
        #expect(read(line, kept: kept.ranges(in: line)) == QuickAdd.Read(text: line))
        // While the line grows, and not once other words are there.
        let longer = line + " notes"
        #expect(read(longer, kept: kept.ranges(in: longer)).pieces.isEmpty)
        #expect(kept.ranges(in: "Plan it for monday").isEmpty)
        // All of its words, so the friday of "due friday" is no other date.
        let rent = "Pay rent due friday"
        kept.keep(try #require(read(rent).pieces.first), in: rent)
        #expect(read(rent, kept: kept.ranges(in: rent)) == QuickAdd.Read(text: rent))
    }

    @Test(arguments: ["Read in 2 parts", "Call 31 feb", "Write every word", "Meet in 0 days", "Buy p6 paper", "Wait on Sara", "Do the next thing"])
    func wordsThatAreNotDaysStayText(line: String) {
        #expect(read(line) == QuickAdd.Read(text: line))
    }

    @Test(arguments: ["Read [[Plan today now]]", "Run `at tomorrow now`", "See [the friday \\[x\\] list](https://example.com/a)", "Ask [waiting:: Sara on monday]", "Call 📅 2027-01-05", "Water 🔁 every monday ⏳ 2027-01-04"])
    func linksCodeFieldsAndTypedSignifiersStayText(line: String) {
        #expect(read(line) == QuickAdd.Read(text: line))
    }

    @Test func wordsBesideALinkAreRead() {
        let read = read("Read [[Plan today now]] tomorrow p1 ➕ 2026-12-01")
        #expect(read.text == "Read [[Plan today now]] ➕ 2026-12-01")
        #expect(read.value(.scheduled) == "2026-12-10" && read.value(.priority) == "🔺")
    }

    @Test func anAreaWithNoTaskNoteIsNotOffered() {
        let list = [Area(id: "a", tasks: ["Tasks/Gone.md", "tasks/a.md"]), Area(id: "shop", tasks: ["Tasks/Shopping.md"]), Area(id: "none", tasks: [])]
        let targets = QuickAdd.targets(list, files: ["Tasks/A.md", "Tasks/Shopping.md"], except: "Tasks/Shopping.md")
        #expect(targets.map(\.id) == ["a"] && targets.map(\.path) == ["Tasks/A.md"])
    }

    // MARK: The form

    struct State {
        var form: QuickAdd.Form
        var fields: TaskFields
        var path = "Tasks/Work.md"
        var heading: Int? = 4
    }

    func state(days: Int = 0) -> State {
        let fields = TaskFields.new(today: today, scheduled: days)
        return State(form: QuickAdd.Form(fields: fields, path: "Tasks/Work.md", headingLine: 4), fields: fields)
    }

    func settle(_ state: inout State, _ line: String? = nil) {
        if let line { state.fields.text = line }
        state.form.settle(&state.fields, path: &state.path, headingLine: &state.heading, today: today, areas: areas)
    }

    func written(_ state: State) -> String? { state.form.task(state.fields, today: today, areas: areas).flatMap(TaskLine.written) }

    @Test func theLineWrittenIsOneTheTasksPluginReads() {
        var form = state()
        settle(&form, "Call Sara tomorrow p2 every week")
        #expect(written(form) == "- [ ] Call Sara ⏫ 🔁 every week ➕ 2026-12-09 ⏳ 2026-12-10")
    }

    @Test func quickAddWritesWhatItShows() {
        var form = state(days: 3)
        settle(&form, "Call Sara tomorrow p2 @hatchup every week")
        #expect(form.path == "Tasks/HatchUp.md" && form.heading == nil)
        #expect(written(form) == "- [ ] Call Sara ⏫ 🔁 every week ➕ 2026-12-09 ⏳ 2026-12-10")
        // The words go, and the form is as it started.
        settle(&form, "Call Sara")
        #expect(form.path == "Tasks/Work.md" && form.heading == 4)
        #expect(written(form) == "- [ ] Call Sara ➕ 2026-12-09 ⏳ 2026-12-12")
        // A file picked by hand wins.
        form.path = "Tasks/Other.md"
        settle(&form, "Call @hatchup")
        #expect(form.path == "Tasks/Other.md" && written(form) == "- [ ] Call ➕ 2026-12-09 ⏳ 2026-12-12")
    }

    @Test func theFormsScheduledDayStaysBeforeTheDueDay() {
        var form = state(days: 3)
        settle(&form, "Pay rent due tomorrow")
        #expect(form.fields.due == "2026-12-10" && form.fields.scheduled == nil)
        settle(&form, "Pay rent due dec 31")
        #expect(form.fields.scheduled == "2026-12-12")
    }

    @Test func aFieldSetByHandWins() {
        var form = state()
        settle(&form, "Call p2")
        form.fields.priority = "🔽"
        settle(&form)
        settle(&form, "Call p1")
        #expect(form.fields.priority == "🔽")
        #expect(written(form) == "- [ ] Call 🔽 ➕ 2026-12-09")
    }

    @Test func aFieldClearedByHandGivesItsWordsBack() {
        var form = state()
        settle(&form, "Plan the monday meeting")
        #expect(form.fields.scheduled == "2026-12-14")
        form.fields.scheduled = nil
        settle(&form)
        #expect(written(form) == "- [ ] Plan the monday meeting ➕ 2026-12-09")
    }

    @Test func settlingTwiceChangesNothing() {
        for line in ["Call Sara tomorrow p2 @hatchup every week", "Pay due tomorrow", "Water daily", ""] {
            var form = state(days: 3)
            settle(&form, line)
            let once = form
            settle(&form)
            #expect(form.fields == once.fields && form.path == once.path && form.form == once.form)
        }
    }

    @Test func theNextTaskStartsClean() {
        var form = state(days: 3)
        settle(&form, "Call Sara tomorrow p2 @hatchup")
        form.fields.created = "2026-12-01"
        form.fields.addID("hu-a1")
        form.fields.dependsOn = ["hu-b2"]
        form.form.next(&form.fields, path: &form.path, headingLine: &form.heading, today: today, areas: areas)
        #expect(form.path == "Tasks/Work.md" && form.heading == 4 && form.fields.text.isEmpty)
        settle(&form, "Buy milk")
        #expect(written(form) == "- [ ] Buy milk ➕ 2026-12-01 ⏳ 2026-12-12")
    }

    // MARK: Quick capture

    func captured(_ line: String) -> (line: String, path: String?)? { QuickAdd.captured(line, today: today, areas: areas, scheduled: 3) }

    @Test func aCaptureReadsItsTask() throws {
        #expect(try #require(captured("Call Sara tomorrow p2")) == ("- [ ] Call Sara ⏫ ➕ 2026-12-09 ⏳ 2026-12-10", nil))
        // An area's note takes New Task's own scheduled day.
        #expect(try #require(captured("Call Sara @hatchup")) == ("- [ ] Call Sara ➕ 2026-12-09 ⏳ 2026-12-12", "Tasks/HatchUp.md"))
        #expect(try #require(captured("Pay p1 due dec 31")) == ("- [ ] Pay 🔺 ➕ 2026-12-09 📅 2026-12-31", nil))
    }

    @Test func aCaptureWithNothingToReadIsTheTaskItWas() throws {
        #expect(try #require(captured("Call Sara")) == ("- [ ] Call Sara", nil))
        #expect(try #require(captured("tomorrow")) == ("- [ ] tomorrow", nil))
        #expect(try #require(captured("- [ ] Pay rent tomorrow")) == ("- [ ] Pay rent tomorrow", nil))
        #expect(captured("  ") == nil)
    }
}
