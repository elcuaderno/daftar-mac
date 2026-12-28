import DaftarCore
import SwiftUI

/// Trackers (`docs/specs/trackers.md` in daftar-linux): every tracker of the
/// settings with what its note says of the last weeks, and the field that logs a day.
struct TrackersView: View {
    @Bindable var model: WindowModel

    var body: some View {
        TrackersPage(model: model, scrolls: true)
    }
}

/// The page itself, with no scroll view around it, so a test draws it off screen.
struct TrackersPage: View {
    @Bindable var model: WindowModel
    /// The page is its own scroll view with its header pinned (`PageScaffold`).
    var scrolls = false
    @Environment(VaultStore.self) private var store

    var body: some View {
        let today = Day.today(), trackers = store.settings.trackers
        let entries = store.trackerEntries(today: today)
        let asked = trackers.filter { $0.isAsked(on: today) }
        PageScaffold(scrolls: scrolls) {
            PageHeaderView(
                title: "Trackers", summary: PageHeader.summary(.trackers(asked: asked.count, logged: asked.count { entries[$0.id]?.last?.day == today })),
                help: "The logs that the settings' [trackers] describe")
        } content: {
            if trackers.isEmpty {
                EmptyStateView(state: EmptyStates.trackers()) { model.run($0, store: store) }
            }
            ForEach(trackers) { tracker in
                TrackerCard(model: model, tracker: tracker, entries: entries[tracker.id] ?? [], today: today)
            }
        }
    }
}

/// One tracker of the page: its name, which opens its note, what it says in
/// words, and its days: a grid, or a line for a number.
private struct TrackerCard: View {
    var model: WindowModel
    var tracker: Tracker
    var entries: [Tracker.Entry]
    var today: Day
    /// The day the field under a number's line logs.
    @ViewState private var day: Day?
    @Environment(VaultStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button(tracker.name) { model.open(tracker.note, store: store) }
                    .buttonStyle(.plain)
                    .font(.headline)
                    .foregroundStyle(Palette.link)
                    .help("Open \(tracker.note)")
                    .accessibilityHint("Opens its note")
                Text(tracker.words(entries, today: today)).font(.callout).subdued()
                Spacer(minLength: 0)
            }
            if tracker.kind == .number {
                number
            } else {
                TrackerGrid(tracker: tracker, entries: entries, today: today)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Metrics.radiusLarge, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var number: some View {
        if let last = entries.last {
            let change = tracker.change(entries)
            Text("\(Text(tracker.shown(last.value)).font(.title3.weight(.semibold)))  \(Text(EventRow.short(last.day)).foregroundStyle(.secondary))\(Text(change.map { ", \($0) in \(Tracker.pageDays) days" } ?? "").foregroundStyle(.secondary))")
            TrackerLine(tracker: tracker, entries: entries, today: today)
        } else {
            Text("Nothing logged in the last \(Tracker.pageDays) days.").font(.callout).subdued()
        }
        if !store.readOnly {
            let day = day ?? today
            HStack(spacing: 8) {
                Text(day == today ? "Today" : EventRow.short(day)).font(.callout).frame(minWidth: 70, alignment: .leading)
                TrackerInput(model: model, tracker: tracker, day: day, entries: entries).id(day)
                DayPickerButton(selected: day, name: tracker.name) { self.day = min($0, today) }
            }
        }
    }
}

/// The last five weeks, a square a day, Monday first: filled when the day
/// has an entry. A click logs the day.
private struct TrackerGrid: View {
    var tracker: Tracker
    var entries: [Tracker.Entry]
    var today: Day
    /// The day whose value is asked for.
    @ViewState private var asked: Day?
    @Environment(VaultStore.self) private var store

    private static let side: CGFloat = 26

