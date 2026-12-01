import DaftarCore
import SwiftUI

/// The places at the top of the sidebar (`docs/specs/redesign.md` in
/// notes-linux, sections 3 and 4.1): **Now** (Inbox, Today, Upcoming) and
/// **Work** (Tasks with its views under it, Job Search, Review), each row
/// with the place's icon and its count. A row's context menu hides it
/// (`[sidebar] hidden` in the vault's `.daftar.toml`); a section's header
/// brings its hidden rows back. A section with every row hidden is not drawn.
struct SidebarPlaces: View {
    var model: WindowModel
    var counts: PlaceCounts
    @Environment(VaultStore.self) private var store

    /// The row a page is shown under.
    static func item(of page: Page) -> SidebarItem? {
        switch page {
        case .today: .place(.today)
        case .upcoming: .place(.upcoming)
        case .jobs: .place(.jobSearch)
        case .drill: .place(.review)
        case .ready, .waiting, .board, .epics: page.taskView.map { .view($0) }
        }
    }

    /// What choosing a place's row does: the place opens, as its key does.
    static func open(_ place: Place, model: WindowModel, store: VaultStore) {
        switch place {
        case .inbox: model.open(.inbox, store: store)
        case .today: model.open(.today, store: store)
        case .upcoming: model.open(.upcoming, store: store)
        case .tasks: model.open(.tasks, store: store)
        case .jobSearch: model.open(.jobSearch, store: store)
        case .review: model.open(.review, store: store)
        default: break
        }
    }

    /// The SF Symbol of a place's row, from the icon table (11.3).
    static func symbol(_ place: Place) -> String {
        switch place {
        case .inbox: "tray"
        case .today: "checkmark.circle"
        case .upcoming: "calendar"
        case .tasks: "checkmark.seal"
        case .jobSearch: "briefcase"
        case .review: "rectangle.on.rectangle.angled"
        default: "circle"
        }
    }

    static func symbol(_ view: TaskView) -> String { Page(view).symbol }

    var body: some View {
        let rows = store.settings.sidebarRows
        let sections = rows.sections().filter { $0.section == .now || $0.section == .work }
        ForEach(sections, id: \.section) { section in
            Section {
                ForEach(section.places, id: \.self) { place in
                    row(place)
                    if place == .tasks {
                        ForEach(TaskView.allCases, id: \.self) { view in viewRow(view) }
                    }
                }
            } header: {
                Text(section.section.title)
                    .accessibilityAddTraits(.isHeader)
                    .contextMenu {
                        let hidden = rows.hiddenPlaces(in: section.section)
                        Button("Show Hidden Places") {
                            store.settings.sidebarHidden = rows.hidden.filter { id in !hidden.contains { $0.id == id } }
                        }
                        .disabled(hidden.isEmpty)
                    }
            }
        }
    }

    /// What a row counts, 0 for none, and the count in words.
    private func count(_ place: Place) -> (Int, String) {
        switch place {
        case .inbox: (counts.inbox, Spoken.count(counts.inbox, "item"))
        case .today: (counts.today, Spoken.count(counts.today, "task") + " overdue or due")
        case .tasks: (counts.tasks, Spoken.count(counts.tasks, "task") + " ready")
        case .jobSearch: (counts.jobSearch, Spoken.count(counts.jobSearch, "application") + " going")
        case .review: (store.drill.counts.due, Spoken.count(store.drill.counts.due, "card") + " due")
        default: (0, "")
        }
    }

    private func row(_ place: Place) -> some View {
        let (number, words) = count(place)
        let dot = place == .review && counts.reviewDot
        let command = place.command.map { CommandTable.mac($0) }
        return Label {
            HStack(spacing: 6) {
                Text(place.title)
                if dot {
                    Circle().fill(Palette.accent).frame(width: 6, height: 6).accessibilityHidden(true)
                }
            }
        } icon: {
            Image(systemName: Self.symbol(place)).foregroundStyle(Palette.accent)
                .frame(width: IconicImage.slot, height: IconicImage.slot)
        }
        .badge(number)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(place.title)
        .accessibilityValue([number > 0 ? words : nil, dot ? "weekly review not written" : nil].compactMap { $0 }.joined(separator: ", "))
        .help(command?.help ?? place.title)
        .tag(SidebarItem.place(place))
        .contextMenu {
            Button("Hide from Sidebar") {
                store.settings.sidebarHidden = store.settings.sidebarRows.hiding(place, true)
                announce("\(place.title) hidden from the sidebar")
            }
        }
    }

    private func viewRow(_ view: TaskView) -> some View {
        let waiting = view == .waiting ? counts.waiting : 0
        return Label {
            Text(view.title)
        } icon: {
            Image(systemName: Self.symbol(view)).foregroundStyle(.secondary)
                .frame(width: IconicImage.slot, height: IconicImage.slot)
        }
        .padding(.leading, 14)
        .badge(waiting)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tasks, \(view.title)")
        .accessibilityValue(waiting > 0 ? Spoken.count(waiting, "task") + " waiting" : "")
        .help(CommandTable.mac(view.command).help)
        .tag(SidebarItem.view(view))
        .contextMenu {
            TableCommand(id: view.command) { model.page = Page(view) }
        }
    }
}
