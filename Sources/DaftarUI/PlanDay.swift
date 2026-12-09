import DaftarCore
import SwiftUI

extension VaultStore {
    /// What Plan Day works from (`docs/specs/day-planning.md`, 3): the
    /// day's timeline with every area's meetings and timed tasks, since a
    /// meeting of another client still takes the time, and the tasks to
    /// place under the window's focus, in the plan's order.
    struct DayPlanFacts {
        var timeline: Timeline
        var tasks: [VaultTask]
    }

    /// The tasks Plan Day looks at for [day] under [focus], before the
    /// rules of `DayPlan.candidates`: Do today's, and what slipped.
    private func planned(_ day: Day, focus: AreaScope?) -> [VaultTask] {
        let groups = taskGroups(today: day, focus: focus)
        return groups.overdue + groups.today + groups.slipped + groups.inProgress
    }

    func dayPlanFacts(day: Day = .today(), focus: AreaScope?, now: Date = Date()) -> DayPlanFacts {
        let statuses = index.statuses
        let tasks = DayPlan.candidates(planned(day, focus: focus), day: day, statuses: statuses, openIDs: openTaskIDs)
        return DayPlanFacts(timeline: dayTimeline(day, now: now), tasks: tasks)
    }

    /// Whether Plan Day has a task to place on [day] under [focus]: Today's
    /// timeline shows its button only then.
    func hasTaskToPlan(day: Day = .today(), focus: AreaScope?) -> Bool {
        let statuses = index.statuses, ids = openTaskIDs
        return planned(day, focus: focus).contains { DayPlan.isCandidate($0, day: day, statuses: statuses, openIDs: ids) }
    }

    /// [day] on one axis with every area's meetings and timed tasks, as the plan goes around them.
    private func dayTimeline(_ day: Day, now: Date) -> Timeline {
        let meetings = calendarDays(from: day.adding(days: -1), count: 3).filter { $0.day <= day }.flatMap(\.meetings)
        return Timeline(
            day: day, meetings: meetings, tasks: taskGroups(today: day).today, statuses: index.statuses, zone: .current, now: now,
            workingDay: settings.workingDay, areas: areas)
    }

    /// The id of [task]'s area; nil for No area.
    func areaID(of task: VaultTask) -> String? { areas.area(of: task.path, jobs: jobNotes)?.id }

    /// The `🆔` of every open task: a task that waits on one of them is blocked.
    var openTaskIDs: Set<String> {
        if let memo = openIDsMemo, memo.generation == indexGeneration { return memo.ids }
        let statuses = index.statuses
        var ids = Set<String>()
        for note in index.notes.values {
            for task in note.parsed.tasks where task.id != nil && !statuses.type(task.status).isFinished { ids.insert(task.id!) }
        }
        openIDsMemo = (indexGeneration, ids)
        return ids
    }
}

/// Plan Day's preview (3.5): the day's tasks placed in its free time, each
/// with its length and a box to leave it out, then those that do not fit,
/// each with Postpone. Nothing is written until Apply.
struct PlanDaySheet: View {
    var model: WindowModel
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The lengths the person set, by task id.
    @ViewState private var lengths: [String: Int] = [:]
    /// The tasks left out, by id.
    @ViewState private var skipped: Set<String> = []

