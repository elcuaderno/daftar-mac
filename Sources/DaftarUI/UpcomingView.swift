import DaftarCore
import SwiftUI

/// Upcoming (⌘3, `docs/specs/redesign.md` in notes-linux, section 5): the
/// open tasks of the next seven days, a card a day with that day's
/// holidays in its title and the job search's events booked that day, then
/// the holidays of the next 45 days. The overdue and slipped tasks stay on
/// Today, so a task is never on both pages.
struct UpcomingView: View {
    @Bindable var model: WindowModel

    var body: some View {
        ScrollView {
            UpcomingPage(model: model)
                .padding(32)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }
}

/// The page itself, with no scroll view around it, so a test draws it off screen.
struct UpcomingPage: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    /// The job search's events of the seven days, read off the main thread.
    @ViewState private var events: [JobApplication] = []

    var body: some View {
        let today = Day.today()
        let upcoming = store.upcoming(today: today, focus: model.focus)
        let holidays = store.calendarEvents(from: today.adding(days: 1), to: today.adding(days: TodayLayout.holidayDays))
        let byDay = Dictionary(grouping: events) { $0.next?.day ?? today }
        let days = Set(upcoming.days.map(\.day)).union(byDay.keys.filter { $0 > today && $0 <= Upcoming.lastDay(today) }).sorted()
        VStack(alignment: .leading, spacing: 24) {
            PageHeaderView(
                title: "Upcoming", summary: PageHeader.summary(.upcoming(tasks: upcoming.count)),
                help: "The open tasks due or scheduled in the next 7 days", focus: model)
            if upcoming.isEmpty {
                if let focus = model.focus, !store.upcoming(today: today).isEmpty {
                    EmptyStateView(state: EmptyStates.narrowed(store.name(of: focus), icon: "upcoming")) { model.run($0, store: store) }
                } else {
                    EmptyStateView(state: EmptyStates.upcoming().writable(!store.readOnly)) { model.run($0, store: store) }
                }
            }
            ForEach(days, id: \.self) { day in
                let group = upcoming.days.first { $0.day == day }
                let names = holidays.filter { $0.day == day }.map(\.event.title)
                let title = ([group?.title ?? Upcoming.title(day, today: today)] + names).joined(separator: " · ")
                Card(title: title, symbol: "calendar", color: Palette.aqua, count: group?.tasks.count) {
                    ForEach(byDay[day] ?? []) { application in
                        JobEventTile(application: application, model: model, now: LocalTime(date: Date()))
                    }
                    ForEach(group?.tasks ?? []) { task in
                        TaskRow(task: task, color: Palette.aqua, openTask: openTask) { openTask(task) }
                            .contextMenu { TaskRowMenu(task: task, model: model) }
                    }
                }
            }
            if !holidays.isEmpty {
                Card(title: "Holidays ahead", symbol: "star", color: Palette.red, count: holidays.count) {
                    ForEach(holidays, id: \.self) { happening in
                        let note = store.note(of: happening.event)
                        EventRow(happening: happening, today: today, note: note) { model.open($0, store: store) }
                    }
                }
            }
        }
        .task(id: store.revision) {
            let now = LocalTime(date: Date())
            let until = LocalTime(day: Upcoming.lastDay(Day.today()).adding(days: 1))
            events = await store.jobSearch(quiet: false).upcoming(now: now, until: until).filter { $0.next.map { $0.day > now.day } == true }
        }
    }

    private func openTask(_ task: VaultTask) { model.open(task.path, line: task.task.line, store: store) }
}
