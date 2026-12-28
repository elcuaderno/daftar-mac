import Foundation
import Testing

@testable import DaftarCore

/// `docs/specs/trackers.md` in daftar-linux, by the names of its own tests.
@Suite struct TrackersTests {
    static let settings = """
        [trackers.weight]
        name = "Weight"
        note = "Diet/Weight.md"
        heading = "Alex"
        kind = "number"
        unit = "Kg"
        line = "- {date:D MMM YYYY}: {value} Kg"
        days = ["wed"]

        [trackers.exercise]
        name = "Exercise"
        note = "Exercise/Exercise Log.md"
        heading = "Log"
        kind = "text"
        options = ["A", "B", "C", "Walk"]
        line = "| {date:YYYY-MM-DD} | {value} | yes | | |"

        [trackers.prayer]
        name = "Prayer"
        note = "Religious/Prayer Log.md"
        kind = "check"
        line = "- {date:YYYY-MM-DD}"

        """
    static let weightNote =
        "## Sara\n\n- 4 Jun 2025: 60.00 Kg\n\n## Alex\n\n- 21 Oct 2026: 80.50 Kg (start)\n- 22 Oct 2026: 79.40 Kg\n"
    static let exerciseNote =
        "## Log\n\n| Date | Session | Alex | Sara | Notes |\n| --- | --- | --- | --- | --- |\n| 2026-12-26 | A 30/30 | yes | no | late start |\n"

    private func all(_ settings: String = Self.settings) -> [Tracker] { Tracker.all(.resolved(vault: settings, computer: "")) }
    private func tracker(_ id: String) -> Tracker { all().first { $0.id == id }! }
    private func day(_ text: String) -> Day { Day(text)! }

    @Test func aTrackerIsReadFromItsSection() {
        #expect(all().map(\.name) == ["Weight", "Exercise", "Prayer"])
        #expect(tracker("exercise").options == ["A", "B", "C", "Walk"])
        for (from, to) in [
            ("line = \"- {date:D MMM YYYY}: {value} Kg\"\n", ""), ("kind = \"number\"", "kind = \"mood\""), ("Diet/Weight.md", "../x.md"),
            ("kind = \"number\"", "kind = \"check\""), ("- {date:D MMM YYYY}: {value} Kg", "- {value}"),
            // A key that does not fit takes the tracker away, one that may be left out too.
            ("days = [\"wed\"]", "days = [\"someday\"]"), ("days = [\"wed\"]", "days = 3"), ("days = [\"wed\"]", "order = \"first\""),
            ("{date:D MMM YYYY}: {value}", "{date:D MMM YYYY}{value}"), ("{date:D MMM YYYY}: {value}", "{value}: {date:D MMM YYYY}"),
            ("{value} Kg", "{value} {value}"),
        ] {
            let left = all(Self.settings.replacingOccurrences(of: from, with: to))
            #expect(left.map(\.id) == ["exercise", "prayer"], "\(to)")
        }
        // The date and the value of a row are whole cells.
        #expect(all(Self.settings.replacingOccurrences(of: "| {value} |", with: "| x {value} |")).map(\.id) == ["weight", "prayer"])
        #expect(all(Self.settings + "order = -1\n").map(\.id) == ["prayer", "weight", "exercise"])
    }

    @Test func aLineIsReadBack() {
        let weight = tracker("weight")
        #expect(weight.entry(in: Self.weightNote, on: day("2026-10-21"))?.value == "80.50")
        #expect(weight.entry(in: Self.weightNote, on: day("2026-10-22"))?.value == "79.40")
        #expect(weight.entry(in: Self.weightNote, on: day("2025-06-04")) == nil)
        let entries = weight.entries(in: Self.weightNote, last: day("2026-10-23"), count: 3)
        #expect(entries == [.init(day: day("2026-10-21"), value: "80.50"), .init(day: day("2026-10-22"), value: "79.40")])
        #expect(weight.change(entries) == "-1.1 Kg")
        // The last line of the day wins, and one in a code block is not read.
        let twice = Self.weightNote + "- 22 Oct 2026: 79 Kg\n```\n- 22 Oct 2026: 50 Kg\n```\n"
        #expect(weight.entry(in: twice, on: day("2026-10-22"))?.value == "79")
    }

    @Test func aRowIsReadByItsCells() {
        let padded = Self.exerciseNote.replacingOccurrences(of: "| 2026-12-26 | A 30/30 |", with: "|  2026-12-26  |   A 30/30   |")
        for note in [Self.exerciseNote, padded] {
            #expect(tracker("exercise").entry(in: note, on: day("2026-12-26"))?.value == "A 30/30")
        }
    }

