import Foundation
import Testing

@testable import DaftarCore

/// The cases of `day-planning.md` §5 in daftar-linux's `docs/specs`, 1 to
/// 13, by the same names in every app; 14 and 15 write a vault and are
/// `DayPlanningStoreTests`. Times are UTC, the viewer's zone is UTC, and
/// `plan.*` keep their defaults unless a test says otherwise.
@Suite struct DayPlanningTests {
    static let utc = TimeZone(identifier: "UTC")!
    /// A Wednesday.
    static let day = Day(year: 2026, month: 12, day: 9)

    static func areas(_ toml: String) -> Areas { Areas(vault: toml) }

    /// A meeting on [day] from [from] to [to], `HH:MM` UTC.
    static func meeting(_ title: String, _ from: String, _ to: String, day: Day = DayPlanningTests.day, calendars: [String] = [],
                        organizer: String? = nil) -> Meeting {
        func at(_ text: String) -> Date {
            let parts = text.split(separator: ":").map { Int($0)! }
            return day.date.addingTimeInterval(TimeInterval(parts[0] * 3600 + parts[1] * 60))
        }
        var meeting = Meeting(
            day: day, start: at(from), end: at(to), title: title, calendars: calendars, join: nil, tentative: false, busyOnly: false,
            overlaps: nil)
        meeting.organizer = organizer
        return meeting
    }

    static func task(_ line: String, path: String = "Tasks.md", at number: Int = 0) -> VaultTask {
        VaultTask(path: path, task: TaskLine.parse(line, line: number, section: "")!)
    }

