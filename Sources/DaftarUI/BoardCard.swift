import DaftarCore
import SwiftUI

/// One task on the board: its box, its words, its note and its days. A
/// click opens the note at the task, and the card is dragged to a column.
struct BoardCard: View {
    var task: VaultTask
    /// The column's colour.
    var color: Color
    var grouping: TaskBoard.Grouping
    var model: WindowModel
    @Environment(VaultStore.self) private var store

    var body: some View {
        let rtl = TextDirection.startsRtl(task.task.text)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button {
                    store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
                } label: {
                    Image(systemName: symbol(task.task.status)).font(.body.weight(.semibold)).foregroundStyle(color)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .help(task.task.isOpen ? "Complete" : "Open again")
                Text(TaskRow.styled(task.task.text))
                    .strikethrough(!task.task.isOpen, color: .secondary)
                    .foregroundStyle(task.task.isOpen ? .primary : .secondary)
                    .lineLimit(4)
                    .multilineTextAlignment(rtl ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                TaskStatusBadge(status: task.task.status)
            }
            if let reason = task.task.reason { TaskReasonLabel(reason: reason).padding(.leading, 24) }
            HStack(spacing: 5) {
                Text(Vault.title(of: task.path)).foregroundStyle(Palette.aqua)
                if !task.task.group.isEmpty { Text("› \(task.task.group)").foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                TaskMarks(task: task.task)
                // A closed card says when it closed; an open one, when it is for.
                if !task.task.isOpen, let closed = task.task.done ?? task.task.cancelled, let day = Day(closed) {
                    Label(RelativeDay.label(day, today: .today()), systemImage: task.task.done != nil ? "checkmark" : "xmark")
                        .foregroundStyle(Palette.muted)
                        .help("\(task.task.done != nil ? "Done" : "Cancelled") \(closed)")
                } else {
                    TaskDayPills(task: task.task, closed: !task.task.isOpen)
                }
            }
            .font(.caption).lineLimit(1)
        }
        .padding(10)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 11).fill(color).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 11))
        .onTapGesture { model.open(task.path, line: task.task.line, store: store) }
        // A card is reached with Tab: Return opens its note, Space ticks it.
        .focusable(interactions: .activate)
        .onKeyPress(.return) {
            model.open(task.path, line: task.task.line, store: store)
            return .handled
        }
        .onKeyPress(.space) {
            store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
            return .handled
        }
        // For VoiceOver the card is one element: the task in words, with
        // what the mouse does as its actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Spoken.task(task.task, note: Vault.title(of: task.path), today: .today()))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the note at the task")
        .accessibilityAction(.default) { model.open(task.path, line: task.task.line, store: store) }
        .accessibilityAction(named: task.task.isOpen ? "Complete" : "Open Again") {
            store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
        }
        .accessibilityAction(named: "Edit Task") { model.taskEdit = TaskRef(path: task.path, line: task.task.line) }
        .accessibilityActions {
            ForEach(TaskBoard.columns([], by: grouping, today: .today()).filter { $0.drop != nil }) { column in
                Button("Move to \(column.title)") { BoardMoves.move(task, to: column.drop!, model: model, store: store) }
            }
        }
        .draggable(task.id) {
            Text(TaskRow.plain(task.task.text)).lineLimit(2).padding(10).frame(width: 260, alignment: .leading)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11))
        }
        .contextMenu {
            Button("Open Note") { model.open(task.path, line: task.task.line, store: store) }
            Button("Edit Task…") { model.taskEdit = TaskRef(path: task.path, line: task.task.line) }
            StatusMenu(task: task, model: model)
            PostponeMenu(task: task)
            Divider()
            ForEach(TaskBoard.columns([], by: grouping, today: .today()).filter { $0.drop != nil }) { column in
                Button("Move to \(column.title)") { BoardMoves.move(task, to: column.drop!, model: model, store: store) }
            }
        }
        .help(task.path)
    }

    private func symbol(_ status: Character) -> String {
        switch store.index.statuses.type(status) {
        case .inProgress: "square.inset.filled"
        case .done: "checkmark.square.fill"
        case .cancelled: "xmark.square"
        case .nonTask: "minus.square"
        case .todo: "square"
        }
    }
}