    @Test func theFirstNumberCounts() {
        let note = "## Alex\n\n- 30 May 2025: 70.70 Kg / 72.35 Kg (two)\n- 31 May 2025: none\n"
        #expect(tracker("weight").entry(in: note, on: day("2025-05-30"))?.value == "70.70")
        #expect(tracker("weight").entry(in: note, on: day("2025-05-31")) == nil)
    }

    @Test func aLineGoesAfterTheLastItem() throws {
        let weight = tracker("weight"), on = day("2026-12-30")
        #expect(try weight.logging("78.8", on: on, in: Self.weightNote) == Self.weightNote + "- 30 Dec 2026: 78.8 Kg\n")
        let windows = Self.weightNote.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(try weight.logging("78.8", on: on, in: windows) == windows + "- 30 Dec 2026: 78.8 Kg\r\n")
        // The item's indented lines are its own, and what comes after the section stays.
        let more = Self.weightNote + "  after a walk\n\n## After\n\n- x\n"
        #expect(try weight.logging("78.8", on: on, in: more) == Self.weightNote + "  after a walk\n- 30 Dec 2026: 78.8 Kg\n\n## After\n\n- x\n")
        // A note with no line ending at its end, in both kinds.
        #expect(try tracker("prayer").logging("", on: on, in: "- 2026-12-29") == "- 2026-12-29\n- 2026-12-30")
        #expect(try tracker("prayer").logging("", on: on, in: "- 2026-12-28\r\n- 2026-12-29") == "- 2026-12-28\r\n- 2026-12-29\r\n- 2026-12-30")
    }

    @Test func aRowGoesAfterTheLastRow() throws {
        let logged = try tracker("exercise").logging("Walk", on: day("2026-12-27"), in: Self.exerciseNote)
        #expect(logged == Self.exerciseNote + "| 2026-12-27 | Walk | yes | | |\n")
    }

