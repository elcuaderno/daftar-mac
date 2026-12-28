import DaftarCore
import SwiftUI

/// Inbox (⌘1, `docs/specs/redesign.md` in daftar-linux, section 3.4): the
/// items of the inbox note, newest heading first, each on one line with its
/// heading muted beside it. A row opens the note at the item in the editor,
/// where it is moved, rewritten or deleted by hand: the page writes nothing.
struct InboxView: View {
    @Bindable var model: WindowModel

    var body: some View {
        InboxPage(model: model, scrolls: true)
    }
}

/// The page itself, with no scroll view around it, so a test draws it off screen.
struct InboxPage: View {
    @Bindable var model: WindowModel
    /// The page is its own scroll view with its header pinned (`PageScaffold`).
    var scrolls = false
    @Environment(VaultStore.self) private var store
    /// The inbox note's text and items, read again only when the vault
    /// changed: read at each drawing, the note was read from the disk and
    /// parsed each time the page drew.
    @ViewState private var read = Memo<InboxKey, (text: String?, groups: [(heading: String?, items: [Inbox.Item])])>()

    struct InboxKey: Equatable {
        var revision: Int
        var path: String
    }

    var body: some View {
        let path = store.scratchpadPath
        let (text, groups) = read.value(for: InboxKey(revision: store.revision, path: path)) {
            let text = store.index.files.contains(path) ? store.text(of: path) : nil
            return (text, text.map(Inbox.grouped) ?? [])
        }
        let count = groups.reduce(0) { $0 + $1.items.count }
        let oldest = groups.compactMap { $0.heading.flatMap(Day.init) }.min()
        PageScaffold(scrolls: scrolls) {
            PageHeaderView(title: "Inbox", summary: PageHeader.summary(.inbox(items: count, oldest: oldest)), help: "The items of \(path), each waiting to move to its note") {
                TableCommand(id: "file.open-scratchpad") { model.openScratchpad(store: store) }
                    .disabled(store.readOnly && text == nil)
            }
        } content: {
            if count == 0 {
                EmptyStateView(state: EmptyStates.inbox(path: path, exists: text != nil).writable(!store.readOnly)) { model.run($0, store: store) }
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Card(title: group.heading ?? "Above every heading", symbol: "tray", color: Palette.accent, count: group.items.count) {
                    ForEach(group.items, id: \.line) { item in
                        Button { open(item, path: path) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.shown).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 8)
                                if let heading = item.heading {
                                    Text(heading).font(.caption).subdued()
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open \(Vault.title(of: path)) at this item")
                        .accessibilityLabel(item.shown)
                        .accessibilityHint("Opens the inbox note at the item")
                    }
                }
            }
        }
    }

    /// The inbox note at [item]'s first line, in the editor.
    private func open(_ item: Inbox.Item, path: String) {
        model.open(path, line: item.line, store: store)
        if !store.readOnly { model.editing = true }
    }
}

/// Review (⌘6, section 3.5): this week's review, and the Review Cards that are due with Start.
struct ReviewView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store

    var body: some View {
        let today = Day.today()
        let day = WeeklyReview.day(for: today)
        let span = WeeklyReview.span(writtenOn: day)
        let written = WeeklyReview.thisWeek(today: today, in: store.index.files)
        let due = store.drill.counts.due
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pageSpacing) {
                Card(title: "This week's review", symbol: "calendar.badge.checkmark", color: Palette.blue) {
                    Text(TodayLayout.reviewLink(from: span.from, to: span.to)).font(.callout)
                    Text(written == nil ? "Not in the vault yet: Open shows a preview of what daftar-cli writes." : "In \(written!).")
                        .font(.caption).subdued()
                    Button(CommandTable.mac("go.weekly-review").title) { model.openWeeklyReview(store: store) }
                        .disabled(store.root == nil)
                }
                if !store.readOnly {
                    let late = store.lateTasks(today: today, focus: model.focus).count
                    Card(title: "Late tasks", symbol: Page.lateReview.symbol, color: Palette.yellow, count: late > 0 ? late : nil) {
                        Text(late > 0 ? "One at a time, then the week ahead." : "Nothing is late: the review opens at the week ahead.").font(.callout)
                        Button("Review") { model.reviewLate(store: store) }
                            .help(CommandTable.mac("file.review-late").title(on: .mac))
                    }
                }
                Card(title: "Review Cards", symbol: "rectangle.on.rectangle.angled", color: Palette.green, count: due > 0 ? due : nil) {
                    Text(due > 0 ? Spoken.count(due, "card") + " due" : "No cards are due.").font(.callout)
                    Button("Start") { model.page = .drill }
                        .buttonStyle(.glassProminent)
                        .disabled(due == 0)
                }
            }
            .pageColumn(pinned: true)
        }
        .pinnedPageHeader {
            PageHeaderView(title: "Review", summary: PageHeader.summary(.review(cards: due, done: store.taskGroups(today: today).doneThisWeek)))
        }
    }
}

/// Updates (section 3.6): every note changed on disk since it was last
/// read, the newest first, with its time and Mark as Read; Mark All as
/// Read in the header.
struct UpdatesView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store

    var body: some View {
        let updated = store.sidebar.updated
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.pageSpacing) {
                if updated.isEmpty {
                    EmptyStateView(state: EmptyStates.updates()) { model.run($0, store: store) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(updated, id: \.path) { entry in
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles").foregroundStyle(Palette.aqua).accessibilityHidden(true)
                            Button(Vault.title(of: entry.path)) { model.open(entry.path, store: store) }
                                .buttonStyle(.link)
                                .help(entry.path)
                            Spacer()
                            if let modified = entry.modified {
                                Text(modified, format: .relative(presentation: .named, unitsStyle: .narrow))
                                    .font(.caption).subdued()
                            }
                            Button("Mark as Read") { store.places.markRead(entry.path) }
                                .controlSize(.small)
                                .accessibilityLabel("Mark \(Vault.title(of: entry.path)) as Read")
                        }
                        .accessibilityElement(children: .contain)
                    }
                }
            }
            .pageColumn(pinned: true)
        }
        .pinnedPageHeader {
            PageHeaderView(title: "Updates", summary: PageHeader.summary(.updates(notes: updated.count))) {
                Button("Mark All as Read") { for entry in updated { store.places.markRead(entry.path) } }
                    .disabled(updated.isEmpty)
            }
        }
    }
}
