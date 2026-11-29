import AppKit
import DaftarCore
import SwiftUI

/// One column of the board: its header, its cards, and what a card dropped
/// on it becomes.
struct BoardColumnView: View {
    var column: TaskBoard.Column
    /// Every task on the board: a dropped card is found among them by its id.
    var tasks: [VaultTask]
    /// The board's columns, of which this is one: where its cards can move to.
    var columns: [TaskBoard.Column]
    var model: WindowModel
    /// The column a drag is over.
    @Binding var target: String?
    /// The card that has the keys.
    var focus: FocusState<String?>.Binding
    @Environment(VaultStore.self) private var store
    @Environment(\.boardPlain) private var plain

    var body: some View {
        let color = column.color
        let lit = target == column.id
        // Worked out once for the column: a card of it can go to every other column that takes a drop.
        let targets = TaskBoard.targets(from: column.id, in: columns)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9).accessibilityHidden(true)
                Text(column.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(column.tasks.count)").font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(color.opacity(0.18), in: Capsule())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(column.title), \(Spoken.count(column.tasks.count, "task"))")
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .boardGlass(.regular.tint(color.opacity(0.22)), in: .rect(cornerRadius: 12))
            BoardScroll(.vertical) {
                LazyVStack(spacing: 8) {
                    // A picture of the board is of its first cards: it has no scroll view to hold the rest.
                    ForEach(plain ? Array(column.tasks.prefix(BoardScroll<EmptyView>.plainCards)) : column.tasks) {
                        BoardCard(task: $0, targets: targets, model: model, focus: focus)
                    }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
        }
        .padding(8)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(color.opacity(lit ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color.opacity(lit ? 0.8 : 0), lineWidth: 2))
        .motionAnimation(.snappy, value: lit)
        .dropDestination(for: String.self) { ids, _ in
            guard let drop = column.drop else { return false }
            var moved = false
            for id in ids {
                guard let task = tasks.first(where: { $0.id == id }) else { continue }
                if BoardMoves.asksReason(task, drop, statuses: store.index.statuses) {
                    model.taskCancel = TaskCancel(task: task)
                    return true
                }
                withMotion(.snappy) { moved = store.moveTask(task, to: drop) || moved }
            }
            return moved
        } isTargeted: { over in
            if over, column.drop != nil { target = column.id } else if target == column.id { target = nil }
        }
    }
}

extension TaskBoard.Column {
    /// The column's colour: its dot, its count, its tint.
    @MainActor var color: Color {
        switch id {
        case "todo", "today": Palette.accent
        case "doing", "week": Palette.blue
        case "done": Palette.green
        case "overdue": Palette.red
        case "slipped": Palette.yellow
        case "tomorrow": Palette.chartreuse
        case let id where id.hasPrefix("status:"): Palette.purple
        case "later": Palette.purple
        case "cancelled", "none": Palette.muted
        default: Palette.named(NSPalette.tagColor(title))
        }
    }
}

/// A card moved to a column, by a drop, a menu or VoiceOver.
@MainActor
enum BoardMoves {
    /// A card moved to a column: to Cancelled, the reason is asked first.
    static func move(_ task: VaultTask, to drop: TaskBoard.Drop, model: WindowModel, store: VaultStore) {
        if asksReason(task, drop, statuses: store.index.statuses) { model.taskCancel = TaskCancel(task: task) }
        else { withMotion(.snappy) { _ = store.moveTask(task, to: drop) } }
    }

    /// A drop that cancels a task that is not cancelled yet.
    static func asksReason(_ task: VaultTask, _ drop: TaskBoard.Drop, statuses: TaskStatuses) -> Bool {
        guard case .status(let status, _) = drop else { return false }
        return statuses.type(status) == .cancelled && statuses.type(task.task.status) != .cancelled
    }
}
