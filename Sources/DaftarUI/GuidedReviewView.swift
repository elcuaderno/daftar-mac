import AppKit
import DaftarCore
import SwiftUI

/// Review Late Tasks… (`docs/specs/guided-review.md` in daftar-linux): one
/// late task and its answers, each with a key, then the next; at the end the
/// week ahead with its priorities.
struct GuidedReviewView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    @ViewState private var keys = DrillKeys()

    var body: some View {
        GuidedReviewPage(model: model, scrolls: true)
            .onAppear {
                if !store.readOnly, model.lateReview?.isOf(store, focus: model.focus) != true {
                    // A tab of the last launch, or a new focus: the review is made for what is shown now.
                    model.lateReview = LateReview(store: store, focus: model.focus)
                }
                // Back from the note, where the task may have been changed.
                model.lateReview?.settle(store)
                keys.start { handle($0) }
            }
            .onDisappear { keys.stop() }
            .onChange(of: store.undoable) { model.lateReview?.followUndo(store) }
            .onChange(of: store.revision) {
                model.lateReview?.followIndex()
                model.lateReview?.settle(store)
            }
    }

    /// A key of the page, by its place on the keyboard as the drill's are;
    /// true when it was used. What is typed into a field, a sheet or the day's calendar is not the page's.
    private func handle(_ event: NSEvent) -> Bool {
        guard model.page == .lateReview, ActiveWindow.shared.model === model, let window = event.window, window === NSApp.keyWindow,
            window.attachedSheet == nil, !model.launcherOpen, !(window.firstResponder is NSTextInputClient),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty, let review = model.lateReview
        else { return false }
        if event.keyCode == 53 {
            model.finishReview(store: store)
            return true
        }
        guard !review.session.showsWeek, let key = ReviewKey.allCases.first(where: { $0.keyCode == event.keyCode }) else { return false }
        // Held down, a key would answer for tasks nobody read.
        if !event.isARepeat { key.run(model: model, store: store) }
        return true
    }
}

/// An answer of the review, its key and its button's words.
enum ReviewKey: String, CaseIterable {
    case done = "X", today = "T", week = "W", day = "D", someday = "S", cancel = "C", skip = "→"

    var keyCode: UInt16 {
        switch self {
        case .done: 7
        case .today: 17
        case .week: 13
        case .day: 2
        case .someday: 1
        case .cancel: 8
        case .skip: 124
        }
    }

    var symbol: String {
        switch self {
        case .done: "checkmark"
        case .today: "sun.max"
        case .week: "calendar"
        case .day: "calendar.badge.plus"
        case .someday: "moon.zzz"
        case .cancel: "xmark"
        case .skip: "arrow.right"
        }
    }

    func title(week: Day, today: Day) -> String {
        switch self {
        case .done: "Done"
        case .today: "Today"
        case .week: "This Week, \(RelativeDay.label(week, today: today))"
        case .day: "Pick a Day…"
        case .someday: "Someday"
        case .cancel: "Cancel…"
        case .skip: "Skip"
        }
    }

    var help: String {
        switch self {
        case .done: "Completes the task"
        case .today: "Moves it to today"
        case .week: "Moves it to the day of the next six with the fewest tasks"
        case .day: "Moves it to a day you pick"
        case .someday: "Takes its days off"
        case .cancel: "Cancels it, with the reason"
        case .skip: "Leaves it as it is"
        }
    }

    @MainActor
    func run(model: WindowModel, store: VaultStore) {
        guard let review = model.lateReview, let late = review.session.current else { return }
        switch self {
        case .done: review.answer(.done, store: store)
        case .today: review.answer(.day(review.day), store: store)
        case .week: review.answer(.day(review.lightestDay(store)), store: store)
        case .day: review.asksDay = true
        // A repeating task needs a day to repeat from.
        case .someday: if !late.repeats { review.answer(.someday, store: store) }
        case .cancel: review.cancels = TaskCancel(task: late.task)
        case .skip: review.skip(store)
        }
    }
}

/// The page itself, with no scroll view around it, so a test draws it off screen.
struct GuidedReviewPage: View {
    @Bindable var model: WindowModel
    /// The page is its own scroll view with its header pinned (`PageScaffold`).
    var scrolls = false
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let review = model.lateReview {
            if !review.session.showsWeek, let late = review.session.current {
                LateTaskPage(model: model, review: review, late: late, scrolls: scrolls)
            } else {
                WeekAheadPage(model: model, review: review, scrolls: scrolls)
            }
        } else {
            // A read-only vault, in a tab of the last launch.
            PageScaffold(scrolls: scrolls) {
                PageHeaderView(title: Page.lateReview.title, summary: "")
            } content: {
                Text(store.readOnly ? VaultStore.readOnlyNotice : "No review is under way.").subdued()
            }
        }
    }
}

/// One late task and its answers.
private struct LateTaskPage: View {
    var model: WindowModel
    @Bindable var review: LateReview
    var late: GuidedReview.Late
    var scrolls: Bool
    @Environment(VaultStore.self) private var store

