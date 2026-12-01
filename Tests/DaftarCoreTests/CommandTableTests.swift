import Foundation
import Testing

@testable import DaftarCore

/// The command table (`docs/specs/redesign.md` in notes-linux, section 8),
/// read from the app's copy: the spec's tests 26 to 31, by name. The app's
/// own tests (32 to 34) are in `CommandTableAppTests`.
@Suite struct CommandTableTests {
    /// The copy the app carries, `Sources/DaftarUI/Resources/commands.json`.
    static let copy = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Sources/DaftarUI/Resources/commands.json")

    static var text: String { (try? String(contentsOf: copy, encoding: .utf8)) ?? "" }

    static func table(_ text: String = CommandTableTests.text) throws -> CommandTable {
        try CommandTable.parse(Data(text.utf8))
    }

    /// The table's text with the first [old] made [new]: a broken copy to check a rule on.
    static func edited(_ old: String, _ new: String) throws -> CommandTable {
        let text = Self.text
        let range = try #require(text.range(of: old), "\(old) is not in the table")
        return try table(text.replacingCharacters(in: range, with: new))
    }

    @Test func theTableIsWellFormed() throws {
        let table = try Self.table()
        #expect(table.malformed() == [])
        #expect(table.groups.first == "Go")
        let broken = try Self.edited("\"id\": \"go.back\"", "\"id\": \"Go.Back\"").malformed()
        #expect(broken.contains { $0.hasPrefix("Go.Back is not written") }, "\(broken)")
        #expect(try Self.edited("\"title\": \"Go Forward\"", "\"title\": \"Go Back\"").malformed().contains { $0.contains("the title of another command") })
        #expect(try Self.edited("\"title\": \"Go Forward\"", "\"title\": \"Forward\"").malformed().contains { $0.contains("“Forward”") })
        // A broken file says where.
        #expect(throws: CommandTable.Failure.self) { try Self.table("{") }
        do {
            _ = try Self.edited("\"mac\": [\"⌘[\"]", "\"mac\": \"⌘[\"")
            Issue.record("a key that is no list was read")
        } catch {
            #expect("\(error)" == "go.back: mac is a list of strings or null")
        }
    }