    var body: some View {
        let today = Day.today()
        let facts = store.dayPlanFacts(day: today, focus: model.focus)
        let settings = store.settings.plan
        let plan = DayPlan.place(facts.tasks, on: facts.timeline, areas: store.areas, settings: settings, lengths: lengths, area: store.areaID)
        let next = store.areas.nextWorkingDay(after: today, fallback: store.settings.workingDay)
        let chosen = plan.placed.filter { !skipped.contains($0.id) }
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(symbol: CommandSymbols.of("file.plan-day"), colors: [Palette.blue, Palette.accent], title: "Plan Day",
                        subtitle: subtitle(facts, plan))
            if facts.timeline.workingDay.isEmpty || facts.tasks.isEmpty {
                Text(facts.timeline.workingDay.isEmpty
                    ? "No area's hours hold today, so it has no free time to plan."
                    : "Nothing to plan: every task of the day has a time, waits, or is blocked.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.placed) { placed in
                            row(placed, settings: settings)
                        }
                        if !plan.unfit.isEmpty {
                            unfit(plan.unfit, next: next, today: today)
                        }
                    }
                    .padding(12)
                }
                .frame(minHeight: 160, maxHeight: 420)
                .insetPanel()
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Button(chosen.count == 1 ? "Apply 1 Task" : "Apply \(chosen.count) Tasks") {
                    store.applyPlan(chosen)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .tint(Palette.accent)
                .disabled(chosen.isEmpty || store.readOnly)
            }
        }
        .padding(24)
        .frame(width: 620)
    }

    private func subtitle(_ facts: VaultStore.DayPlanFacts, _ plan: DayPlan.Result) -> String {
        guard !facts.tasks.isEmpty, !facts.timeline.workingDay.isEmpty else { return "Today's tasks in its free time" }
        return "\(plan.placed.count) of \(Spoken.count(facts.tasks.count, "task")) fit in today's free time"
    }

    /// A planned task: the box that keeps it, its time, its area, its text and its length.
    private func row(_ placed: DayPlan.Placed, settings: PlanSettings) -> some View {
        let text = TaskRow.plain(placed.task.task.text)
        let length = placed.end - placed.start
        let kept = Binding { !skipped.contains(placed.id) } set: { keep in
            if keep { skipped.remove(placed.id) } else { skipped.insert(placed.id) }
        }
        return HStack(spacing: 10) {
            Toggle(isOn: kept) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel(text)
                .accessibilityHint("Plans the task when checked")
            Text("\(TaskTime.clock(placed.start))–\(TaskTime.clock(placed.end))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(Palette.accent)
                .frame(width: 96, alignment: .leading)
            if !store.areas.isEmpty {
                AreaBadgeView(badge: store.badge(of: store.areaID(of: placed.task).flatMap(store.areas.area)))
            }
            Text(text).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Button { lengths[placed.id] = max(settings.step, length - settings.step) } label: { Image(systemName: "minus") }
                    .disabled(length <= settings.step)
                    .accessibilityLabel("Shorter")
                    .help("\(settings.step) minutes shorter")
                Text(Timeline.duration(length))
                    .font(.callout.monospacedDigit())
                    .frame(width: 56)
                    .accessibilityLabel("Length \(Timeline.duration(length))")
                Button { lengths[placed.id] = min(480, length + settings.step) } label: { Image(systemName: "plus") }
                    .disabled(length + settings.step > 480)
                    .accessibilityLabel("Longer")
                    .help("\(settings.step) minutes longer")
            }
            .buttonStyle(.borderless)
        }
        .opacity(skipped.contains(placed.id) ? 0.5 : 1)
    }

    /// Does not fit: each task with Postpone to the next working day, and all of them at once.
    @ViewBuilder
    private func unfit(_ tasks: [VaultTask], next: Day, today: Day) -> some View {
        let day = RelativeDay.label(next, today: today)
        Divider().padding(.vertical, 4)
        HStack {
            Text("Does not fit").font(.headline).foregroundStyle(Palette.red)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if tasks.count > 1 {
                Button("Postpone All to \(day)") { for task in tasks { store.setDay(of: task, to: next) } }
                    .buttonStyle(.borderless)
                    .disabled(store.readOnly)
            }
        }
        ForEach(tasks) { task in
            HStack(spacing: 10) {
                Text(TaskRow.plain(task.task.text)).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Postpone to \(day)") { store.setDay(of: task, to: next) }
                    .buttonStyle(.borderless)
                    .disabled(store.readOnly)
            }
        }
    }
}
