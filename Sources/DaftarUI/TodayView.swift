import AppKit
import DaftarCore
import SwiftUI

/// Today: what has to be done now, on the day's timeline of meetings and
/// free time, then what slipped and what is ahead. The order and the chips
/// are `TodayLayout`'s, in core.
struct TodayView: View {
    @Bindable var model: WindowModel

    /// Where the page was when it was left: this view goes each time a
    /// note is opened from it, and Back comes to the same row.
    @ViewState private var position: ScrollPosition
    @FocusState private var keyed: Bool
    @Environment(VaultStore.self) private var store

    init(model: WindowModel) {
        self.model = model
        _position = ViewState(initialValue: ScrollPosition(y: model.todayScroll))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                TodayPage(model: model) { section in
                    withMotion(.snappy) { proxy.scrollTo(section, anchor: .top) }
                }
                .padding(32)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                model.todayScroll = max(0, y)
            }
            // The page has the keys while it is shown (`TodayKeys`): a row is selected and acted on with no pointer.
            .focusable()
            .focusEffectDisabled()
            .focused($keyed)
            .onKeyPress(phases: [.down, .repeat]) { press in
                // Only while the page itself has the keys: a key typed in quick add's field comes here
                // first, and j, Space or Return there would move, tick or open a row instead of being typed.
                guard !model.todayTyping, let action = TodayKeys.action(key: press.key, modifiers: press.modifiers) else { return .ignored }
                return TodayKeys(model: model, store: store).perform(action) ? .handled : .ignored
            }
            .onChange(of: model.todaySelected) { _, selected in
                // No anchor: the page moves only as far as the row needs.
                if let selected { withMotion(.snappy) { proxy.scrollTo(selected) } }
            }
            .onAppear(perform: takeKeys)
            .onChange(of: model.isShown) { takeKeys() }
            // Escape in quick add's field.
            .onChange(of: model.todayKeysBack) { takeKeys() }
            // A note took the page's place: its page has the keys, which this one let go of only now.
            .onDisappear {
                let model = model
                Task { @MainActor in
                    for wait in [0, 50, 100, 200] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        model.claimKeys(model.focused)
                    }
                }
            }
        }
    }

    /// The keys, when the page is on screen and no sheet is over it: in a
    /// new tab, back in a tab left on it, and after a note (`HomeView.takeKeys`).
    private func takeKeys() {
        guard model.isShown else { return }
        // After SwiftUI has put the page in the window.
        DispatchQueue.main.async {
            guard model.isShown, model.showsToday else { return }
            if let window = NSApp.keyWindow, window.attachedSheet != nil { return }
            keyed = true
        }
    }
}

/// The page itself, with no scroll view around it: a test draws it off
/// screen, where a scroll view comes out blank.
struct TodayPage: View {
    @Bindable var model: WindowModel
    /// Brings a card of the page into view: a chip's click.
    var jump: (TodayLayout.Section) -> Void = { _ in }
    @Environment(VaultStore.self) private var store

    /// What the page is drawn from, read once a drawing.
    private struct Facts {
        var today: Day
        var day: CalendarDay?
        var yesterday: CalendarDay?
        var groups: VaultStore.TaskGroups
        var coming: [CalendarEvents.Happening]
        /// "Tomorrow starts at 09:30: Standup", when tomorrow has a timed meeting.
        var tomorrow: String?
        var counts: TodayLayout.Counts
    }

    private var facts: Facts {
        let today = Day.today()
        // The day before too: a meeting late in it can run past midnight.
        let days = store.calendarDays(from: today.adding(days: -1), count: 3)
        let day = days.first { $0.day == today }
        let groups = store.taskGroups(today: today)
        let coming = store.calendarEvents(from: today, to: today.adding(days: Self.holidayDays))
        let now = Date()
        var counts = TodayLayout.Counts(groups)
        counts.timeline = day != nil || groups.today.contains { TaskTime.parse($0.task.text) != nil }
        counts.meetings = day?.meetings.count ?? 0
        counts.joinable = day?.meetings.count { meeting in
            meeting.join.map(Vault.leavesTheApp) == true && (meeting.end ?? .distantFuture) > now
        } ?? 0
        counts.free = day?.free
        counts.holidays = coming.count
        counts.cards = store.drill.counts.due
        var folder: ObjCBool = false
        counts.calendar = store.url(of: CalendarWeek.folder).map { FileManager.default.fileExists(atPath: $0.path, isDirectory: &folder) && folder.boolValue } ?? false
        let first = days.first { $0.day == today.adding(days: 1) }?.meetings.first { !$0.allDay }
        return Facts(
            today: today, day: day, yesterday: days.first { $0.day == today.adding(days: -1) }, groups: groups, coming: coming,
            tomorrow: first.map { "Tomorrow starts at \($0.start!.formatted(date: .omitted, time: .shortened)): \($0.title)" }, counts: counts)
    }