    @Test func noTwoCommandsShareAKeyOnAPlatform() throws {
        let table = try Self.table()
        #expect(table.sharedKeys(.mac) == [])
        #expect(table.sharedKeys(.linux) == [])
        let count = { (platform: CommandTable.Platform) in table.commands.reduce(0) { $0 + $1.keys(platform).count } }
        #expect(count(.mac) == 87 && count(.linux) == 102)
        // The key a menu writes is the key: every macOS key reads as one by `KeyCombo`.
        for command in table.commands { for key in command.keys(.mac) { #expect(KeyCombo.parse(key) != nil, "\(command.id): \(key)") } }
        #expect(try Self.edited("\"linux\": [\"<Ctrl><Alt>f\"]", "\"linux\": [\"<Ctrl><Shift>H\"]").sharedKeys(.linux)
            == ["<Ctrl><Shift>h is format.highlight and edit.replace-vault"])
        #expect(try Self.edited("\"mac\": [\"⌥⌘F\"]", "\"mac\": [\"⌘⇧H\"]").sharedKeys(.mac) == ["⇧⌘H is format.highlight and edit.replace-vault"])
    }

    @Test func noCommandTakesAReservedKey() throws {
        let table = try Self.table()
        #expect(table.reservedTaken(.mac) == [])
        #expect(table.reservedTaken(.linux) == [])
        for gnome in ["<Ctrl><Alt>t", "<Ctrl><Alt>Left", "<Ctrl><Alt>Right", "<Ctrl><Alt>Up", "<Ctrl><Alt>Down"] {
            let combo = CommandTable.Combo(.linux, gnome)
            #expect(table.reserved.contains { $0.platform == .linux && CommandTable.Combo(.linux, $0.key) == combo }, "\(gnome)")
            #expect(!table.commands.contains { $0.keys(.linux).contains { CommandTable.Combo(.linux, $0) == combo } }, "\(gnome)")
        }
        #expect(!table.commands.contains { $0.keys(.mac).contains("⌥⌘T") })
        let test = try Self.edited("\"mac\": [\n", "\"mac\": [{\"key\": \"⌘L\", \"why\": \"test\"},\n")
        #expect(test.reservedTaken(.mac) == ["⌘L is reserved (test) and go.periodic-note"])
    }

    @Test func everyKeyIsWrittenAsItsMenuWritesIt() throws {
        let table = try Self.table()
        #expect(table.miswritten(.mac) == [])
        #expect(table.miswritten(.linux) == [])
        for command in table.commands { for key in command.keys(.mac) { #expect(KeyCombo.parse(key)?.text == key, "\(command.id): \(key)") } }
        #expect(CommandTable.Combo(.mac, "⌘⇧N")?.text(.mac) == "⇧⌘N")
        #expect(CommandTable.Combo(.linux, "<Shift><Control>N")?.text(.linux) == "<Ctrl><Shift>n")
        #expect(try Self.edited("\"mac\": [\"⇧⌘N\"]", "\"mac\": [\"⌘⇧N\"]").miswritten(.mac) == ["⌘⇧N of file.new-task is written ⇧⌘N"])
        // A letter in either case is the same key, and the same writing.
        #expect(CommandTable.Combo(.linux, "<Ctrl>N") == CommandTable.Combo(.linux, "<Ctrl>n"))
        #expect(try Self.edited("\"linux\": [\"<Ctrl>n\"]", "\"linux\": [\"<Ctrl>N\"]").miswritten(.linux) == [])
    }

    @Test func thePlaceKeysAreTheirNumbers() throws {
        let table = try Self.table()
        #expect(table.placeKeyProblems() == [])
        #expect(table.command("view.actual-size")?.keys(.mac) == ["⌘0"])
        #expect(table.command("view.actual-size")?.keys(.linux) == ["<Ctrl>0"])
        let moved = try Self.edited("\"mac\": [\"⌘L\"]", "\"mac\": [\"⌘3\"]").placeKeyProblems()
        #expect(moved.contains("⌘3 of go.periodic-note is a place's number"), "\(moved)")
    }

    @Test func theCopyIsTheSpecs() throws {
        let copy = try Data(contentsOf: Self.copy)
        let sibling = Self.copy.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "notes-linux/docs/specs/commands.json")
        var specs: [URL] = []
        if FileManager.default.fileExists(atPath: sibling.path) { specs.append(sibling) }
        if let named = ProcessInfo.processInfo.environment["COMMANDS_JSON"], !named.isEmpty { specs.append(URL(filePath: named)) }
        for spec in specs {
            #expect(try Data(contentsOf: spec) == copy, "\(spec.path) is not the copy: run just commands")
        }
    }

    @Test func aPlatformAndAPeriodNameTheirOwnTitle() throws {
        let table = try Self.table()
        let reveal = try #require(table.command("note.reveal"))
        #expect(reveal.title(on: .mac) == "Show in Finder" && reveal.title(on: .linux) == "Show in Files")
        let periodic = try #require(table.command("go.periodic-note"))
        #expect(periodic.title(for: .day) == "Open Today's Note" && periodic.title(for: .week) == "Open This Week's Note")
        #expect(table.command("view.inspector")?.toggle == true)
        #expect(table.command("go.inbox")?.goMenuTitle == "Inbox" && table.command("go.back")?.goMenuTitle == "Go Back")
        #expect(table.command("file.new-task")?.help == "New Task (⇧⌘N)")
        // The wave 1 releases: the focus and Updates are later on the Mac; Upcoming is not.
        let mac = table.wired(.mac)
        #expect(mac.contains("go.upcoming") && mac.contains("go.inbox") && !mac.contains("go.focus") && !mac.contains("go.updates"))
        #expect(!mac.contains("app.about") && !mac.contains("view.sidebar") && !mac.contains("file.clip"))
    }

    @Test func aRecentIdFromBeforeTheTableIsReadAsItsNewID() throws {
        let table = try Self.table()
        #expect(table.recentID("board") == "go.board")
        #expect(table.recentID("drill") == "go.review-cards")
        #expect(table.recentID("format-bold") == "format.bold")
        #expect(table.recentID("go.today") == "go.today")
        #expect(table.recentID("no-such-command") == nil)
        // Every id from before names a row of the table.
        for (old, new) in CommandTable.formerIDs { #expect(table.command(new) != nil, "\(old) → \(new)") }
    }
}