    var body: some View {
        let values = Dictionary(entries.map { ($0.day, $0.value) }) { $1 }
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                ForEach(DayPicker.weekdayNames, id: \.self) { name in
                    Text(name.prefix(1)).font(.caption2.weight(.semibold)).subdued()
                }
            }
            .accessibilityHidden(true)
            ForEach(Tracker.weeks(today), id: \.first) { week in
                GridRow { ForEach(week, id: \.self) { square($0, value: values[$0]) } }
            }
        }
    }

    private func square(_ day: Day, value: String?) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radiusSmall, style: .continuous)
        let said = value.map { $0.isEmpty ? "logged" : $0 } ?? "nothing logged"
        return Button { log(day) } label: {
            shape.fill(value == nil ? AnyShapeStyle(.quaternary.opacity(day > today ? 0.2 : 0.5)) : AnyShapeStyle(Palette.green))
                .overlay { if day == today { shape.strokeBorder(Palette.accent, lineWidth: 1.5) } }
                .frame(width: Self.side, height: Self.side)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(day > today || store.readOnly)
        .help("\(DayPicker.long(day)): \(said)")
        .accessibilityLabel(DayPicker.long(day))
        .accessibilityValue(said)
        .accessibilityHint(day > today ? "" : "Logs the day")
        .popover(isPresented: Binding { asked == day } set: { if !$0 { asked = nil } }) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(tracker.name), \(EventRow.short(day))").font(.headline)
                TrackerInput(tracker: tracker, day: day, entries: entries) { asked = nil }
            }
            .padding(14)
            .frame(minWidth: 220, alignment: .leading)
            .environment(store)
        }
    }

    private func log(_ day: Day) {
        if tracker.kind == .check { store.log(tracker, "", on: day) } else { asked = day }
    }
}

/// A number's entries of the last 90 days as a line, its lowest and its
/// highest value named at the side.
private struct TrackerLine: View {
    var tracker: Tracker
    var entries: [Tracker.Entry]
    var today: Day

    private static let height: CGFloat = 96

    var body: some View {
        let points = entries.compactMap { entry in entry.number.map { (entry: entry, number: $0) } }
        let low = points.min { $0.number < $1.number }, high = points.max { $0.number < $1.number }
        HStack(alignment: .top, spacing: 8) {
            GeometryReader { proxy in
                let places = points.map { place($0.entry.day, $0.number, low: low?.number ?? 0, high: high?.number ?? 0, in: proxy.size) }
                ForEach([0.0, 0.5, 1.0], id: \.self) { part in
                    Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1).offset(y: part * (proxy.size.height - 1))
                }
                Path { $0.addLines(places) }
                    .stroke(Palette.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                ForEach(Array(points.enumerated()), id: \.element.entry.day) { index, point in
                    Circle().fill(Palette.blue)
                        .frame(width: 7, height: 7)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                        .help("\(DayPicker.long(point.entry.day)): \(tracker.shown(point.entry.value))")
                        .position(places[index])
                }
            }
            .frame(height: Self.height)
            VStack(alignment: .leading) {
                Text(high?.entry.value ?? "")
                Spacer(minLength: 0)
                if low?.number != high?.number { Text(low?.entry.value ?? "") }
            }
            .font(.caption2.monospacedDigit()).subdued()
            .frame(height: Self.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tracker.name), \(Spoken.count(points.count, "entry", plural: "entries")) in \(Tracker.pageDays) days")
        .accessibilityValue("from \(tracker.shown(low?.entry.value ?? "")) to \(tracker.shown(high?.entry.value ?? ""))")
    }

    /// Where [number] on [day] is: the days across, the values up, with a little room at the edges.
    private func place(_ day: Day, _ number: Double, low: Double, high: Double, in size: CGSize) -> CGPoint {
        let edge = 6.0, across = Double(Tracker.pageDays - 1 - day.days(to: today)) / Double(Tracker.pageDays - 1)
        let up = high > low ? (number - low) / (high - low) : 0.5
        return CGPoint(x: edge + across * (size.width - 2 * edge), y: size.height - edge - up * (size.height - 2 * edge))
    }
}

/// Today's trackers: a card with a row for each asked for today.
struct TrackersCard: View {
    var model: WindowModel
    var today: Day
    @Environment(VaultStore.self) private var store

