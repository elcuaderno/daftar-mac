import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// The board's part of work items (`docs/specs/work-items.md` in
/// notes-linux, 4.3): a card moved to Waiting asks who first, by a drop,
/// a menu or the keys, as one moved to Cancelled asks why.
@MainActor
@Suite struct WorkItemsBoardTests {
    let statuses = TaskStatuses(settings: ConfigFile(text: """
        [tasks.statuses.waiting]
        symbol = "w"
        name = "Waiting"
        next = "x"
        type = "ON_HOLD"
        """))!

    func task(_ raw: String) -> VaultTask {
        VaultTask(path: "Tasks/Work.md", task: NoteParser.parse(raw + "\n").tasks[0])
    }

    @Test func aMoveToWaitingOrCancelledAsksFirst() {
        let open = task("- [ ] Release")
        #expect(BoardMoves.asks(open, .waiting("w"), statuses: statuses))
        #expect(BoardMoves.asks(open, .status("-"), statuses: statuses))
        #expect(!BoardMoves.asks(open, .status("/"), statuses: statuses))
        #expect(!BoardMoves.asks(open, .due("2026-12-02"), statuses: statuses))
        // A cancelled task moved to Cancelled again keeps its reason and is not asked.
        #expect(!BoardMoves.asks(task("- [-] Release [reason:: later] ❌ 2026-11-30"), .status("-"), statuses: statuses))
    }

    /// The Status menu names the on-hold status: Set writes that one. A
    /// move to the Waiting column keeps a task's own on-hold status.
    @Test func anOnHoldStatusChosenByNameIsTheOneWritten() throws {
        let two = try #require(TaskStatuses(settings: ConfigFile(text: """
            [tasks.statuses.waiting]
            symbol = "w"
            name = "Waiting"
            type = "ON_HOLD"
            [tasks.statuses.external]
            symbol = "b"
            name = "Blocked externally"
            type = "ON_HOLD"
            """)))
        let held = task("- [w] T")
        #expect(TaskWaiting(task: held, status: "b", chosen: true).written(two) == "b")
        #expect(TaskWaiting(task: held, status: "b").written(two) == "w")
        #expect(TaskWaiting(task: task("- [ ] T"), status: "b").written(two) == "b")
    }

    @Test func theWaitingColumnHasItsOwnColour() {
        let columns = TaskBoard.columns([task("- [w] Release")], by: .status, today: Day(year: 2026, month: 12, day: 1), statuses: statuses)
        let waiting = columns.first { $0.id == "waiting" }
        #expect(waiting?.color == Palette.yellow)
    }
}
