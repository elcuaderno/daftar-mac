import Foundation
import Testing

@testable import DaftarCore

@Suite struct TodayLayoutTests {
    let today = Day(year: 2026, month: 11, day: 29)

    private func groups(_ text: String) -> TaskLists.Groups {
        TaskLists.groups(NoteParser.parse(text).tasks.map { VaultTask(path: "Tasks/Work.md", task: $0) }, today: today)
    }

    @Test func anEmptyDayIsTheCalmCardAndTheMeetingsNote() {
        let counts = TodayLayout.Counts()
        #expect(TodayLayout.sections(counts, layout: .full) == [.calm, .meetings, .jobs, .review])
        #expect(TodayLayout.chips(counts).map(\.text) == ["Nothing due"])
        #expect(TodayLayout.chips(counts)[0].target == nil)
        #expect(TodayLayout.next(TaskLists.Groups(), today: today) == "No task has a day in the next week.")
    }

    @Test func aVaultWithNoWeekNotesHasNoMeetingsCard() {
        var counts = TodayLayout.Counts()
        counts.calendar = false
        #expect(TodayLayout.sections(counts, layout: .full) == [.calm, .jobs, .review])
        counts.today = 2
        #expect(TodayLayout.sections(counts, layout: .full) == [.today, .jobs, .review])
    }

    @Test func aDayOfMeetingsOnlyHasItsTimelineAndNoSecondListOfThem() {
        var counts = TodayLayout.Counts()
        counts.timeline = true
        counts.meetings = 3
        counts.free = "4h 30m"
        #expect(TodayLayout.sections(counts, layout: .full) == [.timeline, .calm, .jobs, .review])
        #expect(TodayLayout.chips(counts).map(\.text) == ["3 meetings", "free 4h 30m", "Nothing due"])
        #expect(TodayLayout.chips(counts)[0].target == .timeline)
        // A meeting that can still be joined brings the list back, under the tasks.
        counts.joinable = 1
        #expect(TodayLayout.sections(counts, layout: .full) == [.timeline, .calm, .meetings, .jobs, .review])
        counts.meetings = 1
        #expect(TodayLayout.chips(counts)[0].text == "1 meeting")
    }

    @Test func aDayOfTasksOnlyPutsThemFirst() {
        let groups = groups("""
            - [ ] late 📅 2026-11-20
            - [ ] now ⏳ 2026-11-29
            - [/] doing
            - [ ] planned ⏳ 2026-11-01
            - [ ] soon 📅 2026-12-03
            - [ ] blocked [reason:: the supplier]
            """)
        let counts = TodayLayout.Counts(groups)
        #expect(TodayLayout.sections(counts, layout: .full) == [.overdue, .today, .inProgress, .meetings, .slipped, .waiting, .upcoming, .jobs, .review])
        let chips = TodayLayout.chips(counts)
        #expect(chips.map(\.text) == ["1 due", "1 overdue", "1 slipped", "1 in progress"])
        #expect(chips.map(\.target) == [.today, .overdue, .slipped, .inProgress])
    }

    @Test func aFullDayIsInOrderWithEveryChip() {
        var counts = TodayLayout.Counts(groups("""
            - [ ] late 📅 2026-11-20
            - [ ] now ⏳ 2026-11-29
            - [/] doing
            - [ ] planned ⏳ 2026-11-01
            - [ ] soon 📅 2026-12-03
            - [x] done ✅ 2026-11-28
            """))
        counts.timeline = true
        counts.meetings = 2
        counts.joinable = 1
        counts.holidays = 5
        counts.cards = 4
        #expect(TodayLayout.sections(counts, layout: .full) == [.timeline, .overdue, .today, .inProgress, .meetings, .slipped, .upcoming, .jobs, .review, .holidays])
        #expect(TodayLayout.chips(counts).map(\.kind) == [.meetings, .due, .overdue, .slipped, .inProgress, .done, .cards])
        #expect(TodayLayout.chips(counts).last?.text == "4 cards due")
        // Beside the summary, which says the meetings, the overdue and the due, no chip says them again.
        #expect(TodayLayout.chipsBesideSummary(counts).map(\.kind) == [.slipped, .inProgress, .done, .cards])
        counts.free = "2h"
        #expect(TodayLayout.chipsBesideSummary(counts).map(\.kind) == [.slipped, .inProgress, .done, .cards])
        #expect(TodayLayout.chipsBesideSummary(TodayLayout.Counts()).map(\.text) == ["Nothing due"])
    }

