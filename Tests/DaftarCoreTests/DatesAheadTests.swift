import Foundation
import Testing

@testable import DaftarCore

/// `docs/specs/dates-ahead.md` in daftar-linux, by the names of its own tests.
@Suite struct DatesAheadTests {
    private let today = Day("2026-12-27")!

    private func notes(_ text: String, path: String = "House/Papers.md") -> [(path: String, dates: [MarkedDate])] {
        [(path, NoteParser.parse(text).dates)]
    }
    private func list(_ text: String, path: String = "House/Papers.md", months: Int = 12) -> DatesAhead {
        DatesAhead(notes(text, path: path), today: today, months: months)
    }
    /// Each day and label, however far.
    private func marked(_ text: String) -> [String] {
        let all = list(text, months: 120)
        return (all.expired + all.ahead).map { "\($0.day) \($0.label)" }
    }

    @Test func aFieldIsReadOnAnyLine() {
        #expect(marked("- **Expires:** 2030-02-10 [expires:: 2030-02-10 Residence card]") == ["2030-02-10 Residence card"])
        #expect(marked("| a [expires:: 2030-02-10 A] | [yearly:: 1990-05-04 B] |").count == 2)
        #expect(marked("Lease [Expires ::2030-02-10]") == ["2030-02-10 Papers"])
        // A task's own day and text are what they were.
        let task = NoteParser.parse("- [ ] Renew [expires:: 2030-02-10] 📅 2026-12-30").tasks[0]
        #expect(task.due == "2026-12-30" && task.text == "Renew [expires:: 2030-02-10]")
    }

    @Test func aDayThatIsNotRealIsText() {
        #expect(marked("[expires:: 2030-02-30] [expires:: soon] [expires:: ] [expires:: 2030-02-109]").isEmpty)
    }

    @Test func codeIsNotRead() {
        #expect(marked("```text\n[expires:: 2030-02-10]\n```\n`[expires:: 2030-02-10]`\n%% [expires:: 2030-02-10] %%\n").isEmpty)
        #expect(marked("---\nnote: \"[expires:: 2030-02-10]\"\n---\n").isEmpty)
    }

    @Test func aLabelIsNeverTheLine() {
        let text = "# Alex Identity\n\n## Passport\n\n- Number X123 [expires:: 2030-03-15]"
        let found = list(text, path: "Identity/Alex Identity.md", months: 120)
        #expect(found.ahead.map(\.label) == ["Passport · Alex Identity"])
        #expect(!"\(found)".contains("X123"))
        // A heading that is the title says it once, and a heading's own field is not under itself.
        #expect(list("# Lease\n\n[expires:: 2027-02-01]", path: "House/Lease.md").ahead[0].label == "Lease")
        #expect(list("# Lease\n\n## Flat X123 [expires:: 2027-02-01]", path: "House/Lease.md").ahead[0].label == "Lease")
    }

    @Test func aYearlyDayComesAgain() {
        func next(_ written: String) -> String { list("[yearly:: \(written) B]").ahead.map { "\($0.day) \($0.title)" }.joined() }
        #expect(next("1990-05-04") == "2027-05-04 B · 37 years")
        #expect(next("1990-12-27") == "2026-12-27 B · 36 years")
        #expect(next("2000-02-29") == "2027-02-28 B · 27 years")
        #expect(next("2027-03-01") == "2027-03-01 B")
    }

    @Test func expiredIsKeptApart() {
        let found = list("[expires:: 2026-12-26 a] [expires:: 2026-12-27 b] [expires:: 2027-12-27 c] [expires:: 2027-12-28 d] [expires:: 2026-12-25 e]")
        #expect(found.expired.map(\.label) == ["a", "e"])
        #expect(found.ahead.map(\.label) == ["b", "c"])
        #expect(found.byMonth.map(\.title) == ["December 2026", "December 2027"])
    }

    @Test func aPropertyIsRead() {
        let found = list("---\nexpires: 2027-02-01\n---\n", path: "House/Lease.md").ahead
        #expect(found.map { "\($0.day) \($0.label) \($0.line)" } == ["2027-02-01 Lease 0"])
    }

    @Test func anAheadRuleRings() {
        func rules(_ ahead: String) -> [NotificationRule] {
            NotificationRule.all(.resolved(vault: "[notifications.rules.r]\nahead = \(ahead)\nat = \"10:00\"\n", computer: ""))
        }
        let rule = rules("[\"14\", \"1\"]")[0], dates = notes("[expires:: 2027-01-10 Residence card]")
        #expect(rule.kind == .ahead([14, 1]) && rule.alertTitle == "Dates ahead")
        #expect(rule.body(ahead: dates, day: today) == "Residence card in 14 days")
        #expect(rule.body(ahead: dates, day: today.adding(days: 1)) == nil)
        #expect(rule.body(ahead: dates, day: Day("2027-01-09")!) == "Residence card tomorrow")
        for bad in ["[]", "[\"-1\"]", "[\"soon\"]", "[\"3651\"]", "[14]"] { #expect(rules(bad).isEmpty, "\(bad)") }
    }

    @Test func howFarIsWhole() {
        #expect(DatesAhead.howFar(today, today: today) == "today")
        #expect(DatesAhead.howFar(today.adding(days: 1), today: today) == "tomorrow")
        #expect(DatesAhead.howFar(today.adding(days: 59), today: today) == "in 59 days")
        #expect(DatesAhead.howFar(today.adding(days: 60), today: today) == "in 1 month")
        #expect(DatesAhead.howFar(Day("2027-02-27")!, today: today) == "in 2 months")
        #expect(DatesAhead.howFar(today.adding(days: -1), today: today) == "1 day ago")
    }

    @Test func todayNamesWhatIsNear() {
        let found = list("[expires:: 2027-01-21 Card] [expires:: 2027-01-27 Lease] [yearly:: 1990-12-28 Sara's birthday] [yearly:: 1990-12-29 Bo]")
        #expect(found.near(today: today).map { DatesAhead.line($0, today: today) } == ["Sara's birthday · 36 years, tomorrow", "Card expires in 25 days"])
    }
}
