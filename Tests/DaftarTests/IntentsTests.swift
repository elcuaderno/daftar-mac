import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// The actions of Shortcuts and Spotlight (`Intents.swift`).
@MainActor
struct IntentsTests {
    /// Every place an action opens is a link the Mac answers, and built:
    /// never the "not built yet" notice that sends to Today.
    @Test func everyPlaceIsALinkTheMacHasBuilt() throws {
        for place in DaftarPlace.allCases {
            let destination = try #require(Destination(id: place.rawValue), "\(place.rawValue)")
            #expect(destination.isBuilt(on: .mac, CommandTable.shipped) == true, "\(place.rawValue)")
            #expect(DaftarPlace.caseDisplayRepresentations[place] != nil, "\(place.rawValue)")
        }
    }

    /// Add Task reads its words as Today's quick add does.
    @Test func aTaskIsReadAsQuickAddReadsIt() throws {
        let fields = try #require(TaskLists.quickTask("Call the bank", today: Day(year: 2026, month: 12, day: 2)))
        let line = try #require(TaskLine.written(fields))
        #expect(line.hasPrefix("- [ ] Call the bank"))
    }

    /// An inbox line from words is a list item; nothing is no line.
    @Test func anInboxLineIsAListItem() {
        #expect(SendToDaftar.scratchpadLine(text: "Buy bread", url: nil) == "- Buy bread")
        #expect(SendToDaftar.scratchpadLine(text: "  ", url: nil) == nil)
    }
}

/// Complete Task, Postpone Task and Search Notes on a made-up vault.
@MainActor
@Suite(.serialized) struct TaskIntentsTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-intents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Tasks"), withIntermediateDirectories: true)
        try "## Home\n\n- [ ] Call the bank 📅 2026-12-02\n- [ ] Water the plants\n"
            .write(to: root.appending(path: "Tasks/Home.md"), atomically: true, encoding: .utf8)
        try "# Garden\n\nThe tomatoes need stakes this spring.\n".write(to: root.appending(path: "Garden.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    func text(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }

    /// The actions find this test's store, and the app's again after.
    func withStore<T>(_ body: () async throws -> T) async rethrows -> T {
        let kept = DaftarServices.shared.store
        DaftarServices.shared.store = { self.store }
        defer { DaftarServices.shared.store = kept }
        return try await body()
    }

    func entity(_ words: String) throws -> TaskEntity {
        TaskEntity(try #require(store.index.tasks.first { $0.task.text.contains(words) }))
    }

    @Test func completeTicksTheTaskWithTodaysDate() async throws {
        let bank = try entity("Call the bank")
        #expect(try await withStore { try await DaftarTaskIntents.complete(bank) } == "Call the bank")
        for _ in 0..<40 where !(try text("Tasks/Home.md")).contains("- [x]") { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try text("Tasks/Home.md").contains("- [x] Call the bank 📅 2026-12-02 ✅ \(Day.today())"))
        #expect(try text("Tasks/Home.md").contains("- [ ] Water the plants"))
    }

    /// A task chosen before its note changed is never written: the line holds other words now.
    @Test func aTaskWhoseLineChangedIsRefused() async throws {
        var bank = try entity("Call the bank")
        bank.text = "Call the bank about the card"
        let before = try text("Tasks/Home.md")
        await #expect(throws: DaftarIntentError.self) { try await withStore { try await DaftarTaskIntents.complete(bank) } }
        await #expect(throws: DaftarIntentError.self) { try await withStore { try await DaftarTaskIntents.postpone(bank, by: .day) } }
        #expect(try text("Tasks/Home.md") == before)
    }

    /// The due day is 2026-12-02: from then on it is past, and a past day
    /// moves on from today, so the week is counted from the later of the two.
    @Test func postponeMovesTheDueDay() async throws {
        let bank = try entity("Call the bank")
        let due = max(Day(year: 2026, month: 12, day: 2), Day.today()).adding(days: 7).description
        _ = try await withStore { try await DaftarTaskIntents.postpone(bank, by: .week) }
        for _ in 0..<40 where !(try text("Tasks/Home.md")).contains(due) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try text("Tasks/Home.md").contains("Call the bank 📅 \(due)"))
    }

    @Test func aTaskWithNoDayIsNotPostponed() async throws {
        let plants = try entity("Water the plants")
        await #expect(throws: DaftarIntentError.self) { try await withStore { try await DaftarTaskIntents.postpone(plants, by: .day) } }
    }

    @Test func searchFindsANoteByItsWords() async throws {
        let found = try await withStore { try await DaftarTaskIntents.search("tomatoes stakes") }
        #expect(found.map(\.id) == ["Garden.md"])
    }

    @Test func everySpanIsAPostponeOfTheBoard() {
        #expect(PostponeSpan.allCases.map(\.postpone) == TaskLine.Postpone.allCases)
        #expect(PostponeSpan.allCases.allSatisfy { PostponeSpan.caseDisplayRepresentations[$0] != nil })
    }
}
