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
    /// How wide the column is: the board shares the window among its columns.
    var width: CGFloat = 300
    var model: WindowModel
    /// The column a drag is over.
    @Binding var target: String?
    /// The column a drag is over that takes no drop.
    @Binding var refused: String?
    /// The card that has the keys.
    var focus: FocusState<String?>.Binding
    /// The card the keys are going to: the column scrolls to it when it is one of its own.
    var goal: String?
    /// A key pressed on one of the column's cards.
    var onKey: (KeyPress, VaultTask) -> KeyPress.Result = { _, _ in .ignored }
    @Environment(VaultStore.self) private var store
    @Environment(\.boardPlain) private var plain

    var body: some View {
        let color = column.color
        let lit = target == column.id
        let refusing = refused == column.id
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
            .accessibilityHint(column.refuses ?? "")
            .padding(.horizontal, 12).padding(.vertical, 8)
            .boardGlass(.regular.tint(color.opacity(0.22)), in: .rect(cornerRadius: 12))
            .help(column.refuses ?? "")
            // A card dragged over a column that takes no drop is told why it will go back.
            if refusing, let refuses = column.refuses {
                Label(refuses, systemImage: "nosign").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                    .transition(.opacity)
            }
            ScrollViewReader { scroll in
                BoardScroll(.vertical) {
                    LazyVStack(spacing: 8) {
                        // A picture of the board is of its first cards: it has no scroll view to hold the rest.
                        ForEach(plain ? Array(column.tasks.prefix(BoardScroll<EmptyView>.plainCards)) : column.tasks) { task in
                            BoardCard(task: task, targets: targets, model: model, focus: focus) { onKey($0, task) }
                        }
                    }
                    .padding(.bottom, 8)
                    // An empty column is still a place to drop a card on, and says so.
                    .overlay(alignment: .top) {
                        if column.tasks.isEmpty, column.drop != nil { BoardDropHint(color: color, lit: lit) }
                    }
                }
                .scrollIndicators(.never)
                .opacity(refusing ? 0.45 : 1)
                .onChange(of: goal) {
                    if let goal, column.tasks.contains(where: { $0.id == goal }) { scroll.scrollTo(goal) }
                }
            }
        }
        .padding(8)
        .frame(width: width)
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
                if case .waiting(let status, _) = drop {
                    model.taskWaiting = TaskWaiting(task: task, status: status)
                    return true
                }
                withMotion(.snappy) { moved = store.moveTask(task, to: drop) || moved }
            }
            return moved
        } isTargeted: { over in
            if over, column.drop != nil { target = column.id } else if target == column.id { target = nil }
            withMotion(.snappy) {
                if over, column.drop == nil { refused = column.id } else if refused == column.id { refused = nil }
            }
        }
    }
}

/// The place of the first card in an empty column that takes a drop.
struct BoardDropHint: View {
    var color: Color
    /// A drag is over the column.
    var lit: Bool

    var body: some View {
        Text("Drop a task here").font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(lit ? color.opacity(0.8) : Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .accessibilityHidden(true)
    }
}

extension TaskBoard.Column {
    /// The column's colour: its dot, its count, its tint.
    @MainActor var color: Color {
        switch id {
        case "todo", "today": Palette.accent
        case "doing", "week": Palette.blue
        case "waiting": Palette.yellow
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
    /// A card moved to a column: to Cancelled, the reason is asked first,
    /// and to Waiting, who it waits for.
    static func move(_ task: VaultTask, to drop: TaskBoard.Drop, model: WindowModel, store: VaultStore) {
        if asksReason(task, drop, statuses: store.index.statuses) { model.taskCancel = TaskCancel(task: task) }
        else if case .waiting(let status, _) = drop { model.taskWaiting = TaskWaiting(task: task, status: status) }
        else { withMotion(.snappy) { _ = store.moveTask(task, to: drop) } }
    }

    /// A drop that asks first: a reason, or who the task waits for.
    static func asks(_ task: VaultTask, _ drop: TaskBoard.Drop, statuses: TaskStatuses) -> Bool {
        if case .waiting = drop { return true }
        return asksReason(task, drop, statuses: statuses)
    }

    /// A drop that cancels a task that is not cancelled yet.
    static func asksReason(_ task: VaultTask, _ drop: TaskBoard.Drop, statuses: TaskStatuses) -> Bool {
        guard case .status(let status, _) = drop else { return false }
        return statuses.type(status) == .cancelled && statuses.type(task.task.status) != .cancelled
    }
}
