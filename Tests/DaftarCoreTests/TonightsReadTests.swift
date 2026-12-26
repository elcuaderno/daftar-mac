import Foundation
import Testing

@testable import DaftarCore

/// `docs/specs/tonights-read.md` in daftar-linux, section 7, by name. The
/// hashes and the orders are the spec's own, so an app that disagrees with
/// another is seen here.
@Suite struct TonightsReadTests {
    static let night = Day(year: 2026, month: 12, day: 26)
    static let notes = "ABCDEFGH".map { "Learning/\($0).md" }

    static func said(_ toml: String) -> TonightsRead { TonightsRead(settings: ResolvedSettings.resolved(vault: toml, computer: "")) }

    static func letters(_ paths: [String]) -> String { paths.map(Vault.title).joined() }

    @Test func theNightTurnsOverAtFour() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Madrid"))
        func at(_ hour: Int, _ minute: Int, day: Int = 27) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        #expect(TonightsRead.night(at(0, 30), calendar: calendar) == Self.night)
        #expect(TonightsRead.night(at(3, 59), calendar: calendar) == Self.night)
        #expect(TonightsRead.night(at(4, 0), calendar: calendar) == Self.night.adding(days: 1))
        #expect(TonightsRead.turn(after: at(0, 30), calendar: calendar) == at(4, 0))
        #expect(TonightsRead.turn(after: at(4, 0), calendar: calendar) == at(4, 0, day: 28))
    }

    @Test func theHashIsFnv() {
        #expect(TonightsRead.place(of: "Learning/A.md", year: 2026) == 0xf696_6349_f779_3f6c)
        #expect(TonightsRead.place(of: Self.night) == 0x2433_4e11_daa9_f751)
    }

    @Test func theOrderOfANight() {
        #expect(Self.letters(TonightsRead.order(Self.notes, night: Self.night)) == "CFDEBHAG")
        #expect(Self.letters(TonightsRead.order(Self.notes.reversed(), night: Self.night.adding(days: 1))) == "HAGCFDEB")
        #expect(TonightsRead.order([], night: Self.night).isEmpty)
    }

    @Test func aNoteThatDoesNotFitIsPassedOver() {
        let read = Self.said("[tonight]\nfolders = [\"Learning\"]\n")
        let text = { (path: String) in String(repeating: "word ", count: path == "Learning/C.md" ? 599 : 600) }
        let picked = (0..<8).compactMap { read.pick(Self.notes, night: Self.night, skip: $0, read: text)?.path }
        #expect(Self.letters(picked) == "FDEBHAGF")
        #expect(read.pick(Self.notes, night: Self.night, read: text)?.minutes == 3)
        #expect(read.pick(Self.notes, night: Self.night) { _ in String(repeating: "word ", count: 3001) } == nil)
        #expect(read.pick(Self.notes, night: Self.night) { _ in nil } == nil)
        // Only the notes the order came to are read.
        var asked: [String] = []
        _ = read.pick(Self.notes, night: Self.night, skip: 1) { asked.append($0); return text($0) }
        #expect(Self.letters(asked) == "CFD")
    }

    @Test func aNewNoteLeavesTheOrderOfTheOthers() {
        let more = TonightsRead.order(Self.notes + ["Learning/I.md"], night: Self.night)
        #expect(more.count == 9)
        #expect(more.filter { $0 != "Learning/I.md" } == TonightsRead.order(Self.notes, night: Self.night))
    }

    @Test func theFoldersAreAPath() {
        let read = Self.said("[tonight]\nfolders = [\"/Learning/\", \" / \"]\nexclude = [\"Learning/References\", \"Learning/Fruits.md\"]\n")
        #expect(read.folders == ["Learning"])
        #expect(read.takes("Learning/Go/Maps.md"))
        for path in ["Learning/Go/Go.md", "Learning2/X.md", "Learning/References/X.md", "Learning/Fruits.md", "Tasks/X.md", "learning/X.md"] {
            #expect(!read.takes(path), "\(path)")
        }
    }

    @Test func theWordsAreOfTheProse() {
        #expect(TonightsRead.words("---\ntags: a b c\n---\nDon't stop.\n\n```yaml\na: b\n```\n\nمی‌خواهم بروم\n") == 4)
        // The same with the line ends of Windows.
        #expect(TonightsRead.words("---\r\ntags: a b c\r\n---\r\nDon't stop.\r\n\r\n```yaml\r\na: b\r\n```\r\none") == 3)
        // A longer fence holds a shorter one, another sign does not close it, and one never closed runs to the end.
        #expect(TonightsRead.words("one\n````\n```\ntwo\n```\n~~~~\n````\nthree") == 2)
        #expect(TonightsRead.words("one\n~~~\ntwo\nthree") == 1)
        // Four spaces are no fence.
        #expect(TonightsRead.words("    ```\none") == 1)
        // A rule that nothing closes is no front matter.
        #expect(TonightsRead.words("---\none two") == 2)
        // One apostrophe joins; two, or one at an end, do not.
        #expect(TonightsRead.words("it’s a''b 'c' 2nd café cafe\u{301} x_y") == 9)
        #expect(TonightsRead.words("") == 0)
        #expect(TonightsRead.minutes(1000) == 5 && TonightsRead.minutes(10) == 1)
    }

    @Test func offWithNoFolders() {
        for off in ["", "[tonight]\nfolders = []\n", "[tonight]\nfolders = [\"/\"]\n"] {
            #expect(!Self.said(off).isOn)
            #expect(Self.said(off).pick(Self.notes, night: Self.night) { _ in String(repeating: "word ", count: 700) } == nil)
        }
        #expect(Self.said("[tonight]\nfolders = [\"Learning\"]\n").isOn)
        // A limit that does not fit is as not there, from the vault and from the computer.
        let wrong = "[tonight]\nmin_words = -1\nmax_words = 0\n"
        #expect(Self.said(wrong) == TonightsRead())
        #expect(TonightsRead(settings: ResolvedSettings.resolved(vault: "", computer: wrong)) == TonightsRead())
        // With the least over the most, no note fits and none is read.
        let none = Self.said("[tonight]\nfolders = [\"Learning\"]\nmin_words = 20\nmax_words = 10\n")
        #expect(none.pick(Self.notes, night: Self.night) { _ in Issue.record("read"); return "" } == nil)
    }

    @Test func aVaultMaySetIt() {
        let settings = ResolvedSettings.resolved(vault: "[tonight]\nfolders = [\"Learning\"]\nexclude = [\"Learning/Old\"]\nmin_words = 10\nmax_words = 20\n", computer: "")
        #expect(settings.fromVault == ["tonight.folders", "tonight.exclude", "tonight.min_words", "tonight.max_words"])
        let read = TonightsRead(settings: settings)
        #expect(read.exclude == ["Learning/Old"] && read.minWords == 10 && read.maxWords == 20)
    }

    @Test func aTonightRule() throws {
        let rule = try #require(MoreVaultSettingsTests.rule("tonight = true\n"))
        #expect(rule.kind == .tonight && rule.at == 21 * 60)
        #expect(rule.alertTitle == "Tonight's read")
        let note = TonightsNote(path: "Learning/Go/Maps.md", minutes: 7)
        #expect(rule.body(tonight: note) == "Maps · 7 min")
        #expect(note.folder == "Go" && TonightsNote(path: "Maps.md", minutes: 7).folder.isEmpty)
        let said = try #require(MoreVaultSettingsTests.rule("tonight = true\ntitle = \"Bed\"\nmessage = \"Read.\"\ndays = [\"mon\"]\n"))
        #expect(said.alertTitle == "Bed" && said.body(tonight: note) == "Read." && said.days == [0])
        for none in ["tonight = false\n", "tonight = \"yes\"\n", "tonight = true\nnote = \"Log.md\"\nheading = \"YYYY\"\n"] {
            #expect(MoreVaultSettingsTests.rule(none) == nil, "\(none)")
        }
    }
}