    var body: some View {
        let trackers = store.settings.trackers.filter { $0.isAsked(on: today) }
        let entries = store.trackerEntries(today: today)
        Card(title: "Trackers", symbol: Page.trackers.symbol, color: Palette.green, action: CardAction(
            title: "Show All", symbol: "arrow.forward", help: CommandTable.mac("go.trackers").title(on: .mac)) { model.open(.trackers, store: store) }) {
            ForEach(trackers) { tracker in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(tracker.name).frame(width: 120, alignment: .leading).lineLimit(1).help(tracker.name)
                        .accessibilityHidden(true)
                    TrackerInput(model: model, tracker: tracker, day: today, entries: entries[tracker.id] ?? [])
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

/// What logs [day] of a tracker: a round box, a number's field with the last
/// value as its hint, or a text's chips and Other…. A day that is logged
/// shows its value, and a click changes it.
struct TrackerInput: View {
    /// The window whose page's keys the field takes while it is typed in.
    var model: WindowModel?
    var tracker: Tracker
    var day: Day
    /// What is logged, the oldest first.
    var entries: [Tracker.Entry]
    var done: () -> Void = {}
    @ViewState private var typed = ""
    /// The field is open: over a value that is there, or for a text that is no option.
    @ViewState private var editing = false
    @FocusState private var focused: Bool
    @Environment(VaultStore.self) private var store

    var body: some View {
        let entry = entries.last { $0.day == day }
        Group {
            switch tracker.kind {
            case .check: check(entry != nil)
            case .number:
                if let entry, !editing { value(entry.value) } else { field }
            case .text:
                if let entry, !editing { value(entry.value) } else { chips(entry?.value) }
            }
        }
        .disabled(store.readOnly)
        .onChange(of: focused) { model?.typing(focused, in: "tracker \(tracker.id)") }
        .onDisappear { model?.typing(false, in: "tracker \(tracker.id)") }
    }

    private func check(_ logged: Bool) -> some View {
        Button { log("") } label: {
            Image(systemName: logged ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(logged ? Palette.green : Palette.muted)
                .frame(minWidth: TaskRow.hit, minHeight: TaskRow.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(logged ? "Logged" : "Log \(tracker.name)")
        .accessibilityLabel(tracker.name)
        .accessibilityValue(logged ? "logged" : "not logged")
        .accessibilityAddTraits(.isToggle)
    }

    private func value(_ value: String) -> some View {
        Button {
            typed = value
            editing = true
            focused = tracker.kind == .number
        } label: {
            Label(tracker.shown(value), systemImage: "checkmark").foregroundStyle(Palette.green)
        }
        .buttonStyle(.plain)
        .help("Change it")
        .accessibilityLabel(tracker.name)
        .accessibilityValue(tracker.shown(value))
        .accessibilityHint("Changes the value")
    }

    private var field: some View {
        HStack(spacing: 6) {
            TextField(tracker.kind == .number ? entries.last?.value ?? "0" : "Other", text: $typed)
                .textFieldStyle(.roundedBorder)
                .frame(width: tracker.kind == .number ? 90 : 160)
                .focused($focused)
                .onSubmit { log(typed) }
                .onKeyPress(.escape) {
                    typed = ""
                    editing = false
                    focused = false
                    model?.todayKeysBack += 1
                    return .handled
                }
                .accessibilityLabel(tracker.unit.map { "\(tracker.name), \($0)" } ?? tracker.name)
                .accessibilityHint("Return logs it")
            if let unit = tracker.unit { Text(unit).subdued().accessibilityHidden(true) }
        }
    }

    private func chips(_ value: String?) -> some View {
        let other = editing || tracker.options.isEmpty
        return FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(tracker.options, id: \.self) { option in
                Button(option) { log(option) }
                    .controlSize(.small)
                    .tint(option == value ? Palette.green : nil)
                    .accessibilityLabel("\(tracker.name), \(option)")
            }
            if other {
                field
            } else {
                Button("Other…") {
                    editing = true
                    focused = true
                }
                .controlSize(.small)
                .accessibilityLabel("\(tracker.name), other")
            }
        }
    }

    private func log(_ value: String) {
        store.log(tracker, value, on: day) { written in
            // A value that was refused stays in the field, to be mended.
            guard written else { return }
            typed = ""
            editing = false
            focused = false
            model?.todayKeysBack += 1
            done()
        }
    }
}
