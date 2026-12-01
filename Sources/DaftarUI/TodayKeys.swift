import AppKit
import DaftarCore
import SwiftUI

/// The keys of the Today page: a row is selected and acted on with no
/// pointer. Where a key goes is `TaskLists.Cursor`, in core; every write is
/// the store's own, which reads the line again.
@MainActor
struct TodayKeys {
    var model: WindowModel
    var store: VaultStore

    enum Action: Equatable {
        case move(Int)
        /// Space: a task is ticked, a project's heading opened or folded.
        case tick
        /// Return: the note at the task; a heading as Space.
        case open
        case edit
        case today
        case postpone
        case unfold
        case fold
        case clear
        /// N: quick add's field has the keys.
        case add
    }

    /// What a key does on the page; nil for a key that is not the page's,
    /// and for any key with ⌘, ⌃, ⌥ or ⇧, which are the window's.
    static func action(key: KeyEquivalent, modifiers: EventModifiers = []) -> Action? {
        guard modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return nil }
        switch key {
        case .downArrow, "j": return .move(1)
        case .upArrow, "k": return .move(-1)
        case .space: return .tick
        case .return: return .open
        case "e": return .edit
        case "t": return .today
        case "p": return .postpone
        case .rightArrow, "l": return .unfold
        case .leftArrow, "h": return .fold
        case .escape: return .clear
        case "n": return .add
        default: return nil
        }
    }

    /// The keys, said once at the foot of the page.
    static let legend = "↑ ↓ move  ·  Space done  ·  Return open  ·  E edit  ·  T today  ·  P postpone a day  ·  ← → fold  ·  N new task"

    /// The places of the page as it is drawn now.
    var cursor: TaskLists.Cursor {
        let groups = store.taskGroups(focus: model.focus)
        let layout = store.settings.todayLayout
        var cards = TodayCards.cards(layout).map { card in
            // Do today's rows kept back by Show all are not places: a step past its last shown row goes on to Slipped and waiting.
            let tasks = card.title == TodayCards.doToday.title ? TodayCards.doTodayRows(card.tasks(groups), model: model).shown : card.tasks(groups)
            return TaskLists.Cursor.Card(title: card.title, sections: store.taskSections(tasks), folds: card.folds)
        }
        if layout == .short {
            // Slipped and waiting's two groups, the rows they show; never folded by count, only by their heads.
            let sections = SlippedWaitingCard.sections(groups, model: model, folds: store.todayFolds.folds)
            cards.append(TaskLists.Cursor.Card(title: TodayCards.slippedWaiting, sections: sections, folds: false))
        }
        return TaskLists.Cursor(cards: cards, folds: store.todayFolds.folds)
    }

    private func select(_ id: String?, in cursor: TaskLists.Cursor) {
        model.todaySelectedAt = cursor.index(of: id) ?? model.todaySelectedAt
        if model.todaySelected != id { model.todaySelected = id }
    }

    /// Does [action]; false when the page has nothing for it, so the key goes on to the window.
    @discardableResult
    func perform(_ action: Action) -> Bool {
        let cursor = cursor
        // A row that left since the last key gives its place to the one that moved up.
        let selected = cursor.resolved(model.todaySelected, at: model.todaySelectedAt)
        switch action {
        case .move(let steps):
            guard let next = cursor.moved(from: selected, by: selected == model.todaySelected ? steps : 0) else { return false }
            select(next, in: cursor)
            return true
        case .clear:
            guard model.todaySelected != nil else { return false }
            model.todaySelected = nil
            return true
        case .add:
            model.todayAdd += 1
            return true
        default: break
        }
        guard let place = cursor.place(selected) else { return false }
        // The row that moved up into a place that left is not drawn as selected yet: the
        // key shows it selected and acts on nothing, so a tick never lands on an unseen row.
        guard place.id == model.todaySelected else {
            select(place.id, in: cursor)
            return true
        }
        select(place.id, in: cursor)
        guard let task = place.task else {
            // A project's heading: Space, Return and the arrows open and fold it.
            let open = cursor.isOpen(place)
            switch action {
            case .tick, .open: flip(place.section)
            case .unfold: if !open { flip(place.section) }
            case .fold: if open { flip(place.section) }
            default: return false
            }
            return true
        }
        switch action {
        case .tick:
            let next = cursor.after(removing: place.id)
            store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
            guard !store.readOnly else { return true }
            // The task leaves the lists, done; the remembered place is the row that moves up.
            model.todaySelected = next
        case .open:
            model.open(task.path, line: task.task.line, store: store)
        case .edit:
            guard !store.readOnly else { return refused() }
            model.taskEdit = TaskRef(path: task.path, line: task.task.line)
        case .today:
            guard !store.readOnly else { return refused() }
            let today = Day.today()
            guard task.task.day.flatMap(Day.init) != today else { return true }
            // It goes to Due today; a task under way stays in its card too.
            let next = place.card == TodayCards.inProgress.title ? place.id : cursor.after(removing: place.id)
            store.setDay(of: task, to: today)
            model.todaySelected = next
        case .postpone:
            guard !store.readOnly else { return refused() }
            guard task.task.due ?? task.task.scheduled ?? task.task.start != nil else {
                store.notice = "\(TaskRow.plain(task.task.text)) has no day to postpone."
                return true
            }
            withMotion(.snappy) { _ = store.moveTask(task, to: .postpone(.day)) }
        case .fold:
            guard place.folds else { return false }
            flip(place.section)
            // Its rows are gone from the page: the heading has the selection.
            model.todaySelected = place.section
            model.todaySelectedAt = cursor.index(of: place.section) ?? 0
        case .unfold:
            return false
        default:
            return false
        }
        return true
    }

    private func flip(_ id: String) {
        withMotion(.snappy) { store.todayFolds.flip(id) }
    }

    private func refused() -> Bool {
        store.notice = VaultStore.readOnlyNotice
        return true
    }
}
