import Foundation

/// A day typed in words in the task form: "tomorrow", "fri", "+3d",
/// "30 nov". Only what the form writes is a `YYYY-MM-DD` date, so the line
/// in the note is the same as a picked day's.
public enum DayPhrase {
    static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    /// The day [text] names from [today], or nil when it names none:
    /// `today`, `tomorrow` (`tom`), a weekday or its first three letters
    /// (the next such day, never today), `next week` (the next Monday), a
    /// span from today (`+3d`, `3d`, `2w`, `1m`, `3 days`), a day of a
    /// month (`30 nov`, `nov 30`: this year's, or next year's once it has
    /// passed) and an ISO date (`2026-12-05`). Case and spaces do not count.
    public static func parse(_ text: String, today: Day) -> Day? {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, words.count <= 3 else { return nil }
        let phrase = words.joined(separator: " ")
        switch phrase {
        case "today": return today
        case "tomorrow", "tom": return today.adding(days: 1)
        case "next week": return next(0, after: today)
        default: break
        }
        if words.count == 1, let weekday = weekday(phrase) { return next(weekday, after: today) }
        if let span = span(words, from: today) { return span }
        if let day = dayOfMonth(words, today: today) { return day }
        if words.count == 1, phrase.utf8.count == 10, let day = Day(phrase) { return day }
        return nil
    }

    /// The next [weekday] (0 Monday) after [today]: in 1 to 7 days.
    public static func next(_ weekday: Int, after today: Day) -> Day {
        let ahead = (weekday - today.weekdayFromMonday + 7) % 7
        return today.adding(days: ahead == 0 ? 7 : ahead)
    }

    /// 0 for "mon" or "monday", up to 6 for Sunday.
    static func weekday(_ word: String) -> Int? {
        guard word.count >= 3 else { return nil }
        return weekdays.firstIndex { $0 == word || $0.prefix(3) == word }
    }

    /// 1 for "jan" or "january", up to 12.
    static func month(_ word: String) -> Int? {
        guard word.count >= 3 else { return nil }
        return months.firstIndex { $0 == word || $0.prefix(3) == word }.map { $0 + 1 }
    }

    /// `+3d`, `3d`, `2w`, `1m`, `+2 weeks`, `3 days`: that long after [today].
    static func span(_ words: [String], from today: Day) -> Day? {
        var text = words.joined()
        if text.hasPrefix("+") { text.removeFirst() }
        let digits = text.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 4, let amount = Int(digits) else { return nil }
        switch text.dropFirst(digits.count) {
        case "d", "day", "days": return today.checkedAdding(days: amount)
        case "w", "week", "weeks": return today.checkedAdding(days: amount * 7)
        case "m", "month", "months": return today.checkedAdding(months: amount)
        default: return nil
        }
    }

    /// `30 nov` or `nov 30`: that day this year, or next year once it has
    /// passed; nil for a day the month does not have.
    static func dayOfMonth(_ words: [String], today: Day) -> Day? {
        guard words.count == 2 else { return nil }
        let pair = month(words[1]).map { (words[0], $0) } ?? month(words[0]).map { (words[1], $0) }
        guard let (number, month) = pair, number.count <= 2, number.allSatisfy({ $0.isASCII && $0.isNumber }), let day = Int(number) else { return nil }
        for year in [today.year, today.year + 1] {
            guard let found = Day(String(format: "%04d-%02d-%02d", year, month, day)) else { continue }
            if found >= today { return found }
        }
        return nil
    }
}