    /// [day] at [hour]:[minute] UTC.
    static func at(_ day: Day, _ hour: Int, _ minute: Int) -> Date {
        day.date.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    static func timeline(_ day: Day = DayPlanningTests.day, meetings: [Meeting] = [], tasks: [VaultTask] = [], now: Date? = nil,
                         workingDay: Range<Int> = Timeline.workingDay, areas: Areas = Areas(), focus: AreaScope? = nil,
                         taskArea: (VaultTask) -> String? = { _ in nil }) -> Timeline {
        Timeline(day: day, meetings: meetings, tasks: tasks, statuses: .defaults, zone: utc, now: now, workingDay: workingDay, areas: areas,
                 focus: focus, taskArea: taskArea)
    }

    /// The plan of [tasks] on [timeline]: each placed task as `HH:MM-HH:MM text`, then the unfit ones' text.
    static func plan(_ tasks: [VaultTask], on timeline: Timeline, areas: Areas = Areas(), settings: PlanSettings = PlanSettings(),
                     statuses: TaskStatuses = .defaults, area: (VaultTask) -> String? = { _ in nil }) -> (placed: [String], unfit: [String]) {
        let candidates = DayPlan.candidates(tasks, day: timeline.day, statuses: statuses)
        let result = DayPlan.place(candidates, on: timeline, areas: areas, settings: settings, area: area)
        return (result.placed.map { "\(TaskTime.written(start: $0.start, end: $0.end)) \($0.task.task.text)" }, result.unfit.map(\.task.text))
    }

    @Test func aMeetingTakesTheAreaOfItsTitleFirst() {
        let areas = Self.areas("""
            [areas.hatchup]
            name = "HatchUp"
            titles = ["standup"]
            order = 1

            [areas.personal]
            name = "Personal"
            calendars = ["parham.alvani@gmail.com"]
            order = 2
            """)
        #expect(areas.area(of: Self.meeting("Standup Daily", "08:00", "08:20", calendars: ["parham.alvani@gmail.com"]))?.id == "hatchup")
        #expect(areas.area(of: Self.meeting("Lunch", "13:00", "14:00", calendars: ["parham.alvani@gmail.com"]))?.id == "personal")
    }

    @Test func anAddressBeatsADomain() {
        let areas = Self.areas("""
            [areas.a]
            organizers = ["hatchup.capital"]
            order = 1

            [areas.b]
            organizers = ["coordinator@hatchup.capital"]
            order = 2
            """)
        func area(_ organizer: String) -> String? { areas.area(of: Self.meeting("Call", "10:00", "11:00", organizer: organizer))?.id }
        #expect(area("coordinator@hatchup.capital") == "b")
        #expect(area("ali@hatchup.capital") == "a")
        #expect(area("x@mail.hatchup.capital") == "a")
        #expect(area("x@nothatchup.capital") == nil)
    }

    @Test func organizerMeMatchesOnlyByCalendar() {
        let meeting = Self.meeting("Planning", "10:00", "11:00", calendars: ["parham@avee.health"], organizer: "me")
        #expect(Self.areas("[areas.avee]\norganizers = [\"avee.health\"]\n").area(of: meeting) == nil)
        let both = Self.areas("[areas.avee]\norganizers = [\"avee.health\"]\ncalendars = [\"Parham@Avee.Health \"]\n")
        #expect(both.area(of: meeting)?.id == "avee")
    }

    @Test func anAreaWithOnlyCalendarKeysIsAnArea() {
        let areas = Self.areas("[areas.teaching]\ntitles = [\"class\"]\n")
        #expect(areas.ids == ["teaching"])
        #expect(areas.ignored.isEmpty)
        #expect(areas.area(of: Self.meeting("Internet Engineering class", "05:15", "06:45"))?.id == "teaching")
        // With nothing at all it is still no area.
        #expect(Self.areas("[areas.empty]\nhours = [\"09:00-17:00\"]\n").ignored == [.empty("empty")])
    }

    @Test func theWorkingDayIsTheUnionOfTheHours() {
        let areas = Self.areas("""
            [areas.avee]
            titles = ["Avee"]
            hours = ["17:00-20:00"]

            [areas.hatchup]
            titles = ["HatchUp"]
            hours = ["09:00-13:00", "12:30-17:00"]
            """)
        #expect(areas.workingDay(on: Self.day, fallback: Timeline.workingDay) == [540..<1200])
        #expect(Self.timeline(areas: areas).workingDay == [540..<1200])
        #expect(areas.workingDay(on: Day(year: 2026, month: 12, day: 12), fallback: Timeline.workingDay).isEmpty)
        let saturday = Self.timeline(Day(year: 2026, month: 12, day: 12), areas: areas)
        #expect(saturday.free.isEmpty && saturday.start == 540 && saturday.end == 1080)
        let none = Self.areas("[areas.avee]\ntitles = [\"Avee\"]\n")
        #expect(none.workingDay(on: Self.day, fallback: 480..<990) == [480..<990])
    }

    @Test func theFocusCountsFreeTimeInTheAreasHours() {
        let areas = Self.areas("""
            [areas.avee]
            titles = ["Avee"]
            hours = ["17:00-20:00"]

            [areas.hatchup]
            titles = ["HatchUp"]
            """)
        let meetings = [Self.meeting("HatchUp sync", "17:30", "17:45"), Self.meeting("Avee review", "19:00", "20:00")]
        let timeline = Self.timeline(meetings: meetings, areas: areas, focus: .area("avee"))
        #expect(timeline.free.map { [$0.start, $0.end] } == [[1020, 1050], [1065, 1140]])
        #expect(timeline.items.first { $0.title == "HatchUp sync" }?.dimmed == true)
        #expect(timeline.items.first { $0.title == "Avee review" }?.dimmed == false)
        // No focus: nothing is dimmed.
        #expect(Self.timeline(meetings: meetings, areas: areas).items.allSatisfy { !$0.dimmed })
    }

    @Test func theBudgetCountsEachAreaOnce() {
        let areas = Self.areas("[areas.avee]\nname = \"Avee Health\"\ntitles = [\"Avee\"]\nhours = [\"17:00-20:00\"]\n")
        let meetings = [Self.meeting("Avee one", "17:30", "17:45"), Self.meeting("Avee two", "17:40", "18:00")]
        let review = Self.task("- [ ] 18:00-18:30 Review 📅 2026-12-09", path: "Tasks/Avee.md")
        let timeline = Self.timeline(meetings: meetings, tasks: [review], areas: areas) { $0.path == "Tasks/Avee.md" ? "avee" : nil }
        let budget = DayBudget(timeline, areas: areas)
        #expect(budget.rows == [DayBudget.Row(area: "avee", booked: 60, of: 180)])
        #expect(budget.rows.first?.said == "1h of 3h")
    }

    @Test func thePlanOrdersByPriorityThenLateness() {
        let tasks = [
            Self.task("- [ ] B 📅 2026-12-09", at: 0), Self.task("- [ ] A ⏫ 📅 2026-12-09", at: 1),
            Self.task("- [ ] C ⏳ 2026-12-07", at: 2), Self.task("- [ ] D 📅 2026-12-08", at: 3),
        ]
        let plan = Self.plan(tasks, on: Self.timeline(now: Self.at(Self.day, 8, 0)))
        #expect(plan.placed == ["09:00-09:30 A", "09:30-10:00 C", "10:00-10:30 D", "10:30-11:00 B"])
    }

    @Test func thePlanLeavesABufferAfterMeetings() {
        let meeting = [Self.meeting("Standup", "09:00", "09:50")]
        let task = [Self.task("- [ ] Write 📅 2026-12-09")]
        #expect(Self.plan(task, on: Self.timeline(meetings: meeting)).placed == ["10:00-10:30 Write"])
        let tight = PlanSettings(length: 30, buffer: 0, step: 5)
        #expect(Self.plan(task, on: Self.timeline(meetings: meeting), settings: tight).placed == ["09:50-10:20 Write"])
    }

    @Test func thePlanStartsAfterNow() {
        let task = [Self.task("- [ ] Write 📅 2026-12-09")]
        #expect(Self.plan(task, on: Self.timeline(now: Self.at(Self.day, 13, 7))).placed == ["13:15-13:45 Write"])
        let after = Self.timeline(Self.day.adding(days: 1), now: Self.at(Self.day, 13, 7))
        #expect(Self.plan([Self.task("- [ ] Write 📅 2026-12-10")], on: after).placed == ["09:00-09:30 Write"])
    }

    @Test func aTaskGoesInItsAreasHours() {
        let areas = Self.areas("""
            [areas.avee]
            tasks = ["Tasks/Avee.md"]
            hours = ["17:00-20:00"]

            [areas.hatchup]
            tasks = ["Tasks/HatchUp.md"]
            hours = ["09:00-17:00"]
            """)
        let avee = Self.task("- [ ] Avee work 📅 2026-12-09", path: "Tasks/Avee.md")
        let hatchup = Self.task("- [ ] HatchUp work 📅 2026-12-09", path: "Tasks/HatchUp.md")
        let timeline = Self.timeline(areas: areas)
        func area(_ task: VaultTask) -> String? { areas.area(of: task.path, jobs: JobNotes())?.id }
        for order in [[avee, hatchup], [hatchup, avee]] {
            let plan = Self.plan(order, on: timeline, areas: areas, area: area)
            #expect(plan.placed == ["09:00-09:30 HatchUp work", "17:00-17:30 Avee work"])
        }
    }

    @Test func aTaskThatFitsNowhereIsListed() {
        let timeline = Self.timeline(meetings: [Self.meeting("Standup", "09:00", "09:40")], workingDay: 540..<600)
        let plan = Self.plan([Self.task("- [ ] Long 📅 2026-12-09")], on: timeline, settings: PlanSettings(length: 60))
        #expect(plan.placed.isEmpty)
        #expect(plan.unfit == ["Long"])
    }

    @Test func thePlanKeepsTimedTasksAndSkipsWaiting() {
        let day = Self.day.adding(days: 1)
        let tasks = [
            Self.task("- [ ] 09:00-10:00 Fixed 📅 2026-12-10", at: 0), Self.task("- [ ] Next 📅 2026-12-10", at: 1),
            Self.task("- [w] Wait 📅 2026-12-10", at: 2), Self.task("- [ ] Later 🛫 2026-12-11 📅 2026-12-10", at: 3),
        ]
        // Today is the 9th, so the 10th is not today.
        let timeline = Self.timeline(day, tasks: tasks, now: Self.at(Self.day, 8, 0))
        #expect(Self.plan(tasks, on: timeline, statuses: WorkItemFieldsTests.statuses).placed == ["10:00-10:30 Next"])
    }
}