    var body: some View {
        let facts = facts
        let sections = TodayLayout.sections(facts.counts)
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                PageHeaderView(title: "Today", summary: PageHeader.summary(.today(
                    day: facts.today, persian: store.settings.persianCalendar ? Jalali.long(facts.today) : nil, meetings: facts.counts.meetings,
                    overdue: facts.groups.overdue.count, due: facts.groups.today.count, free: facts.counts.free.flatMap { $0.isEmpty ? nil : $0 })))
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(TodayLayout.chips(facts.counts)) { chip($0) }
                    ForEach(facts.coming.filter { $0.day == facts.today }) { happening in
                        eventChip(happening.event)
                    }
                }
            }
            // Quick add stands over the first list of tasks, or the calm card in their place.
            // It is one view whatever the sections are: the first task added on a clear day turns
            // the calm card into Due today, and the field keeps its keys and its "Added to" line.
            let addsBefore = sections.firstIndex { $0 == .calm || TodayLayout.taskSections.contains($0) } ?? sections.count
            ForEach(sections[..<addsBefore], id: \.self) { section in
                part(section, facts, meetingsListed: sections.contains(.meetings))
                    .id(section)
            }
            TodayQuickAdd(model: model)
            ForEach(sections[addsBefore...], id: \.self) { section in
                part(section, facts, meetingsListed: sections.contains(.meetings))
                    .id(section)
            }
            if sections.contains(where: TodayLayout.taskSections.contains) {
                Text(TodayKeys.legend)
                    .font(.caption).faint()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityLabel("Keys: arrows move, Space completes, Return opens the note, E edits, T moves to today, P postpones a day, left and right fold, N adds a task")
            }
        }
    }

    /// The days of `calendar.place` the card lists, from today on.
    static let holidayDays = 45

    @ViewBuilder
    private func part(_ section: TodayLayout.Section, _ facts: Facts, meetingsListed: Bool) -> some View {
        let groups = facts.groups
        switch section {
        case .timeline:
            TimelineCard(
                model: model, day: facts.today, meetings: (facts.yesterday?.meetings ?? []) + (facts.day?.meetings ?? []),
                tasks: groups.today, footnote: meetingsListed ? nil : facts.tomorrow)
        case .calm:
            EmptyStateView(state: EmptyStates.doToday(store.index.tasks, today: facts.today, statuses: store.index.statuses), compact: true) {
                model.run($0, store: store)
            }
            .padding(16)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: Metrics.radiusLarge, style: .continuous))
        case .overdue:
            TaskListCard(title: TodayCards.overdue.title, symbol: "exclamationmark.circle.fill", tasks: groups.overdue, color: Palette.red, model: model, folds: TodayCards.overdue.folds)
        case .today:
            TaskListCard(title: TodayCards.today.title, symbol: "sun.max.fill", tasks: groups.today, color: Palette.accent, model: model, folds: TodayCards.today.folds)
        case .inProgress:
            TaskListCard(title: TodayCards.inProgress.title, symbol: "circle.lefthalf.filled", tasks: groups.inProgress, color: Palette.purple, model: model)
        case .meetings:
            Card(title: "Meetings", symbol: "calendar", color: Palette.blue) {
                if let day = facts.day {
                    // A week note the phone wrote before today: the meetings may have changed since.
                    if let modified = store.index.notes[CalendarWeek.path(for: facts.today)]?.modified,
                        let written = EmptyStates.written(Day(date: modified, in: .current), today: facts.today)
                    {
                        Text(written).font(.caption).foregroundStyle(.secondary)
                    }
                    if day.meetings.isEmpty {
                        Text("No meetings today.").foregroundStyle(.secondary)
                    }
                    ForEach(day.meetings) { MeetingRow(meeting: $0) }
                } else {
                    EmptyStateView(state: EmptyStates.calendarNotSynced(folder: CalendarWeek.folder), compact: true) { model.run($0, store: store) }
                }
                if let tomorrow = facts.tomorrow {
                    Divider()
                    Text(tomorrow).font(.callout).foregroundStyle(.secondary)
                }
            }
        case .slipped:
            TaskListCard(
                title: TodayCards.slipped.title, symbol: "hourglass", tasks: groups.slipped, color: Palette.yellow, model: model,
                note: "Scheduled for a day that has passed, with no due date.")
        case .waiting:
            TaskListCard(
                title: TodayCards.waiting.title, symbol: "pause.circle.fill", tasks: groups.waiting, color: Palette.muted, model: model,
                note: "Open, with a reason, and no day ahead.")
        case .upcoming:
            TaskListCard(title: TodayCards.upcoming.title, symbol: "calendar.badge.clock", tasks: groups.upcoming, color: Palette.aqua, model: model)
        case .jobs:
            NextJobEventCard(model: model)
        case .review:
            ReviewCard(model: model)
        case .holidays:
            HolidaysCard(model: model, coming: facts.coming, today: facts.today)
        }
    }

    /// A chip's icon and colour, and the name of the card it goes to.
    static func look(_ kind: TodayLayout.Chip.Kind) -> (symbol: String, color: Color) {
        switch kind {
        case .meetings: ("calendar", Palette.blue)
        case .free: ("clock", Palette.green)
        case .due: ("sun.max.fill", Palette.accent)
        case .nothingDue: ("checkmark.circle.fill", Palette.green)
        case .overdue: ("exclamationmark.circle.fill", Palette.red)
        case .slipped: ("hourglass", Palette.yellow)
        case .inProgress: ("circle.lefthalf.filled", Palette.purple)
        case .done: ("checkmark.circle.fill", Palette.green)
        case .cards: ("rectangle.on.rectangle.angled", Palette.green)
        }
    }

    static func title(_ section: TodayLayout.Section) -> String {
        switch section {
        case .timeline: "Timeline"
        case .calm: "Nothing due today"
        case .overdue: "Overdue"
        case .today: "Due today"
        case .inProgress: "In progress"
        case .meetings: "Meetings"
        case .slipped: "Slipped"
        case .waiting: "Waiting"
        case .upcoming: "Next 7 days"
        case .jobs: "Next in the job search"
        case .review: "Weekly review"
        case .holidays: "Holidays and feasts"
        }
    }

    /// A chip of the summary: one that names a card of the page goes to it.
    @ViewBuilder
    private func chip(_ chip: TodayLayout.Chip) -> some View {
        let look = Self.look(chip.kind)
        let drawn = Chip(text: chip.text, symbol: look.symbol, color: look.color)
        if chip.kind == .cards {
            Button { model.showsDrill = true } label: { drawn }
                .buttonStyle(.plain)
                .help("Review the cards due")
                .accessibilityHint("Opens Review Cards")
        } else if let target = chip.target {
            Button { jump(target) } label: { drawn }
                .buttonStyle(.plain)
                .help("Go to \(Self.title(target))")
                .accessibilityHint("Goes to \(Self.title(target))")
        } else if chip.kind == .done {
            drawn.help("Tasks done in the seven days that end today")
        } else {
            drawn
        }
    }

    /// A chip for an event of today, red for a holiday; a click opens its
    /// note when the vault has one.
    @ViewBuilder
    private func eventChip(_ event: CalendarEvents.Event) -> some View {
        let chip = Chip(text: event.title, symbol: event.holiday ? "flag.fill" : "sparkles", color: event.holiday ? Palette.red : Palette.aqua)
            .accessibilityLabel(event.holiday ? "\(event.title), a holiday" : event.title)
        if let path = store.note(of: event) {
            Button { model.open(path, store: store) } label: { chip }
                .buttonStyle(.plain)
                .help("Open \(event.title)")
        } else {
            chip.help(event.local)
        }
    }
}

