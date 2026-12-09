import Foundation
import Testing

@testable import DaftarCore
@testable import DaftarUI

/// The cases of `day-planning.md` §5 that write the vault, 14 and 15, by
/// the same names in every app: Apply, its Undo and Clear Time go through
/// the store, on a made-up vault in a temporary folder.
@MainActor
@Suite(.serialized) struct DayPlanningStoreTests {
    let root: URL
    let store: VaultStore
    static let note = "# Work\n\n- [ ] Write the review ⏫ 📅 2026-12-09\n- [ ] Call Sara 📅 2026-12-09\n"

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-plan-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: root.appending(path: "Tasks"), withIntermediateDirectories: true)
        try Self.note.write(to: root.appending(path: "Tasks/Work.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    var text: String { (try? String(contentsOf: root.appending(path: "Tasks/Work.md"), encoding: .utf8)) ?? "" }

    /// The task whose text is [words], as the note has it now: the index reads a write a moment later.
    func task(_ words: String) throws -> VaultTask {
        let lines = text.components(separatedBy: "\n")
        let found = lines.indices.lazy.compactMap { TaskLine.parse(lines[$0], line: $0, section: "") }.first { $0.text == words }
        return VaultTask(path: "Tasks/Work.md", task: try #require(found))
    }

    @Test func applyWritesARangeAtTheStartOfTheText() throws {
        let review = try task("Write the review")
        store.applyPlan([DayPlan.Placed(task: review, start: 840, end: 900)])
        #expect(text.contains("\n- [ ] 14:00-15:00 Write the review ⏫ 📅 2026-12-09\n"))
        #expect(store.notice == "Planned 1 task" && store.noticeOffer == .undo)
        #expect(store.undoable.map(\.action) == ["Plan Day"])
        #expect(store.undoLastEdit())
        #expect(text == Self.note)
        #expect(store.notice == "Undid Plan Day")
        // Clear Time on the planned line gives it back too.
        store.applyPlan([DayPlan.Placed(task: try task("Write the review"), start: 840, end: 900)])
        store.clearTime(try task("14:00-15:00 Write the review"))
        #expect(text == Self.note)
        #expect(store.notice == "Cleared the time: Write the review")
    }

    @Test func applyRefusesALineThatMoved() throws {
        let review = try task("Write the review"), sara = try task("Call Sara")
        // The first one's line changed after the plan was made.
        try Self.note.replacingOccurrences(of: "Write the review", with: "Write the long review")
            .write(to: root.appending(path: "Tasks/Work.md"), atomically: true, encoding: .utf8)
        store.applyPlan([DayPlan.Placed(task: review, start: 840, end: 900), DayPlan.Placed(task: sara, start: 900, end: 930)])
        #expect(text.contains("- [ ] Write the long review ⏫ 📅 2026-12-09\n- [ ] 15:00-15:30 Call Sara 📅 2026-12-09"))
        #expect(store.notice == "Planned 1 task; “Write the review” changed in its note and was not planned.")
    }
}
