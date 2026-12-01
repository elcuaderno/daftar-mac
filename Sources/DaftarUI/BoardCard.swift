import DaftarCore
import SwiftUI

/// One task on the board: its box, its words, its note and its days. A
/// click takes the keys to the card, a double click or Return opens the
/// note at the task, and the card is dragged to a column. With the keys,
/// the arrows go to the next card and ⇧← ⇧→ move it, E edits it. Colour is kept
/// for what differs from card to card: the status, the priority, a day
/// that passed.
struct BoardCard: View {
    var task: VaultTask
    /// The columns the card can move to: each that takes a drop, but its own.
    var targets: [TaskBoard.Column]
    var model: WindowModel
    /// The card that has the keys, by its task's id.
    var focus: FocusState<String?>.Binding
    /// Drawn as under the pointer, for a picture: the pointer itself sets `hovered`.
    var lit = false
    /// A key the card does not take itself: the arrows, for the board.
    var onKey: (KeyPress) -> KeyPress.Result = { _ in .ignored }
    @Environment(VaultStore.self) private var store
    /// The pointer is over this card. The card's own, so that a pointer
    /// crossing the board draws two cards again and not the board.
    @ViewState private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    private static let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    /// The width the title row keeps at its end for the two buttons: the pill
    /// (two 22-point buttons, 2 apart, in 2 of padding) and its 5 from the
    /// card's edge, less the card's 10 of padding and the row's 8 of spacing,
    /// and 3 more so the words do not touch it.
    private static let actionsRoom: CGFloat = 50 + 5 - 10 - 8 + 3

    var body: some View {
        let rtl = TextDirection.startsRtl(task.task.text)
        let focused = focus.wrappedValue == task.id
        let lit = lit || hovered || focused
        // The box is the task's own status, as the task form draws it, not its column's colour.
        let look = TaskEditSheet.look(store.index.statuses.type(task.task.status))
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button(action: toggle) {
                    Image(systemName: look.symbol).font(.body.weight(.semibold)).foregroundStyle(look.color)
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
                // The two buttons stand where the badge is: it gives way to them, and the card keeps its lines.
                // Their room is kept with no badge too (a To Do task has none), or they would cover the words.
                ZStack(alignment: .trailing) {
                    Text(verbatim: " ").font(.caption2).frame(width: Self.actionsRoom).hidden().accessibilityHidden(true)
                    TaskStatusBadge(status: task.task.status).opacity(lit ? 0 : 1)
                }
            }
            if let reason = task.task.reason { TaskReasonLabel(reason: reason).padding(.leading, 24) }
            TaskWorkMarks(task: task, open: { model.open($0.path, line: $0.task.line, store: store) }).padding(.leading, 24)
            HStack(spacing: 5) {
                Text(task.task.group.isEmpty ? Vault.title(of: task.path) : "\(Vault.title(of: task.path)) › \(task.task.group)")
                    .foregroundStyle(.secondary)
                    .help(task.path)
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
        .background(Color.primary.opacity(lit ? 0.05 : 0), in: Self.shape)
        .background(Palette.panel, in: Self.shape)
        // The card with the keys has a ring of its own shape, not the system's rectangle.
        .overlay(Self.shape.strokeBorder(focused ? Palette.accent : Color.primary.opacity(HoverStyle.border(hovering: lit, contrast: contrast == .increased)), lineWidth: focused ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if lit { actions.padding(5).transition(.opacity) }
        }
        .contentShape(Self.shape)
        .onHover { hovered = $0 }
        .focusable()
        .focused(focus, equals: task.id)
        .focusEffectDisabled()
        // One click is not yet a wish to leave the board: it gives the card the keys. Two open the note.
        .onTapGesture { focus.wrappedValue = task.id }
        .simultaneousGesture(TapGesture(count: 2).onEnded(open))
        .onKeyPress(phases: .down, action: key)
        // For VoiceOver the card is one element: the task in words, with
        // what the mouse does as its actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(store.work.spoken(task, today: .today()))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the note at the task")
        .accessibilityAction(.default, open)
        .accessibilityAction(named: "Open Note", open)
        .accessibilityActions {
            if let blocker = store.work.firstBlocker(task) {
                Button("Open Blocker") { model.open(blocker.path, line: blocker.task.line, store: store) }
            }
        }
        .accessibilityAction(named: task.task.isOpen ? "Complete" : "Open Again", toggle)
        .accessibilityAction(named: "Edit Task", edit)
        .accessibilityActions { moves }
        .draggable(task.id) {
            Text(TaskRow.plain(task.task.text)).lineLimit(2).padding(10).frame(width: 260, alignment: .leading)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11))
        }
        .contextMenu {
            Button("Open Note", action: open)
            Button("Edit Task…", action: edit)
            StatusMenu(task: task, model: model)
            PostponeMenu(task: task)
            TaskWorkMenu(task: task, model: model)
            if !targets.isEmpty {
                Divider()
                moves
            }
        }
    }

    /// What a card is most often wanted for, one click away while the pointer or the keys are on it.
    private var actions: some View {
        HStack(spacing: 2) {
            action("Edit Task", "pencil", edit)
            action("Open Note", "arrow.up.right", open)
        }
        .padding(2)
        .background(Palette.background, in: Capsule())
        .clipShape(Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(Color.primary.opacity(0.1)))
    }

    private func action(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.caption.weight(.semibold)).frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(name)
        .accessibilityLabel(name)
    }

    /// "Move to" each column the card is not in: the menu's rows and VoiceOver's actions.
    private var moves: some View {
        ForEach(targets) { column in
            Button("Move to \(column.title)") {
                if let drop = column.drop { BoardMoves.move(task, to: drop, model: model, store: store) }
            }
        }
    }

    /// Return opens the note, ⌘Return and E edit the task, Space ticks it;
    /// the rest goes to the board.
    private func key(_ press: KeyPress) -> KeyPress.Result {
        let plain = press.modifiers.isDisjoint(with: [.command, .control, .option, .shift])
        switch press.key {
        case .return where press.modifiers.contains(.command): edit()
        case .return where plain: open()
        case .space where plain: toggle()
        case _ where plain && press.characters == "e": edit()
        default: return onKey(press)
        }
        return .handled
    }

    private func open() { model.open(task.path, line: task.task.line, store: store) }

    private func edit() { model.taskEdit = TaskRef(path: task.path, line: task.task.line) }

    private func toggle() { store.toggleTask(path: task.path, line: task.task.line, status: task.task.status) }
}