/// The holidays and feasts ahead: the next three, and the rest when asked.
struct HolidaysCard: View {
    var model: WindowModel
    var coming: [CalendarEvents.Happening]
    var today: Day
    @Environment(VaultStore.self) private var store
    @ViewState private var whole = false

    var body: some View {
        let cut = TodayLayout.holidays(coming, whole: whole)
        Card(title: "Holidays and feasts", symbol: "star.fill", color: Palette.red) {
            ForEach(cut.shown) { happening in
                EventRow(happening: happening, today: today, note: store.note(of: happening.event)) {
                    model.open($0, store: store)
                }
            }
            if coming.count > TodayLayout.holidaysShown {
                Button { withMotion(.snappy) { whole.toggle() } } label: {
                    Label(whole ? "Show fewer" : "Show all \(coming.count)", systemImage: whole ? "chevron.up" : "chevron.down")
                        .font(.callout).foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(whole ? "Shows the next three only" : "Shows every holiday of the next \(TodayPage.holidayDays) days")
            }
        }
    }
}

/// A row that wraps: each child at its own size, on the next line when the
/// row is full. The places are `Flow`'s, in core.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    private func sizes(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { view in
            let own = view.sizeThatFits(.unspecified)
            let fitted = own.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : own
            // Whole points: a chip at a fraction of a point has its border cut at the edge.
            return CGSize(width: fitted.width.rounded(.up), height: fitted.height.rounded(.up))
        }
    }

    private func place(_ sizes: [CGSize], width: CGFloat) -> Flow.Placement {
        Flow.place(sizes.map { Flow.Size(width: $0.width, height: $0.height) }, width: width, spacing: spacing, lineSpacing: lineSpacing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let placed = place(sizes(subviews, width: width), width: width)
        return CGSize(width: placed.size.width, height: placed.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(subviews, width: bounds.width)
        let placed = place(sizes, width: bounds.width)
        for (index, view) in subviews.enumerated() {
            let origin = placed.origins[index]
            view.place(
                at: CGPoint(x: bounds.minX + origin.width, y: bounds.minY + origin.height), anchor: .topLeading,
                proposal: ProposedViewSize(sizes[index]))
        }
    }
}

/// A rounded group in its own colour: a tinted icon, a count, and a soft
/// wash of the colour behind it.
struct Card<Content: View>: View {
    var title: String
    var symbol: String
    var color: Color = Palette.accent
    var count: Int?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(LinearGradient(colors: [color, color.opacity(0.7)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(title).font(.headline).foregroundStyle(color)
                if let count {
                    Text("\(count)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(color)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(color.opacity(0.16), in: Capsule())
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [color.opacity(0.10), color.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.25)))
    }
}

/// A small coloured pill with an icon: the summary under the date.
struct Chip: View {
    var text: String
    var symbol: String
    var color: Color

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.3)))
            .accessibilityElement(children: .combine)
    }
}

