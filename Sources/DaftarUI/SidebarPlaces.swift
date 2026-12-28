import DaftarCore
import SwiftUI

/// The places at the top of the sidebar (`docs/specs/redesign.md` in
/// daftar-linux, sections 3 and 4.1): **Now** (Inbox, Today, Upcoming),
/// **Work** (Tasks with its views under it, Job Search, Review) and
/// **Areas** (each area and No area), each row with the place's icon or
/// the area's badge and its count. A row's context menu hides it (`[sidebar]
/// hidden` in the vault's `.daftar.toml`); a section's header brings its
/// hidden rows back. A section with every row hidden is not drawn.
struct SidebarPlaces: View {
    var model: WindowModel
    var counts: PlaceCounts
    @Environment(VaultStore.self) private var store

    /// The row a page is shown under.
    static func item(of page: Page) -> SidebarItem? {
        switch page {
        case .inbox: .place(.inbox)
        case .today: .place(.today)
        case .upcoming: .place(.upcoming)
        case .jobs: .place(.jobSearch)
        case .review, .drill, .weeklyReview: .place(.review)
        case .updates: .place(.updates)
        case .trackers, .datesAhead, .shopping, .lateReview: nil
        case .ready, .waiting, .board, .epics: page.taskView.map { .view($0) }
        }
    }

    /// What choosing a place's row does: the place opens, as its key does;
    /// an area's row sets the focus and shows Tasks, and the focused area's
    /// row clears it.
    static func open(_ place: Place, model: WindowModel, store: VaultStore) {
        switch place {
        case .inbox: model.open(.inbox, store: store)
        case .today: model.open(.today, store: store)
        case .upcoming: model.open(.upcoming, store: store)
        case .tasks: model.open(.tasks, store: store)
        case .jobSearch: model.open(.jobSearch, store: store)
        case .review: model.open(.review, store: store)
        case .updates: model.open(.updates, store: store)
        case .area(let id):
            let scope: AreaScope = id.map { .area($0) } ?? .none
            model.setFocus(model.focus == scope ? nil : scope, store: store)
            if model.focus != nil { model.open(.tasks, store: store) }
        case .bookmarks, .files, .tags: break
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
        case .updates: "sparkles"
        case .bookmarks: "star"
        case .files: "folder"
        case .tags: "number"
        case .area: "circle"
        }
    }

    static func symbol(_ view: TaskView) -> String { Page(view).symbol }

    /// A place's title; an area's is its name.
    static func title(_ place: Place, areas: Areas) -> String {
        if case .area(let id?) = place { return areas.area(id)?.name ?? id }
        return place.title
    }

    var body: some View {
        let rows = store.settings.sidebarRows
        let areas = store.areas
        let sections = rows.sections(areas: areas.ids).filter { $0.section != .notes }
        ForEach(sections, id: \.section) { section in
            if section.section == .areas {
                Section(isExpanded: Binding { store.treeBook.areas } set: { store.treeBook.areas = $0 }) {
                    ForEach(section.places, id: \.self) { areaRow($0, areas: areas) }
                } header: {
                    header(section.section, rows: rows)
                }
            } else {
                Section {
                    ForEach(section.places, id: \.self) { place in
                        row(place)
                        if place == .tasks {
                            ForEach(TaskView.allCases, id: \.self) { view in viewRow(view) }
                        }
                    }
                } header: {
                    header(section.section, rows: rows)
                }
            }
        }
    }

    private func header(_ section: Place.Section, rows: SidebarRows) -> some View {
        Text(section.title)
            .accessibilityAddTraits(.isHeader)
            .contextMenu {
                let hidden = rows.hiddenPlaces(in: section)
                Button("Show Hidden Places") {
                    store.settings.sidebarHidden = rows.hidden.filter { id in !hidden.contains { $0.id == id } }
                }
                .disabled(hidden.isEmpty)
            }
    }

    /// What a row counts, 0 for none, and the count in words.
    private func count(_ place: Place) -> (Int, String) {
        switch place {
        case .inbox: (counts.inbox, Spoken.count(counts.inbox, "item"))
        case .today: (counts.today, counts.spokenToday)
        case .tasks: (counts.tasks, Spoken.count(counts.tasks, "task") + " ready")
        case .jobSearch: (counts.jobSearch, Spoken.count(counts.jobSearch, "application") + " going")
        case .review: (store.drill.counts.due, Spoken.count(store.drill.counts.due, "card") + " due")
        case .area(let id): (counts.area(id), Spoken.count(counts.area(id), "open task"))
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
        .contextMenu { hideButton(place) }
    }

    private func hideButton(_ place: Place) -> some View {
        Button("Hide from Sidebar") {
            store.settings.sidebarHidden = store.settings.sidebarRows.hiding(place, true)
            announce("\(Self.title(place, areas: store.areas)) hidden from the sidebar")
        }
    }

    /// An area's row: its badge, its name and its open tasks; the focused one marked.
    @ViewBuilder
    private func areaRow(_ place: Place, areas: Areas) -> some View {
        if case .area(let id) = place {
            let area = id.flatMap(areas.area)
            let title = Self.title(place, areas: areas)
            let focused = model.focus == (id.map { AreaScope.area($0) } ?? AreaScope.none)
            let (number, words) = count(place)
            let badge = store.badge(of: area)
            Label {
                Text(title).fontWeight(focused ? .semibold : .regular).foregroundStyle(focused ? badge.color : .primary)
            } icon: {
                AreaBadgeView(badge: badge)
            }
            .badge(number)
            .listRowBackground(focused ? RoundedRectangle(cornerRadius: 6).fill(badge.color.opacity(0.16)).padding(.horizontal, 10) : nil)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue([number > 0 ? words : nil, focused ? "focused" : nil].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(focused ? .isSelected : [])
            .help(focused ? "Clear the focus on \(title)" : "Focus on \(title)")
            .tag(SidebarItem.place(place))
            .contextMenu {
                Button(focused ? "Clear Focus" : "Focus on \(title)") {
                    model.setFocus(focused ? nil : (id.map { .area($0) } ?? AreaScope.none), store: store)
                }
                hideButton(place)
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