    @Test func aDayIsWrittenOnce() throws {
        let weight = tracker("weight")
        #expect(try weight.logging("79", on: day("2026-10-21"), in: Self.weightNote) == Self.weightNote.replacingOccurrences(of: "80.50", with: "79"))
        #expect(try weight.logging("80.50", on: day("2026-10-21"), in: Self.weightNote) == Self.weightNote)
        #expect(try tracker("exercise").logging("B", on: day("2026-12-26"), in: Self.exerciseNote)
            == Self.exerciseNote.replacingOccurrences(of: "A 30/30", with: "B"))
        // A day whose line has no value yet gets it there, not in a second line.
        let empty = Self.exerciseNote.replacingOccurrences(of: "| A 30/30 |", with: "|  |")
        #expect(try tracker("exercise").logging("B", on: day("2026-12-26"), in: empty).contains("| 2026-12-26 | B | yes | no | late start |") == true)
        #expect(try tracker("exercise").logging("B", on: day("2026-12-26"), in: "## Log\n\n| 2026-12-26 |\n") == "## Log\n\n| 2026-12-26 | B |\n")
        let blank = Self.weightNote.replacingOccurrences(of: "79.40 Kg", with: "Kg")
        #expect(try weight.logging("79", on: day("2026-10-22"), in: blank) == Self.weightNote.replacingOccurrences(of: "79.40", with: "79"))
    }

    @Test func digitsOfAnyKeyboard() throws {
        let weight = tracker("weight")
        for typed in ["۷۸٫۸", "78,8", " 78.8 ", "٧٨٫٨"] { #expect(try weight.checked(typed) == "78.8") }
        for typed in ["about 78", "", "-3", "78.8.1", "78 8"] {
            #expect(throws: Tracker.Refusal.self, "\(typed)") { try weight.checked(typed) }
        }
        for typed in ["A | B", " ", "A\nB"] { #expect(throws: Tracker.Refusal.notAText) { try tracker("exercise").checked(typed) } }
    }

    @Test func aCheckIsALine() throws {
        let prayer = tracker("prayer"), note = "- 2026-12-26\n"
        #expect(prayer.entry(in: note, on: day("2026-12-26")) != nil)
        #expect(prayer.entry(in: note, on: day("2026-12-27")) == nil)
        #expect(prayer.entry(in: "- 2026-12-261\n", on: day("2026-12-26")) == nil)
        #expect(prayer.entry(in: "- 2026-12-26, at noon\n", on: day("2026-12-26")) != nil)
        #expect(try prayer.logging("", on: day("2026-12-26"), in: note) == note)
        #expect(try prayer.logging("", on: day("2026-12-27"), in: note) == "- 2026-12-26\n- 2026-12-27\n")
    }

    @Test func aMissingPlaceIsNamed() {
        func refusal(_ id: String, _ note: String?) -> String? {
            do {
                _ = try tracker(id).logging("9", on: day("2026-12-30"), in: note)
                return nil
            } catch {
                return (error as? Tracker.Refusal)?.description
            }
        }
        #expect(refusal("weight", nil) == "No note Diet/Weight.md")
        #expect(refusal("weight", "## Sara\n") == "No heading Alex in Diet/Weight.md")
        #expect(refusal("exercise", "## Log\n\nNothing yet.\n") == "No table under Log")
        #expect(refusal("prayer", "```\ncode\n") == "A code block in Religious/Prayer Log.md is not closed")
    }

    @Test func onlyTheDaysAskedFor() throws {
        let weight = tracker("weight")
        #expect(weight.isAsked(on: day("2026-12-30")))
        #expect(!weight.isAsked(on: day("2026-12-27")))
        #expect(tracker("prayer").isAsked(on: day("2026-12-27")))
        let logged = try weight.logging("78", on: day("2026-12-27"), in: Self.weightNote)
        #expect(weight.entry(in: logged, on: day("2026-12-27"))?.value == "78")
        // The words count the days it is asked for: a Sunday's entry is none of the seven Wednesdays.
        let entries = [Tracker.Entry(day: day("2026-12-27"), value: "78"), Tracker.Entry(day: day("2026-12-23"), value: "79")]
        #expect(weight.words(entries, today: day("2026-12-30")) == "1 of the last 7 days it is asked for")
        #expect(tracker("prayer").words(entries, today: day("2026-12-27")) == "2 of the last 7 days")
    }

    @Test func aTrackerRuleRings() {
        func rule(_ id: String) -> NotificationRule {
            NotificationRule.all(.resolved(vault: "[notifications.rules.r]\ntracker = \"\(id)\"\nat = \"08:00\"\n", computer: ""))[0]
        }
        let weight = tracker("weight"), wednesday = day("2026-12-30")
        #expect(rule("weight").kind == .tracker("weight"))
        let alert = rule("weight").alert(tracker: weight, text: Self.weightNote, day: wednesday)
        #expect(alert?.title == "Weight" && alert?.body == "Nothing logged today.")
        #expect(rule("weight").alert(tracker: weight, text: Self.weightNote + "- 30 Dec 2026: 78 Kg\n", day: wednesday) == nil)
        #expect(rule("weight").alert(tracker: weight, text: Self.weightNote, day: day("2026-12-27")) == nil)
        // `sleep` is no tracker of the settings, so there is none to ask about.
        #expect(rule("sleep").kind == .tracker("sleep") && !all().contains { $0.id == "sleep" })
        // A rule has one thing that makes it ring.
        let both = "[notifications.rules.r]\ntracker = \"weight\"\ntonight = true\nat = \"08:00\"\n"
        #expect(NotificationRule.all(.resolved(vault: both, computer: "")).isEmpty)
    }

    @Test func anEmptyListGetsItsFirstLine() throws {
        let prayer = tracker("prayer"), on = day("2026-12-27")
        #expect(try prayer.logging("", on: on, in: "# Prayers\n") == "# Prayers\n\n- 2026-12-27\n")
        #expect(try prayer.logging("", on: on, in: "") == "- 2026-12-27\n")
        #expect(try prayer.logging("", on: on, in: "\r\n") == "- 2026-12-27\r\n")
        #expect(try prayer.logging("", on: on, in: "```\n- 2026-12-27\n```\n") == "```\n- 2026-12-27\n```\n\n- 2026-12-27\n")
        #expect(try prayer.logging("", on: on, in: "- 2026-12-26\n  ```\nx\n  ```\n") == "- 2026-12-26\n  ```\nx\n  ```\n- 2026-12-27\n")
        #expect(try prayer.logging("", on: on, in: "---\na: b\n---\n") == "---\na: b\n---\n\n- 2026-12-27\n")
        #expect(try tracker("weight").logging("9", on: day("2026-12-30"), in: "## Alex\n\n\n## Sara\n")
            == "## Alex\n\n- 30 Dec 2026: 9 Kg\n\n## Sara\n")
    }

    @Test func thePagesGridIsFiveWeeksFromMonday() {
        let weeks = Tracker.weeks(day("2026-12-27"))
        #expect(weeks.count == 5 && weeks.allSatisfy { $0.count == 7 && $0[0].weekdayFromMonday == 0 })
        #expect(weeks[0][0] == day("2026-11-23") && weeks[4][6] == day("2026-12-27"))
    }
}