/// The day's meetings and timed tasks on one axis of hours, with the free
/// time between them and a line at now: `today-timeline.md` §5 in
/// notes-linux's `docs/specs`. A minute is a point.
struct TimelineCard: View {
    var model: WindowModel
    var day: Day
    var meetings: [Meeting]
    var tasks: [VaultTask]
    /// A line under the axis: when tomorrow starts, on a page with no list of meetings to say it.
    var footnote: String?
    @Environment(VaultStore.self) private var store

    /// The height of one line of a box's text: the shortest box.
    static let line: CGFloat = 18
    static let hoursWidth: CGFloat = 42

    var body: some View {
        TimelineView(.everyMinute) { context in
            let timeline = DaftarCore.Timeline(
                day: day, meetings: meetings, tasks: tasks, statuses: store.index.statuses, zone: .current, now: context.date,
                workingDay: store.settings.workingDay)
            Card(title: "Timeline", symbol: "clock", color: Palette.blue) {
                if !timeline.allDay.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(timeline.allDay.enumerated()), id: \.offset) { _, meeting in
                            Chip(text: meeting.title, symbol: "calendar", color: meeting.busyOnly ? Palette.muted : Palette.blue)
                                .opacity(meeting.tentative ? 0.6 : 1)
                                .help(Self.details(meeting))
                                .accessibilityLabel("All day, \(meeting.title)")
                        }
                    }
                }
                axis(timeline)
                    .padding(.vertical, 8)
                if let footnote {
                    Text(footnote).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func axis(_ timeline: DaftarCore.Timeline) -> some View {
        let height = CGFloat(timeline.end - timeline.start)
        let hours = Array(stride(from: timeline.start, through: timeline.end, by: 60))
        return HStack(alignment: .top, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                ForEach(hours, id: \.self) { minute in
                    Text(Self.clock(minute))
                        .font(.caption2.monospacedDigit())
                        .faint()
                        .offset(y: CGFloat(minute - timeline.start) - 7)
                }
            }
            .frame(width: Self.hoursWidth, height: height, alignment: .topTrailing)
            .accessibilityHidden(true)
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(hours, id: \.self) { minute in
                        Rectangle()
                            .fill(Color.secondary.opacity(0.2))
                            .frame(width: width, height: 1)
                            .offset(y: CGFloat(minute - timeline.start))
                    }
                    .accessibilityHidden(true)
                    ForEach(timeline.free, id: \.self) { free in
                        freeBand(free, width: width)
                            .offset(y: CGFloat(free.start - timeline.start))
                    }
                    // In order of start: a later box is drawn over an earlier one.
                    ForEach(timeline.items) { item in
                        let lane = width / CGFloat(max(item.lanes, 1))
                        box(item, height: max(CGFloat(item.end - item.start), Self.line))
                            .frame(width: max(lane - 3, 1), height: max(CGFloat(item.end - item.start), Self.line))
                            .opacity(item.past ? 0.5 : 1)
                            .offset(x: lane * CGFloat(item.lane), y: CGFloat(item.start - timeline.start))
                    }
                    if let now = timeline.now {
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Palette.red).frame(width: width, height: 1.5)
                            Circle().fill(Palette.red).frame(width: 8, height: 8).offset(x: -4)
                        }
                        .frame(width: width, height: 8)
                        .offset(y: CGFloat(now - timeline.start) - 4)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Now, \(Self.clock(now))")
                    }
                }
            }
            .frame(height: height)
        }
    }

    private func freeBand(_ free: DaftarCore.Timeline.Free, width: CGFloat) -> some View {
        let height = CGFloat(free.minutes)
        let label = "free \(DaftarCore.Timeline.duration(free.minutes))"
        return Rectangle()
            .fill(Palette.green.opacity(0.08))
            .frame(width: width, height: height)
            .overlay(alignment: .topLeading) {
                if height >= Self.line {
                    Text(label)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Palette.green)
                        .padding(.horizontal, 6).padding(.top, 2)
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Self.clock(free.start))–\(Self.clock(free.end)), \(label)")
    }

    @ViewBuilder
    private func box(_ item: DaftarCore.Timeline.Item, height: CGFloat) -> some View {
        if let meeting = item.meeting {
            meetingBox(item, meeting, height: height)
        } else if let task = item.task {
            taskBox(item, task, height: height)
        }
    }

    /// Lines of text a box [height] tall holds, at least one.
    private static func lines(_ height: CGFloat) -> Int { max(1, Int((height - 4) / 15)) }

    @ViewBuilder
    private func meetingBox(_ item: DaftarCore.Timeline.Item, _ meeting: Meeting, height: CGFloat) -> some View {
        let color = meeting.busyOnly ? Palette.muted : Palette.blue
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let label = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Self.ownTime(meeting, item))
                .monospacedDigit()
                .foregroundStyle(color)
                .fixedSize()
            Text(item.title)
                .foregroundStyle(meeting.busyOnly ? .secondary : .primary)
                .lineLimit(Self.lines(height))
        }
        .font(.caption.weight(item.current ? .semibold : .regular))
        .padding(.horizontal, 6).padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(color.opacity(meeting.tentative ? 0.07 : 0.18), in: shape)
        .overlay(
            shape.strokeBorder(
                color.opacity(meeting.tentative ? 0.45 : 0.7), style: StrokeStyle(lineWidth: 1, dash: meeting.tentative ? [4, 3] : []))
        )
        .clipShape(shape)
        .contentShape(shape)
        let spoken = "\(Self.ownTime(meeting, item).replacingOccurrences(of: "–", with: " to ")), \(meeting.title)"
        if let join = meeting.join, Vault.leavesTheApp(join) {
            Button { NSWorkspace.shared.open(join) } label: { label }
                .buttonStyle(.plain)
                .help(Self.details(meeting, joins: true))
                .accessibilityLabel(spoken)
                .accessibilityValue(Self.state(item, meeting))
                .accessibilityHint("Joins the meeting")
        } else {
            label
                .help(Self.details(meeting))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityValue(Self.state(item, meeting))
        }
    }

    private func taskBox(_ item: DaftarCore.Timeline.Item, _ task: VaultTask, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button {
                store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
            } label: {
                Image(systemName: store.index.statuses.type(task.task.status) == .inProgress ? "square.inset.filled" : "square")
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.accent)
            }
            .buttonStyle(.plain)
            .help("Complete")
            .accessibilityLabel(TaskRow.plain(item.title))
            .accessibilityValue(Spoken.status(task.task.status))
            .accessibilityAddTraits(.isToggle)
            .accessibilityHint("Completes the task")
            Button { model.open(task.path, line: task.task.line, store: store) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Self.clock(item.start))–\(Self.clock(item.end))")
                        .monospacedDigit()
                        .foregroundStyle(Palette.accent)
                        .fixedSize()
                    Text(TaskRow.plain(item.title))
                        .lineLimit(Self.lines(height))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(Vault.title(of: task.path)) at the task")
            .accessibilityLabel("\(Self.clock(item.start)) to \(Self.clock(item.end)), \(TaskRow.plain(item.title))")
            .accessibilityHint("Opens the note at the task")
        }
        .font(.caption.weight(item.current ? .semibold : .regular))
        .padding(.horizontal, 6).padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.accent.opacity(0.18), in: shape)
        .overlay(shape.strokeBorder(Palette.accent.opacity(0.7)))
        .clipShape(shape)
        .contextMenu { TaskRowMenu(task: task, model: model) }
    }

    /// `09:30`; 1440 is `24:00`.
    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// A meeting's own start and end on this Mac's clock, not the times cut at
    /// midnight: the 00:00–01:00 box of a meeting from 23:00 says `23:00–01:00`.
    static func ownTime(_ meeting: Meeting, _ item: DaftarCore.Timeline.Item) -> String {
        guard let start = meeting.start, let end = meeting.end else { return "\(clock(item.start))–\(clock(item.end))" }
        let calendar = Calendar.current
        func minute(_ date: Date) -> Int {
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        return "\(clock(minute(start)))–\(clock(minute(end)))"
    }

    /// The tooltip of a meeting: its calendars and what it overlaps.
    static func details(_ meeting: Meeting, joins: Bool = false) -> String {
        var lines: [String] = []
        if !meeting.calendars.isEmpty { lines.append(meeting.calendars.joined(separator: ", ")) }
        if meeting.tentative { lines.append("Maybe") }
        if meeting.busyOnly { lines.append("Busy only") }
        if let overlaps = meeting.overlaps { lines.append("Overlaps \(overlaps)") }
        if joins { lines.append("Click to join") }
        return lines.isEmpty ? meeting.title : lines.joined(separator: "\n")
    }

    private static func state(_ item: DaftarCore.Timeline.Item, _ meeting: Meeting) -> String {
        var parts = [item.current ? "now" : item.past ? "finished" : "", meeting.tentative ? "maybe" : "", meeting.busyOnly ? "busy only" : ""]
        if let overlaps = meeting.overlaps { parts.append("overlaps \(overlaps)") }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct MeetingRow: View {
    var meeting: Meeting
    /// The time as wide as it is, not a column: the menu bar's narrow popover.
    var compact = false

    var body: some View {
        let now = Date()
        let past = (meeting.end ?? .distantFuture) < now
        let live = !past && (meeting.start ?? .distantFuture) <= now
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            // A bar in the meeting's state: now, next, or done.
            RoundedRectangle(cornerRadius: 2)
                .fill(live ? Palette.accent : past ? Palette.muted.opacity(0.5) : Palette.blue)
                .frame(width: 4, height: 18)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                .accessibilityHidden(true)
            Text(time)
                .font(.callout.monospacedDigit().weight(live ? .semibold : .regular))
                .foregroundStyle(live ? Palette.accent : past ? .secondary : Palette.blue)
                .lineLimit(1)
                .frame(width: compact ? nil : 140, alignment: .leading)
                .fixedSize(horizontal: compact, vertical: false)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(meeting.title).fontWeight(live ? .semibold : .regular)
                    if live {
                    Text("now").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Palette.accent, in: Capsule())
                }
                if meeting.tentative {
                    Text("maybe").font(.caption).foregroundStyle(Palette.purple)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Palette.purple.opacity(0.15), in: Capsule())
                }
                }
                .foregroundStyle(meeting.busyOnly || past ? .secondary : .primary)
                if let overlaps = meeting.overlaps {
                    Label("Overlaps \(overlaps)", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Palette.red)
                }
            }
            // The bar's colour and the dimming say now, next or done: in words here.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(time), \(meeting.title)")
            .accessibilityValue(state(live: live, past: past))
            Spacer()
            if let join = meeting.join, !past, Vault.leavesTheApp(join) {
                Button { NSWorkspace.shared.open(join) } label: { Label("Join", systemImage: "video.fill") }
                    .buttonStyle(.glassProminent)
                    .tint(live ? Palette.accent : Palette.blue)
                    .controlSize(.small)
            }
        }
        .opacity(past ? 0.6 : 1)
    }

    private func state(live: Bool, past: Bool) -> String {
        var parts = [live ? "now" : past ? "finished" : "", meeting.tentative ? "maybe" : ""]
        if let overlaps = meeting.overlaps { parts.append("overlaps \(overlaps)") }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var time: String {
        guard let start = meeting.start, let end = meeting.end else { return "All day" }
        return "\(start.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))"
    }
}

