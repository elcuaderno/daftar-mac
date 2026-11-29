import Foundation
import Testing

@testable import DaftarCore

@Suite struct DayPhraseTests {
    /// A Wednesday.
    let today = Day(year: 2026, month: 11, day: 25)

    func parse(_ text: String) -> String? { DayPhrase.parse(text, today: today)?.description }

    @Test func todayIsWednesday() {
        #expect(today.weekdayFromMonday == 2)
    }

    @Test func wordsForNearDays() {
        #expect(parse("today") == "2026-11-25")
        #expect(parse("Tomorrow") == "2026-11-26")
        #expect(parse("tom") == "2026-11-26")
        #expect(parse("  TODAY ") == "2026-11-25")
        // Next week is the next Monday.
        #expect(parse("next week") == "2026-11-30")
        #expect(parse("next   week") == "2026-11-30")
    }

    @Test func aWeekdayIsTheNextOneNeverToday() {
        #expect(parse("thu") == "2026-11-26")
        #expect(parse("friday") == "2026-11-27")
        #expect(parse("Fri") == "2026-11-27")
        #expect(parse("sun") == "2026-11-29")
        #expect(parse("mon") == "2026-11-30")
        #expect(parse("tue") == "2026-12-01")
        // Today is Wednesday: "wed" is a week on.
        #expect(parse("wed") == "2026-12-02")
        #expect(parse("wednesday") == "2026-12-02")
    }

    @Test func spansFromToday() {
        #expect(parse("+3d") == "2026-11-28")
        #expect(parse("3d") == "2026-11-28")
        #expect(parse("+0d") == "2026-11-25")
        #expect(parse("2w") == "2026-12-09")
        #expect(parse("1m") == "2026-12-25")
        #expect(parse("+2 weeks") == "2026-12-09")
        #expect(parse("3 days") == "2026-11-28")
        #expect(parse("1 month") == "2026-12-25")
        // The month's end is kept: 31 January and a month is the end of February.
        #expect(DayPhrase.parse("1m", today: Day(year: 2026, month: 1, day: 31))?.description == "2026-02-28")
    }

    @Test func aDayOfAMonthIsTheNextOne() {
        #expect(parse("30 nov") == "2026-11-30")
        #expect(parse("nov 30") == "2026-11-30")
        #expect(parse("25 November") == "2026-11-25")
        #expect(parse("5 dec") == "2026-12-05")
        // Passed this year: next year's.
        #expect(parse("1 jan") == "2027-01-01")
        #expect(parse("20 nov") == "2027-11-20")
        #expect(parse("29 feb") == nil)
        #expect(DayPhrase.parse("29 feb", today: Day(year: 2027, month: 6, day: 1))?.description == "2028-02-29")
        #expect(parse("31 apr") == nil)
    }

    @Test func anISODate() {
        #expect(parse("2026-12-05") == "2026-12-05")
        #expect(parse("2020-01-01") == "2020-01-01")
        #expect(parse("2026-02-30") == nil)
    }

    @Test func anythingElseIsNoDay() {
        for text in ["", " ", "soon", "next", "next month", "mo", "we", "3", "+3", "3x", "d", "-3d", "12345d", "99999999999999999999d", "may", "30", "30 nov 2026 x y",
                     "۳d", "٣ nov", "2026-12-5", "tomorrow please", "📅 2026-12-05", "nov nov"] {
            #expect(parse(text) == nil, "\(text)")
        }
    }
}