    /// `tonights-read.md`, test 9.
    @Test func tonightOnToday() {
        var counts = TodayLayout.Counts()
        counts.slipped = 1
        counts.dates = 1
        #expect(!TodayLayout.sections(counts).contains(.tonight) && !TodayLayout.sections(counts, layout: .full).contains(.tonight))
        #expect(!TodayLayout.chips(counts).contains { $0.kind == .tonight })
        #expect(TodayLayout.chips(inProgress: 0, slipped: 0, waiting: 0, cards: 0).isEmpty)
        counts.tonight = 11
        #expect(TodayLayout.sections(counts) == [.meetings, .calm, .jobs, .slippedWaiting, .tonight, .dates, .links])
        #expect(TodayLayout.sections(counts, layout: .full) == [.calm, .meetings, .slipped, .jobs, .tonight, .dates, .review])
        let chip = TodayLayout.Chip(kind: .tonight, text: "Tonight's read · 11 min", target: .tonight)
        #expect(TodayLayout.chips(counts).last == chip && TodayLayout.chipsBesideSummary(counts).last == chip)
        #expect(TodayLayout.chips(inProgress: 0, slipped: 0, waiting: 0, cards: 2, tonight: 11).last == chip)
    }

    @Test func onlyOverdueTasksLeaveTheDueChipOut() {
        var counts = TodayLayout.Counts()
        counts.overdue = 2
        #expect(TodayLayout.chips(counts).map(\.text) == ["2 overdue"])
        #expect(TodayLayout.sections(counts, layout: .full).first == .overdue)
        // Only something under way: no deadline, so the chip still says nothing is due.
        counts = TodayLayout.Counts()
        counts.inProgress = 1
        #expect(TodayLayout.chips(counts).map(\.text) == ["Nothing due", "1 in progress"])
        #expect(!TodayLayout.sections(counts, layout: .full).contains(.calm))
    }

    @Test func theCalmCardNamesWhatIsNext() {
        let ahead = groups("- [ ] Buy **seeds** at [[Garden Shop|the shop]] 📅 2026-12-03\n- [ ] later 📅 2026-12-05\n- [x] dug ✅ 2026-11-28")
        #expect(TodayLayout.next(ahead, today: today) == "Next: Buy seeds at the shop, Thu")
        #expect(TodayLayout.next(groups("- [ ] call ⏳ 2026-11-30"), today: today) == "Next: call, tomorrow")
        #expect(TodayLayout.next(groups("- [x] dug ✅ 2026-11-28\n- [x] sown ✅ 2026-11-27"), today: today) == "2 done this week")
    }

    @Test func theHolidaysCardShowsThreeUntilAsked() {
        let all = Array(1...7)
        #expect(TodayLayout.holidays(all, whole: false).shown == [1, 2, 3])
        #expect(TodayLayout.holidays(all, whole: false).hidden == 4)
        #expect(TodayLayout.holidays(all, whole: true).shown == all)
        #expect(TodayLayout.holidays([1, 2, 3], whole: false).hidden == 0)
        #expect(TodayLayout.holidays([Int](), whole: false).shown.isEmpty)
    }

    @Test func chipsWrapToTheNextRowWhenTheyDoNotFit() {
        let chip = Flow.Size(width: 100, height: 24)
        let one = Flow.place([chip, chip, chip], width: 400)
        #expect(one.rows == 1)
        #expect(one.origins.map(\.width) == [0, 108, 216])
        #expect(one.size == Flow.Size(width: 316, height: 24))
        let two = Flow.place([chip, chip, chip, Flow.Size(width: 60, height: 30)], width: 300)
        #expect(two.rows == 2)
        #expect(two.origins.map(\.width) == [0, 108, 0, 108])
        #expect(two.origins.map(\.height) == [0, 0, 32, 32])
        #expect(two.size == Flow.Size(width: 208, height: 62))
        // An item wider than the width has a row of its own and never an empty row before it.
        let wide = Flow.place([Flow.Size(width: 500, height: 24), chip], width: 300)
        #expect(wide.origins.map(\.height) == [0, 32])
        #expect(wide.rows == 2)
        #expect(Flow.place([], width: 300).size == Flow.Size(width: 0, height: 0))
    }
}