    var body: some View {
        let place = review.session.place
        let text = TaskRow.plain(late.task.task.text)
        let color = late.isLong ? Palette.red : Palette.yellow
        let days = "Late for \(Spoken.count(late.daysLate, "day"))"
        PageScaffold(scrolls: scrolls) {
            PageHeaderView(title: Page.lateReview.title, summary: PageHeader.summary(.guidedReview(at: place.at, of: place.of)), focus: model.focus == nil ? nil : model) {
                Button("Go to the Week") { review.showWeek(true, store: store) }
                    .help("The week ahead, with the late tasks left as they are")
            }
        } content: {
            Card(title: days, symbol: Page.lateReview.symbol, color: color) {
                Button { model.open(late.task.path, line: late.task.task.line, store: store) } label: {
                    Text(text)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .environment(\.layoutDirection, TextDirection.startsRtl(late.task.task.text) ? .rightToLeft : .leftToRight)
                .help("Open \(Vault.title(of: late.task.path)) at the task")
                .accessibilityHint("Opens the note at the task")
                Text(home)
                    .font(.callout).subdued()
            }
            .id(late.id)
            .transition(.opacity)
            answers
        }
        .sheet(item: $review.cancels) { request in
            CancelTaskSheet(request: request) { review.answer(.dropped(reason: $0), store: store) }
        }
    }

    /// The note, the project and the day it was for.
    private var home: String {
        let section = late.task.task.section
        return ([Vault.title(of: late.task.path)] + (section.isEmpty ? [] : [TaskText.plain(section)]) + [DayPicker.long(late.day)]).joined(separator: " · ")
    }

    private var answers: some View {
        let week = review.lightestDay(store)
        return FlowLayout(spacing: 10, lineSpacing: 10) {
            ForEach(ReviewKey.allCases.filter { !(late.repeats && $0 == .someday) }, id: \.self) { key in
                let title = key.title(week: week, today: review.day)
                Button { key.run(model: model, store: store) } label: {
                    HStack(spacing: 8) {
                        Label(title, systemImage: key.symbol)
                        Text(key.rawValue).font(.caption.monospaced()).opacity(0.7).accessibilityHidden(true)
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .disabled(review.writing)
                .help("\(key.help) (\(key.rawValue))")
                .accessibilityLabel(title)
                .accessibilityHint(key.help)
                .popover(isPresented: Binding { key == .day && review.asksDay } set: { if !$0 { review.asksDay = false } }, arrowEdge: .bottom) {
                    DayPicker(selected: nil) { day in
                        review.asksDay = false
                        review.answer(.day(day), store: store)
                    }
                    .padding(12)
                    .environment(store)
                }
            }
        }
    }
}

/// The week ahead: today's tasks and the next seven days', the meetings, and
/// a star on each task for up to three priorities.
private struct WeekAheadPage: View {
    var model: WindowModel
    var review: LateReview
    var scrolls: Bool
    @Environment(VaultStore.self) private var store

    var body: some View {
        let week = review.week(store), meetings = review.meetings(store)
        let canChoose = GuidedReview.canChoose(week.all)
        PageScaffold(scrolls: scrolls) {
            PageHeaderView(
                title: "The Week Ahead", summary: PageHeader.summary(.weekAhead(tasks: week.all.count, meetings: meetings.count, time: meetings.time)),
                help: "Today and the next 7 days", focus: model.focus == nil ? nil : model
            ) {
                if review.session.current != nil {
                    Button("Back to the Late Tasks") { review.showWeek(false, store: store) }
                }
                Button("Finish") { model.finishReview(store: store) }
                    .buttonStyle(.glassProminent)
                    .help("Close the review (Escape)")
            }
        } content: {
            Text(canChoose ? "Star up to three priorities: Plan Day places them first." : "Three priorities are chosen.")
                .font(.callout).subdued()
            if week.all.isEmpty {
                EmptyStateView(state: EmptyStates.upcoming().writable(!store.readOnly)) { model.run($0, store: store) }
            }
            if !week.today.isEmpty { card("Today", symbol: "sun.max.fill", color: Palette.accent, tasks: week.today, canChoose: canChoose) }
            ForEach(week.days, id: \.day) { group in
                card(group.title, symbol: "calendar", color: Palette.aqua, tasks: group.tasks, canChoose: canChoose)
            }
        }
    }

    private func card(_ title: String, symbol: String, color: Color, tasks: [VaultTask], canChoose: Bool) -> some View {
        Card(title: title, symbol: symbol, color: color, count: tasks.count) {
            ForEach(tasks) { task in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    star(task, canChoose: canChoose)
                    TaskRow(task: task, color: color, openTask: open) { open(task) }
                        .contextMenu { TaskRowMenu(task: task, model: model) }
                }
            }
        }
    }

    private func star(_ task: VaultTask, canChoose: Bool) -> some View {
        let chosen = GuidedReview.isPriority(task)
        let hint = chosen ? "Takes its priority off" : canChoose ? "Makes it a priority of the week" : "Three priorities are chosen"
        return Button { review.choose(task, store: store) } label: {
            Image(systemName: chosen ? "star.fill" : "star")
                .foregroundStyle(chosen ? Palette.accent : Palette.muted)
                .frame(minWidth: TaskRow.hit, minHeight: TaskRow.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!chosen && !canChoose || store.readOnly)
        .help(hint)
        .accessibilityLabel("Priority, \(TaskRow.plain(task.task.text))")
        .accessibilityValue(chosen ? "on" : "off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityHint(hint)
    }

    private func open(_ task: VaultTask) { model.open(task.path, line: task.task.line, store: store) }
}
