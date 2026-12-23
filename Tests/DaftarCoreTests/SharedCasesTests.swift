import Foundation
import Testing

@testable import DaftarCore

/// The cases every app runs, `docs/specs/cases/` in daftar-linux: a line in,
/// the result out. The format is in the README there. The files in
/// `Tests/Cases` are a copy, taken by `just cases`.
@Suite struct SharedCasesTests {
    /// The version of the format this runner reads.
    static let version = 1.0
    static let copy = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Cases")

    /// The files of [folder] a runner reads, by name.
    static func files(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @Test func everySharedCaseHolds() throws {
        let files = try Self.files(Self.copy)
        #expect(!files.isEmpty)
        var names = Set<String>()
        for file in files {
            for failure in try Self.failures(Data(contentsOf: file), names: &names) {
                Issue.record("\(file.lastPathComponent): \(failure)")
            }
        }
    }

    @Test func aFileOrACaseTheRunnerCannotReadFails() throws {
        func run(_ version: Int, _ kind: String, _ more: String = "") throws -> [String] {
            let expect = #"{"amount":1,"unit":"day","when_done":false}"#
            let one = #"{"name":"a","spec":"","rule":"every day","expect":\#(expect)\#(more)}"#
            var names = Set<String>()
            return try Self.failures(Data(#"{"version":\#(version),"kind":"\#(kind)","about":"","cases":[\#(one)]}"#.utf8), names: &names)
        }
        #expect(try run(1, "repeat-rule") == [])
        #expect(throws: Failure.self) { try run(2, "repeat-rule") }
        #expect(try run(1, "repeat-rules").first?.contains("does not know the kind") == true)
        #expect(try run(1, "repeat-rule", #","zone":"UTC""#).first?.contains("does not know zone") == true)
    }

    @Test func theCopyIsTheSpecs() throws {
        let sibling = Self.copy.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "daftar-linux/docs/specs/cases")
        var specs: [URL] = []
        if FileManager.default.fileExists(atPath: sibling.path) { specs.append(sibling) }
        if let named = ProcessInfo.processInfo.environment["SPEC_CASES"], !named.isEmpty { specs.append(URL(filePath: named)) }
        let copy = try Self.files(Self.copy)
        for spec in specs {
            #expect(try Self.files(spec).map(\.lastPathComponent) == copy.map(\.lastPathComponent), "\(spec.path) has other files: run just cases")
            for file in copy {
                let its = try? Data(contentsOf: spec.appending(path: file.lastPathComponent))
                #expect(try its == Data(contentsOf: file), "\(file.lastPathComponent) of \(spec.path) is not the copy: run just cases")
            }
        }
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    /// What a file or a result says, told apart by type: true is not 1.
    enum JSON: Decodable, Equatable, CustomStringConvertible {
        case null, bool(Bool), number(Double), string(String), list([JSON]), object([String: JSON])

        init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if value.decodeNil() { self = .null }
            else if let bool = try? value.decode(Bool.self) { self = .bool(bool) }
            else if let number = try? value.decode(Double.self) { self = .number(number) }
            else if let string = try? value.decode(String.self) { self = .string(string) }
            else if let list = try? value.decode([JSON].self) { self = .list(list) }
            else { self = .object(try value.decode([String: JSON].self)) }
        }

        init(_ text: String?) { self = text.map(JSON.string) ?? .null }
        init(_ lines: [String]?) { self = lines.map { .list($0.map(JSON.string)) } ?? .null }

        var list: [JSON]? { if case .list(let list) = self { list } else { nil } }
        var object: [String: JSON]? { if case .object(let object) = self { object } else { nil } }

        var description: String {
            switch self {
            case .null: "null"
            case .bool(let bool): "\(bool)"
            case .number(let number): "\(number)"
            case .string(let string): "\"\(string)\""
            case .list(let list): "[" + list.map(\.description).joined(separator: ", ") + "]"
            case .object(let object): "{" + object.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ") + "}"
            }
        }
    }

    /// The parts of a case, each read by name, so a part no runner knows
    /// fails rather than being passed over.
    struct Parts {
        let written: [String: JSON]
        var known = Set<String>()

        init(_ json: JSON) throws {
            guard let object = json.object else { throw Failure("\(json) is no object") }
            written = object
        }

        mutating func get(_ key: String) -> JSON? {
            known.insert(key)
            return written[key]
        }

        mutating func optional(_ key: String) throws -> String? {
            guard let value = get(key) else { return nil }
            guard case .string(let text) = value else { throw Failure("\(key) is a string") }
            return text
        }

        mutating func text(_ key: String) throws -> String {
            guard let text = try optional(key) else { throw Failure("\(key) is missing") }
            return text
        }

        mutating func character(_ key: String) throws -> Character {
            let text = try text(key)
            guard let first = text.first, text.count == 1 else { throw Failure("\(key) is one character") }
            return first
        }

        mutating func day(_ key: String) throws -> Day {
            guard let day = Day(try text(key)) else { throw Failure("\(key) is a day") }
            return day
        }

        func finish() throws {
            let unknown = written.keys.filter { !known.contains($0) }.sorted()
            if !unknown.isEmpty { throw Failure("this runner does not know \(unknown.joined(separator: ", "))") }
        }
    }

    /// What is wrong with the cases of [data]; each case's name goes in [names].
    static func failures(_ data: Data, names: inout Set<String>) throws -> [String] {
        var file = try Parts(JSONDecoder().decode(JSON.self, from: data))
        let version = file.get("version")
        guard version == .number(Self.version) else { throw Failure("this runner reads version \(Self.version), not \(version ?? .null)") }
        let kind = try file.text("kind")
        _ = try file.text("about")
        let statuses = try statuses(file.get("statuses")?.list ?? [])
        guard let cases = file.get("cases")?.list, !cases.isEmpty else { throw Failure("the file has no cases") }
        try file.finish()
        var failed: [String] = []
        for one in cases {
            var parts = try Parts(one)
            let name = try parts.text("name")
            if !names.insert(name).inserted { failed.append("\(name): two cases have this name") }
            do {
                _ = try parts.text("spec")
                guard let expected = parts.get("expect") else { throw Failure("expect is missing") }
                let got = try run(kind, &parts, statuses)
                try parts.finish()
                if got != expected { failed.append("\(name):\n  expected \(expected)\n  got      \(got)") }
            } catch {
                failed.append("\(name): \(error)")
            }
        }
        return failed
    }

    /// The result of a case of [kind].
    static func run(_ kind: String, _ parts: inout Parts, _ statuses: TaskStatuses) throws -> JSON {
        switch kind {
        case "task-read":
            return TaskLine.parse(try parts.text("line"), line: 0, section: "").map(read) ?? .null
        case "task-tick":
            return JSON(TaskLine.toggled(try parts.text("line"), today: try parts.text("today"), statuses: statuses))
        case "task-status":
            return JSON(TaskLine.settingStatus(
                try parts.text("line"), to: try parts.character("status"), reason: try parts.optional("reason"), waiting: try parts.optional("waiting"),
                today: try parts.day("today"), statuses: statuses))
        case "task-postpone":
            let by = try parts.text("by")
            guard let amount = amounts[by] else { throw Failure("\(by) is no amount") }
            let moved = TaskBoard.moved(try parts.text("line"), to: .postpone(amount), today: try parts.day("today"), statuses: statuses)
            return JSON(moved?.joined(separator: "\n"))
        case "repeat-rule":
            guard let rule = Recurrence(try parts.text("rule")) else { return .null }
            let unit = switch rule.unit {
            case .day: "day"
            case .week: "week"
            case .month: "month"
            case .year: "year"
            case .jalaliMonth: "jalali_month"
            case .jalaliYear: "jalali_year"
            }
            return .object(["amount": .number(Double(rule.amount)), "unit": .string(unit), "when_done": .bool(rule.whenDone)])
        case "repeat-days":
            guard let rule = Recurrence(try parts.text("rule")) else { throw Failure("the rule is refused") }
            var from = try parts.day("from"), today = try parts.day("today")
            var days: [String] = []
            for _ in 0..<(parts.get("expect")?.list?.count ?? 1) {
                guard let next = rule.next(after: rule.whenDone ? today : from, notBefore: today) else { return .null }
                days.append(next.description)
                (from, today) = (next, next)
            }
            return JSON(days)
        default:
            throw Failure("this runner does not know the kind \(kind)")
        }
    }

    static let amounts: [String: TaskLine.Postpone] = [
        "day": .day, "2days": .twoDays, "3days": .threeDays, "week": .week, "2weeks": .twoWeeks, "month": .month,
    ]

    /// [task] as a case says it: a part it lacks is left out.
    static func read(_ task: ParsedTask) -> JSON {
        var out: [String: JSON] = ["status": .string(String(task.status)), "text": .string(task.text)]
        for (key, value) in [
            ("created", task.created), ("start", task.start), ("scheduled", task.scheduled), ("due", task.due), ("done", task.done),
            ("cancelled", task.cancelled), ("priority", task.priority), ("recurring", task.recurring), ("id", task.id),
            ("reason", task.reason), ("waiting", task.waiting), ("epic", task.epic),
        ] {
            if let value { out[key] = .string(value) }
        }
        if !task.dependsOn.isEmpty { out["depends_on"] = JSON(task.dependsOn) }
        return .object(out)
    }

    /// The vault's own statuses of a file, as the Tasks plugin's settings write them.
    static func statuses(_ written: [JSON]) throws -> TaskStatuses {
        let custom = try written.map { json in
            var status = try Parts(json)
            let item = [
                "symbol": try status.text("symbol"), "name": try status.text("name"),
                "nextStatusSymbol": try status.text("next"), "type": try status.text("type"),
            ]
            try status.finish()
            return item
        }
        let read = TaskStatuses(json: try JSONSerialization.data(withJSONObject: ["statusSettings": ["customStatuses": custom]]))
        // The four of every vault, then each of the file's: one left out would be read as to do.
        guard read.all.count == 4 + custom.count else { throw Failure("a status of the file is not read") }
        return read
    }
}
