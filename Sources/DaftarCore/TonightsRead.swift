import Foundation

/// The note a night names, and how long it takes to read.
public struct TonightsNote: Sendable, Equatable {
    public var path: String
    public var minutes: Int

    public init(path: String, minutes: Int) {
        self.path = path
        self.minutes = minutes
    }

    public var title: String { Vault.title(of: path) }

    /// The name of the folder the note is in; empty at the vault's root.
    public var folder: String { path.split(separator: "/").dropLast().last.map(String.init) ?? "" }
}

/// Tonight's read: one note to read each night, the same on every device
/// (`docs/specs/tonights-read.md` in daftar-linux, whose `tonights_read.rs`
/// this is a port of). The vault's `[tonight]` says which folders the notes
/// come from and how long one may be; with no folder it is off.
public struct TonightsRead: Sendable, Equatable {
    /// The most either limit of the words may say.
    static let mostWords = 100_000
    /// A note begun before midnight is still tonight's until this hour.
    private static let turnsOver = 4
    /// The words read in a minute.
    private static let perMinute = 220
    /// 2^64 over the golden ratio: a step that keeps the nights of a year far apart on the ring.
    private static let step: UInt64 = 0x9E37_79B9_7F4A_7C15

    public var folders: [String] = []
    public var exclude: [String] = []
    public var minWords = 600
    public var maxWords = 3000

    public init() {}

    /// What [settings] say of it; a limit out of its range is as not there.
    public init(settings: ResolvedSettings) {
        func paths(_ key: String) -> [String] {
            (settings.strings(key) ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
                .filter { !$0.isEmpty }
        }
        func words(_ key: String, least: Int) -> Int? { settings.int(key).flatMap { (least...Self.mostWords).contains($0) ? $0 : nil } }
        folders = paths("tonight.folders")
        exclude = paths("tonight.exclude")
        minWords = words("tonight.min_words", least: 0) ?? minWords
        maxWords = words("tonight.max_words", least: 1) ?? maxWords
    }

    public var isOn: Bool { !folders.isEmpty }

    /// Whether the note at [path] is one of those a night is picked from: a
    /// folder note is not, being mostly a list of the others.
    public func takes(_ path: String) -> Bool {
        // By bytes: Swift's own comparison calls two spellings of a letter one.
        func holds(_ entry: String) -> Bool {
            path.utf8.starts(with: entry.utf8) && (path.utf8.count == entry.utf8.count || path.utf8.dropFirst(entry.utf8.count).first == UInt8(ascii: "/"))
        }
        return folders.contains(where: holds) && !exclude.contains(where: holds) && !Drill.isFolderNote(path)
    }

    /// The night's note of [paths], the notes the lists show, after passing
    /// over [skip] of them; [read] gives a note's text, and is asked only
    /// for the notes the night's order comes to. Nil when it is off or no
    /// note is of a length to read. Past the last it is the first again.
    public func pick(_ paths: some Sequence<String>, night: Day, skip: Int = 0, read: (String) -> String?) -> TonightsNote? {
        guard isOn, minWords <= maxWords else { return nil }
        var fitting: [TonightsNote] = []
        for path in Self.order(paths.filter(takes), night: night) {
            guard let words = read(path).map(Self.words), (minWords...maxWords).contains(words) else { continue }
            fitting.append(TonightsNote(path: path, minutes: Self.minutes(words)))
            if fitting.count > skip { break }
        }
        return fitting.isEmpty ? nil : fitting[skip % fitting.count]
    }

    // MARK: The night

    /// The night [now] is in: it turns over at four, not at midnight.
    public static func night(_ now: Date, calendar: Calendar = .current) -> Day {
        let day = Day(date: now, in: calendar.timeZone)
        return calendar.component(.hour, from: now) < turnsOver ? day.adding(days: -1) : day
    }

    /// When the night after the one [now] is in begins.
    public static func turn(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: turnsOver, minute: 0, second: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(24 * 3600)
    }

    // MARK: The ring

    /// Where the note at [path] stands on the ring of [year].
    static func place(of path: String, year: Int) -> UInt64 { DrillState.fnv("\(year)\n\(path)") }

    /// Where [night] stands on the ring.
    static func place(of night: Day) -> UInt64 {
        UInt64(bitPattern: Int64(Day(year: 1970, month: 1, day: 1).days(to: night))) &* step
    }

    /// [paths] in the order [night] goes through them: from its own place on the ring, once round.
    public static func order(_ paths: [String], night: Day) -> [String] {
        let from = place(of: night)
        let ring = paths.map { (place: place(of: $0, year: night.year), path: $0) }
            .sorted { $0.place != $1.place ? $0.place < $1.place : $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
        let first = ring.firstIndex { $0.place >= from } ?? 0
        return (ring[first...] + ring[..<first]).map(\.path)
    }

    // MARK: The length

    /// The words of a note's [text] that are read: neither its front matter nor its fenced code.
    public static func words(_ text: String) -> Int {
        // By bytes: "\r\n" is one character to Swift, and would end no line.
        let lines = text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map(Substring.init)
        var start = 0
        if isRule(lines[0]), let end = lines.dropFirst().firstIndex(where: isRule) { start = end + 1 }
        var fence: (sign: UInt8, count: Int)?
        var words = 0
        for line in lines[start...] {
            guard let marks = fenceMarks(line) else {
                if fence == nil { words += wordCount(line) }
                continue
            }
            if let open = fence {
                if marks.sign == open.sign, marks.count >= open.count, marks.bare { fence = nil }
            } else {
                fence = (marks.sign, marks.count)
            }
        }
        return words
    }

    /// The minutes [words] take to read, at least one.
    public static func minutes(_ words: Int) -> Int { max(1, (words + perMinute / 2) / perMinute) }

    /// `---`, with nothing after it but white space.
    private static func isRule(_ line: Substring) -> Bool {
        line.utf8.starts(with: "---".utf8) && line.unicodeScalars.dropFirst(3).allSatisfy(\.properties.isWhitespace)
    }

    /// The fence [line] opens or closes: at most three spaces, then three or
    /// more of one sign; [bare] when nothing but white space follows.
    private static func fenceMarks(_ line: Substring) -> (sign: UInt8, count: Int, bare: Bool)? {
        let spaces = line.utf8.prefix { $0 == UInt8(ascii: " ") }.count
        let rest = line.utf8.dropFirst(spaces)
        guard spaces <= 3, let sign = rest.first, sign == UInt8(ascii: "`") || sign == UInt8(ascii: "~") else { return nil }
        let count = rest.prefix { $0 == sign }.count
        guard count >= 3 else { return nil }
        return (sign, count, line.unicodeScalars.dropFirst(spaces + count).allSatisfy(\.properties.isWhitespace))
    }

    /// The runs of letters, digits and marks of [line], one apostrophe or
    /// zero-width non-joiner inside a run being part of it. By hand: a
    /// regular expression over whole notes is slow in Swift.
    private static func wordCount(_ line: Substring) -> Int {
        var words = 0
        var inWord = false, joined = false
        for scalar in line.unicodeScalars {
            if isWordy(scalar) {
                if !inWord, !joined { words += 1 }
                inWord = true
                joined = false
            } else {
                joined = inWord && (scalar == "'" || scalar == "\u{2019}" || scalar == "\u{200C}")
                inWord = false
            }
        }
        return words
    }

    private static func isWordy(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            return ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
            .decimalNumber, .letterNumber, .otherNumber, .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default: return false
        }
    }
}
