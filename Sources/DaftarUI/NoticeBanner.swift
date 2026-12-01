import AppKit
import DaftarCore
import SwiftUI

/// What the store has to say, over the bottom of the window: something to
/// know, something done (with Undo when it can be taken back) or something
/// not done. It comes up from the bottom edge, stays as long as it takes
/// to read (`NoticeKind.seconds`) and goes at a click.
struct NoticeBanner: View {
    var tabs: WindowTabs
    @Environment(VaultStore.self) private var store
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        // A stack that is always there: the banner's coming and going is
        // its child's, and the Edit menu follows the store with no notice shown.
        ZStack {
            if let notice = store.notice {
                let kind = store.noticeKind, offer = store.noticeOffer
                NoticeLabel(text: notice, kind: kind, offer: offer) {
                    store.undoLastEdit()
                } makeReadOnly: {
                    store.notice = nil
                    Task { await store.setReadOnly(true) }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16).padding(.bottom, 16)
                // Each notice is given its own time, the same words said again too.
                .task(id: store.noticeCount) {
                    try? await Task.sleep(for: .seconds(NoticeKind.seconds(for: notice, kind: kind, offer: offer?.weight ?? .none)))
                    if !Task.isCancelled { store.notice = nil }
                }
                .onTapGesture { store.notice = nil }
                // Said when it shows: VoiceOver does not see a banner come.
                .onAppear { announce(kind.spoken(notice)) }
                .onChange(of: store.noticeCount) { _, _ in announce(store.noticeKind.spoken(store.notice ?? "")) }
                .accessibilityAction(named: "Dismiss") { store.notice = nil }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .motionAnimation(.snappy(duration: 0.25), value: store.notice)
        // Edit › Undo and ⌘Z take back the last edit made outside an editor.
        .onChange(of: UndoMenu.Key(edits: store.undoable.count, last: store.undoable.last, editing: editing), initial: true) { _, _ in
            UndoMenu.follow(undoManager, store: store, editing: editing)
        }
        .onChange(of: undoManager.map(ObjectIdentifier.init)) { _, _ in
            UndoMenu.follow(undoManager, store: store, editing: editing)
        }
    }

    /// A pane of the tab in front is an editor: the window's undo is its typing's.
    private var editing: Bool { tabs.current.panes.contains { $0.editing } }
}

/// A notice's symbol, words and button, without the glass under them.
struct NoticeLabel: View {
    var text: String
    var kind: NoticeKind
    var offer: VaultStore.NoticeOffer?
    var undo: () -> Void
    var makeReadOnly: () -> Void

    var body: some View {
        Hugging(limit: 620) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    if let symbol = kind.symbol {
                        Image(systemName: symbol)
                            .foregroundStyle(kind == .failure ? Palette.red : Palette.green)
                            .accessibilityHidden(true)
                    }
                    Text(text)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // One element that says what the symbol shows.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(kind.spoken(text))
                .accessibilityAddTraits(.isStaticText)
                switch offer {
                case .undo:
                    Button("Undo", action: undo)
                        .buttonStyle(.glassProminent).tint(Palette.accent).controlSize(.small)
                        .help("Take this edit back (⌘Z)")
                // A push the remote refused for a read-only key: one click
                // makes the vault read-only, so Daftar stops committing.
                case .makeReadOnly:
                    Button("Make This Vault Read-only", action: makeReadOnly)
                        .buttonStyle(.glassProminent).tint(Palette.accent).controlSize(.small)
                case nil:
                    EmptyView()
                }
            }
        }
    }
}

/// One view as wide as what it holds, and no wider than [limit] or the
/// room there is: a short notice is a small capsule, a long one wraps.
/// `frame(maxWidth:)` would take the whole width for both.
private struct Hugging: Layout {
    var limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let room = min(proposal.width ?? limit, limit)
        let whole = view.sizeThatFits(.unspecified)
        return whole.width <= room ? whole : view.sizeThatFits(ProposedViewSize(width: room, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The store's last edit made outside an editor, on a window's undo
/// manager, so Edit › Undo names it ("Undo Complete Task") and ⌘Z takes
/// it back. The window's undo manager is the editor's too, so nothing is
/// put on it while a pane of the window edits: there ⌘Z is the typing's,
/// and the notice's Undo button is the way. One action is kept, for the
/// last edit; when it is taken back the one before it takes its place.
@MainActor
enum UndoMenu {
    /// What the action on the undo manager depends on.
    struct Key: Equatable {
        var edits: Int
        var last: Undoable?
        var editing: Bool
    }

    static func follow(_ manager: UndoManager?, store: VaultStore, editing: Bool) {
        guard let manager else { return }
        // Inside an undo the manager is not to be changed; the store's change comes after it.
        guard !manager.isUndoing, !manager.isRedoing else {
            return DispatchQueue.main.async { follow(manager, store: store, editing: editing) }
        }
        manager.removeAllActions(withTarget: store)
        guard !editing, let last = store.undoable.last else { return }
        // In a run loop the manager groups by event; with none, a group of its own.
        let grouped = !manager.groupsByEvent
        if grouped { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: store) { store in
            MainActor.assumeIsolated { _ = store.undoLastEdit() }
        }
        manager.setActionName(last.action)
        if grouped { manager.endUndoGrouping() }
    }
}

/// The menu bar has no window and so no banner: for a while after an edit
/// made there (a tick), one line says it and offers its Undo.
struct MenuBarUndo: View {
    @Environment(VaultStore.self) private var store
    /// How long the line stays after the edit.
    static let life: TimeInterval = 20

    var body: some View {
        // A stack, so the line's coming and going has a view to belong to.
        VStack(spacing: 0) {
            if let last = store.undoable.last, let since = store.undoableSince {
                // Drawn again when its time is over, with the menu still open.
                TimelineView(.explicit([since, since.addingTimeInterval(Self.life)])) { context in
                    if Self.shows(since: since, now: max(context.date, Date())) {
                        HStack(spacing: 8) {
                            Image(systemName: NoticeKind.success.symbol ?? "checkmark.circle.fill")
                                .foregroundStyle(Palette.green)
                                .accessibilityHidden(true)
                            Text(last.said).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 8)
                            Button("Undo") { store.undoLastEdit() }
                                .buttonStyle(.borderless)
                                .help("Take this edit back")
                        }
                        .font(.callout)
                    }
                }
            }
        }
    }

    /// Whether an edit made at [since] still has its line at [now].
    static func shows(since: Date, now: Date) -> Bool { now.timeIntervalSince(since) < life }
}
