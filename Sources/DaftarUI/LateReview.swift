import DaftarCore
import SwiftUI

/// The guided review of one window (`docs/specs/guided-review.md` in
/// daftar-linux): the late tasks as they were when it began, and what each
/// was answered. It is the window's and not the page's, which goes when a
/// note is opened from it. Nothing of it is written anywhere.
@MainActor @Observable
final class LateReview {
    private(set) var session: GuidedReview.Session
    /// An answer is being written: the editors may save first, and no second one is taken meanwhile.
    private(set) var writing = false
    /// The day's calendar is open, and the task to cancel once its reason is given: asked by a key or a button.
    var asksDay = false
    var cancels: TaskCancel?
    let root: URL?
    let day: Day
    let focus: AreaScope?
    /// The answers that can still be taken back, each with its task.
    @ObservationIgnored private var answered: [(edit: Undoable, late: GuidedReview.Late)] = []
    /// The tasks of the notes written since the index was read, so the
    /// lightest day and the priorities follow an answer at once.
    private var fresh: [String: [ParsedTask]] = [:]

    init(store: VaultStore, focus: AreaScope?, today: Day = .today()) {
        root = store.root
        day = today
        self.focus = focus
        session = GuidedReview.Session(store.lateTasks(today: today, focus: focus))
        settle(store)
    }

    /// Whether it is still the review of what [store] and the focus show today.
    func isOf(_ store: VaultStore, focus: AreaScope?) -> Bool { root == store.root && day == .today() && self.focus == focus }

    /// Finds the task to show in its note as it is now, and passes over the
    /// ones that are late no more or gone.
    func settle(_ store: VaultStore) {
        while let late = session.current {
            if let now = store.text(of: late.task.path).flatMap({ GuidedReview.find(late, in: $0, today: day, statuses: store.index.statuses) }) {
                return now == late ? () : session.found(now)
            }
            session.answer(nil)
        }
    }

    /// Writes [edit] on the task shown and goes on to the next; one that was
    /// refused is looked for again.
    func answer(_ edit: VaultStore.ReviewEdit, store: VaultStore) {
        guard !writing, !session.showsWeek, let late = session.current else { return }
        writing = true
        store.review(late.task, edit) { [weak self] receipt in
            guard let self else { return }
            writing = false
            if let receipt {
                answered.append((receipt, late))
                reread(late.task.path, store)
                withMotion(.snappy) { self.session.answer(Self.answer(edit)) }
            }
            settle(store)
        }
    }

    private static func answer(_ edit: VaultStore.ReviewEdit) -> GuidedReview.Answer? {
        switch edit {
        case .done: .done
        case .day: .moved
        case .someday: .someday
        case .dropped: .dropped
        case .priority: nil
        }
    }

    func skip(_ store: VaultStore) {
        guard !writing, !session.showsWeek else { return }
        withMotion(.snappy) { session.answer(.skipped) }
        settle(store)
    }

    func showWeek(_ shown: Bool, store: VaultStore) {
        withMotion(.snappy) { session.showsWeek = shown }
        settle(store)
    }

    /// The edits that can be taken back changed: an answer that is not among
    /// them, and whose task is late again, was undone, and its task is shown.
    func followUndo(_ store: VaultStore) {
        let gone = answered.filter { !store.undoable.contains($0.edit) }
        guard !gone.isEmpty else { return }
        answered.removeAll { !store.undoable.contains($0.edit) }
        for (_, late) in gone {
            reread(late.task.path, store)
            guard let text = store.text(of: late.task.path), let now = GuidedReview.find(late, in: text, today: day, statuses: store.index.statuses) else { continue }
            session.undo(late.id)
            session.found(now)
        }
    }

    /// The index has the notes that were written: it is read from now on.
    func followIndex() { if !fresh.isEmpty { fresh = [:] } }

    private func reread(_ path: String, _ store: VaultStore) {
        fresh[path] = store.text(of: path).map { NoteParser.parse($0).tasks }
    }

    /// The day This week moves a task to, whatever the focus is.
    func lightestDay(_ store: VaultStore) -> Day {
        let excluded = store.excluded, folders = store.settings.taskFolders, shopping = store.settings.shoppingNote
        let written = fresh.flatMap { path, tasks in path == shopping ? [] : tasks.map { VaultTask(path: path, task: $0) } }
            .filter { !TaskLists.isChecklist($0, folders: folders) }
        return GuidedReview.lightestDay(
            store.listedTasks { !excluded.contains($0) && fresh[$0] == nil } + written, today: day, statuses: store.index.statuses)
    }

    // MARK: The week ahead

    /// Today's tasks and the next seven days', each as it is in its note now.
    func week(_ store: VaultStore) -> (today: [VaultTask], days: [Upcoming.DayGroup], all: [VaultTask]) {
        let now = { (tasks: [VaultTask]) in
            tasks.map { task in
                guard let same = self.fresh[task.path]?.first(where: { $0.line == task.task.line && $0.text == task.task.text }) else { return task }
                return VaultTask(path: task.path, task: same)
            }
        }
        let today = now(store.taskGroups(today: day, focus: focus).today)
        var days = store.upcoming(today: day, focus: focus).days
        for index in days.indices { days[index].tasks = now(days[index].tasks) }
        return (today, days, today + days.flatMap(\.tasks))
    }

    /// Gives [task] ⏫, or takes its ⏫ or 🔺 off.
    func choose(_ task: VaultTask, store: VaultStore) {
        let chosen = !GuidedReview.isPriority(task)
        guard !writing, !chosen || GuidedReview.canChoose(week(store).all) else { return }
        writing = true
        store.review(task, .priority(chosen)) { [weak self] _ in
            self?.writing = false
            self?.reread(task.path, store)
        }
    }

    /// The count and the hours of the meetings with a time, today and the next seven days.
    func meetings(_ store: VaultStore) -> (count: Int, time: String) {
        let meetings = store.calendarDays(from: day, count: 8).flatMap(\.meetings).filter { !$0.allDay && store.areas.lists($0, in: focus) }
        let minutes = meetings.reduce(0) { sum, meeting in
            guard let start = meeting.start, let end = meeting.end else { return sum }
            return sum + max(0, Int(end.timeIntervalSince(start) / 60))
        }
        return (meetings.count, minutes > 0 ? DaftarCore.Timeline.duration(minutes) : "")
    }
}

extension WindowModel {
    /// Review Late Tasks…: the review under way, or a new one.
    func reviewLate(store: VaultStore) {
        guard !store.readOnly else { return store.notice = VaultStore.readOnlyNotice }
        if lateReview?.isOf(store, focus: focus) != true { lateReview = LateReview(store: store, focus: focus) }
        page = .lateReview
    }

    /// Finish and Escape: the review goes, and says what it did.
    func finishReview(store: VaultStore) {
        if let review = lateReview { store.report(review.session.summary, .info) }
        lateReview = nil
        if page == .lateReview { page = nil }
    }
}