/// A holiday or a feast on the Today page: how far it is, its title and
/// local name, and its date; a click opens its note when the vault has one.
struct EventRow: View {
    var happening: CalendarEvents.Happening
    var today: Day
    var note: String?
    var open: (String) -> Void

    var body: some View {
        let event = happening.event
        let color = event.holiday ? Palette.red : Palette.aqua
        let row = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(DateField.relative(happening.day))
                .font(.caption.weight(.semibold)).foregroundStyle(color)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(color.opacity(0.14), in: Capsule())
            Text(event.title).foregroundStyle(note == nil ? Color.primary : Palette.link)
            if event.local != event.title {
                Text(event.local).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Self.short(happening.day)).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(event.title), \(event.local), \(DayPicker.long(happening.day)), \(DateField.relative(happening.day))\(event.holiday ? ", a holiday" : "")")
        if let note {
            Button { open(note) } label: { row }
                .buttonStyle(.plain)
                .help(note)
                .accessibilityHint("Opens its note")
        } else {
            row
        }
    }

    /// `Tue 3 Nov`.
    static func short(_ day: Day) -> String {
        "\(DayPicker.weekdayNames[day.weekdayFromMonday].prefix(3)) \(day.day) \(Month.gregorianMonths[day.month - 1].prefix(3))"
    }
}

extension VaultStore {
    /// The holidays and feasts of `calendar.place` from [from] to [to]; none
    /// when no place is set.
    func calendarEvents(from: Day, to: Day) -> [CalendarEvents.Happening] {
        guard let place = settings.place else { return [] }
        return CalendarEvents.between(place, from: from, to: to)
    }

    /// An event's note: the vault's note named by its title, found as a
    /// `[[Title]]` link from the vault's top finds it. The app never makes it.
    func note(of event: CalendarEvents.Event) -> String? {
        index.resolve(event.title, from: "").flatMap { Vault.isNote($0) ? $0 : nil }
    }
}
