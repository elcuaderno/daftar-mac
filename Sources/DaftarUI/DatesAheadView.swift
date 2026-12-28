import DaftarCore
import SwiftUI

/// Dates Ahead (`docs/specs/dates-ahead.md` in daftar-linux): what expired,
/// then the days to come by their month, gathered from every note.
struct DatesAheadView: View {
    @Bindable var model: WindowModel

    var body: some View {
        DatesAheadPage(model: model, scrolls: true)
    }
}

/// The page itself, with no scroll view around it, so a test draws it off screen.
struct DatesAheadPage: View {
    @Bindable var model: WindowModel
    /// The page is its own scroll view with its header pinned (`PageScaffold`).
    var scrolls = false
    @Environment(VaultStore.self) private var store

    var body: some View {
        let today = Day.today(), dates = store.datesAhead(today: today)
        PageScaffold(scrolls: scrolls) {
            PageHeaderView(
                title: "Dates Ahead", summary: PageHeader.summary(.datesAhead(ahead: dates.ahead.count, expired: dates.expired.count)),
                help: "What expires and what comes each year, in the next \(Spoken.count(store.settings.aheadMonths, "month"))")
        } content: {
            if dates.isEmpty {
                EmptyStateView(state: EmptyStates.datesAhead()) { model.run($0, store: store) }
            }
            if !dates.expired.isEmpty { card("Expired", entries: dates.expired, color: Palette.red, today: today) }
            ForEach(dates.byMonth) { card($0.title, entries: $0.entries, color: Palette.blue, today: today) }
        }
    }

    private func card(_ title: String, entries: [DatesAhead.Entry], color: Color, today: Day) -> some View {
        Card(title: title, symbol: Page.datesAhead.symbol, color: color, count: entries.count) {
            ForEach(entries) { entry in
                let far = DatesAhead.howFar(entry.day, today: today), note = Vault.title(of: entry.path)
                Button { model.open(entry.path, line: entry.line, store: store) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(EventRow.short(entry.day) + (entry.day.year < today.year ? " \(entry.day.year)" : "")).font(.callout.monospacedDigit()).foregroundStyle(color).frame(width: 110, alignment: .leading)
                        Text(entry.title).lineLimit(1)
                        Text(far).font(.caption).subdued()
                        Spacer(minLength: 8)
                        Text(note).font(.caption).subdued().lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \(entry.path)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(entry.title), \(DayPicker.long(entry.day)), \(far), in \(note)")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the note at the line")
            }
        }
    }
}

/// Today's lines of the dates that are near, one each.
struct NearDates: View {
    var model: WindowModel
    var entries: [DatesAhead.Entry]
    var today: Day
    @Environment(VaultStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                Button { model.open(.datesAhead, store: store) } label: {
                    Label(DatesAhead.line(entry, today: today), systemImage: Page.datesAhead.symbol)
                        .foregroundStyle(entry.kind == .expires ? Palette.red : Palette.aqua)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(CommandTable.mac("go.dates-ahead").title(on: .mac))
                .accessibilityHint("Opens Dates Ahead")
            }
        }
        .font(.callout)
    }
}
