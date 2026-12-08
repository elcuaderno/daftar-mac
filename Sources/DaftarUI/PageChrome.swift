import AppKit
import DaftarCore
import SwiftUI

/// The one header of a work page (`docs/specs/redesign.md` in daftar-linux,
/// section 12): the place's name, one line of counts under it
/// (`PageHeader.summary`), and the page's controls at the right, the view
/// switch first and the filters after it. When the controls do not fit
/// beside the title they go under the summary. No icon: the sidebar's row has it.
struct PageHeaderView<Controls: View>: View {
    var title: String
    var summary: String
    /// What the page lists, in words: the title's tooltip.
    var help: String?
    /// The window of a page the focus narrows: its chip ends the summary (section 6.4).
    var focus: WindowModel?
    @ViewBuilder var controls: () -> Controls

    init(title: String, summary: String, help: String? = nil, focus: WindowModel? = nil,
         @ViewBuilder controls: @escaping () -> Controls = { EmptyView() }) {
        self.title = title
        self.summary = summary
        self.help = help
        self.focus = focus
        self.controls = controls
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                words.layoutPriority(1)
                Spacer(minLength: 12)
                HStack(spacing: 8) { controls() }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                words
                HStack(spacing: 8) { controls() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .help(help ?? title)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Text(summary)
                    .font(.callout)
                    .subdued()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(summary)
                if let focus { FocusChip(model: focus) }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

extension View {
    /// A work page's column: the same room around it and the same measure
    /// on every page, in the middle of a wide window. Under a pinned header
    /// ([pinned]) the room above it is the header's.
    func pageColumn(pinned: Bool = false) -> some View {
        padding(.horizontal, Metrics.pagePadding)
            .padding(.top, pinned ? Metrics.pinnedGap : Metrics.pagePadding)
            .padding(.bottom, Metrics.pagePadding)
            .frame(maxWidth: Metrics.pageWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    /// Pins a work page's header over its scroll view, in the page's column:
    /// it stays while the page scrolls, and what scrolls under it and the
    /// toolbar fades softly (macOS 26's scroll edge effect), as in Mail and
    /// Notes. The toolbar keeps its one shape; the header is the page's.
    func pinnedPageHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
        safeAreaBar(edge: .top, spacing: 0) {
            header()
                .padding(.horizontal, Metrics.pagePadding)
                .padding(.top, Metrics.pinnedTop)
                .padding(.bottom, Metrics.pinnedGap)
                .frame(maxWidth: Metrics.pageWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

extension View {
    /// The reader's column (`#note` in reader.css): `text_width` em of the
    /// text size, in the middle, with 2.5 em on each side, or 16 points
    /// when the page is under 720 points wide; the whole width at 0. A
    /// header over a note in the reader starts where its text does.
    func readerColumn(textSize: Int, textWidth: Int, width: CGFloat) -> some View {
        let em = CGFloat(textSize)
        return frame(maxWidth: textWidth > 0 ? CGFloat(textWidth) * em : .infinity, alignment: .leading)
            .padding(.horizontal, width < 720 ? 16 : 2.5 * em)
            .frame(maxWidth: .infinity)
    }
}

/// A work page with its header first. With [scrolls] the page is its own
/// scroll view and the header is pinned over it (`pinnedPageHeader`);
/// without, it is the header and the parts in one column, unscrolled, as a
/// test draws the page off screen.
struct PageScaffold<Header: View, Content: View>: View {
    var scrolls: Bool
    var spacing: CGFloat = Metrics.pageSpacing
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content

    var body: some View {
        if scrolls {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) { content() }
                    .pageColumn(pinned: true)
            }
            .pinnedPageHeader(header)
        } else {
            VStack(alignment: .leading, spacing: spacing) {
                header()
                content()
            }
        }
    }
}

/// The one empty-state component (section 11.1): the place's icon, a title,
/// one line and at most one button, from `EmptyStates`' words. [compact]
/// leaves the icon out, for a state inside a card.
struct EmptyStateView: View {
    var state: EmptyState
    var compact = false
    /// Runs the action; a page passes its own for the actions that are its
    /// state (Show All Notes, Clear Filter, Close…).
    var run: (EmptyAction) -> Void

    /// The SF Symbol of an icon key of the table (11.3).
    static func symbol(_ key: String) -> String {
        switch key {
        case "inbox": "tray"
        case "today": "checkmark.circle"
        case "upcoming": "calendar"
        case "calendar": "calendar.badge.exclamationmark"
        case "ready": "checkmark.seal"
        case "waiting": "person.crop.circle.badge.clock"
        case "board": "checklist"
        case "epics": "flag.2.crossed"
        case "jobs": "briefcase"
        case "cards": "rectangle.on.rectangle.angled"
        case "updates": "sparkles"
        case "search": "magnifyingglass"
        default: "books.vertical"
        }
    }

    /// What VoiceOver says of the state, as one element: "<title>. <line>",
    /// the line's code spans as plain words.
    static func spoken(_ state: EmptyState) -> String {
        "\(state.title). \(state.line.replacingOccurrences(of: "`", with: ""))"
    }

    var body: some View {
        // ContentUnavailableView's shape and sizes (48-point icon, a title,
        // a line), drawn here so the words are one element for VoiceOver
        // and the button the next one: the system view made them three.
        VStack(spacing: compact ? 6 : 10) {
            VStack(spacing: compact ? 4 : 8) {
                if !compact {
                    Image(systemName: Self.symbol(state.icon))
                        .font(.system(size: 48, weight: .regular))
                        .subdued()
                        .padding(.bottom, 4)
                }
                Text(state.title)
                    .font(compact ? .headline : .title2.bold())
                Text(LocalizedStringKey(state.line))
                    .font(compact ? .callout : .body)
                    .subdued()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spoken(state))
            .accessibilityAddTraits(.isStaticText)
            button
                .controlSize(compact ? .small : .regular)
                .padding(.top, compact ? 0 : 4)
        }
        .frame(maxWidth: compact ? .infinity : 420)
        .padding(.vertical, compact ? 8 : 32)
        // As the system view: the space it is given, its words in the middle.
        .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity)
    }

    @ViewBuilder private var button: some View {
        if let action = state.action {
            Button(action.label) { run(action) }
        }
    }
}

extension WindowModel {
    /// What an empty state's button does, where it is the app's command
    /// (section 11.4); the page's own actions are the page's.
    func run(_ action: EmptyAction, store: VaultStore) {
        switch action {
        case .capture: QuickCaptureController.shared.show()
        case .newTask: newTask(store: store)
        case .newNote(let folder, let name, let text): fileAction = .newNote(folder: folder, name: name, text: text)
        case .newEpicNote(let folder, let text): fileAction = .newNote(folder: folder, text: text)
        case .showUpcoming: open(.upcoming, store: store)
        case .syncNow: Task { await store.sync() }
        case .openVault, .addVault: chooseVault(store)
        case .openWeeklyReview: openWeeklyReview(store: store)
        case .openDaftarToml: openSettingsFile(store: store)
        case .clearFocus: setFocus(nil, store: store)
        case .chooseCalendars, .showAllNotes, .showChecklists, .showClosed, .clearFilter, .searchByMeaning, .close:
            break
        }
    }
}
