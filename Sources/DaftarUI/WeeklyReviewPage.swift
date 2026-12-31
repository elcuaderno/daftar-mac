import DaftarCore
import SwiftUI

extension WindowModel {
    /// Go › Weekly Review: this week's review note, the one written on the
    /// last Saturday, when it is there; else the Weekly Review page on that
    /// week, with a preview of it and a button that writes it to `Reviews/`.
    func openWeeklyReview(store: VaultStore, today: Day = .today()) {
        if let path = WeeklyReview.thisWeek(today: today, in: store.index.files) {
            open(path, store: store)
        } else {
            showWeeklyReview(writtenOn: WeeklyReview.day(for: today))
        }
    }

    /// The Weekly Review page on the review written on [day].
    func showWeeklyReview(writtenOn day: Day) {
        reviewWeek = day
        page = .weeklyReview
    }
}

/// The Weekly Review page (`docs/specs/redesign.md` in daftar-linux, section
/// 12.2; `weekly-review.md`): the one page header, its summary the week and
/// what was done, cancelled and left overdue in it, the week switch at its
/// right. Under it the week's review as the reader draws it: the note when
/// it is in the vault, with Open Note, else what `daftar-cli review` would
/// write, with Save to Reviews/ (⌘S).
struct WeeklyReviewPage: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    /// The week's review as Markdown, the note's or the command's, for the week it was read for.
    @ViewState private var shown: (day: Day, markdown: String)?
    @ViewState private var error: String?
    @ViewState private var saving = false
    /// The header's counts, for the week and the vault's revision they were counted at.
    @ViewState private var counted: (day: Day, revision: Int, facts: PageFacts)?
    /// The page's width, for the reader's narrow margins under 720 points.
    @ViewState private var width: CGFloat = 1000

    /// The day the page's review is written on: this week's until the switch moves it.
    private var day: Day { model.reviewWeek ?? WeeklyReview.day(for: .today()) }

    var body: some View {
        let day = day
        let today = Day.today()
        let path = WeeklyReview.path(writtenOn: day)
        let written = store.index.files.first { $0.lowercased() == path.lowercased() }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                PageHeaderView(
                    title: "Weekly Review", summary: PageHeader.summary(counted?.day == day ? counted!.facts : WeeklyReview.facts([], writtenOn: day)),
                    help: written.map { "The review in \($0)" } ?? "A preview of \(path), not in the vault yet"
                ) {
                    weekSwitch(day, today: today)
                    if let written {
                        Button("Open Note") { model.open(written, store: store) }
                            .help("Open \(written)")
                    } else {
                        Button(saving ? "Saving…" : "Save to \(WeeklyReview.folder)/") { save(day) }
                            .keyboardShortcut("s")
                            .buttonStyle(.glassProminent).tint(Palette.accent)
                            .disabled(Self.savesOff(previewed: shown?.day == day, saving: saving, readOnly: store.readOnly, shown: model.isShown))
                            .help("Makes \(path) with daftar-cli review --write, as the weekly CI does (⌘S)")
                    }
                }
                if written == nil {
                    Text("A preview of \(path), not in the vault yet.")
                        .font(.callout).subdued()
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(Palette.red)
                        .textSelection(.enabled)
                        .onAppear { announce(error) }
                }
            }
            .readerColumn(textSize: store.settings.textSize, textWidth: store.settings.textWidth, width: width)
            .padding(.top, Metrics.pagePadding).padding(.bottom, 16)
            Divider()
            Group {
                if let shown, shown.day == day {
                    ReaderView(
                        request: ReaderRequest(path: path, text: shown.markdown), store: store, revision: store.revision,
                        onOpen: { path, anchor, _ in model.open(path, heading: anchor, store: store) },
                        onTag: { model.searchTag($0) })
                } else if error == nil {
                    ProgressView(written == nil ? "Writing the review…" : "Reading the review…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The reader's paper under the header too, so the page is one sheet.
        .background(Palette.background)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Load(day: day, written: written, revision: written == nil ? 0 : store.revision)) { await load(day, written: written) }
        // Every task of the vault is looked at: once a change or a week, off the main thread.
        .task(id: Load(day: day, written: nil, revision: store.revision, shopping: store.settings.shoppingNote)) {
            let tasks = store.index.tasks, statuses = store.index.statuses, revision = store.revision, shopping = store.settings.shoppingNote
            // The shopping list's items are in no count, as in the note `daftar-cli review` writes.
            let facts = await Task.detached(priority: .userInitiated) { WeeklyReview.facts(tasks.lazy.filter { $0.path != shopping }, writtenOn: day, statuses: statuses) }.value
            guard !Task.isCancelled else { return }
            counted = (day, revision, facts)
        }
    }

    /// What the review shown is read again for: another week, the note
    /// written or gone, or a change of the note.
    private struct Load: Equatable {
        var day: Day
        var written: String?
        var revision: Int
        var shopping: String?
    }

    /// The week switch: the week before, and the week after while it is
    /// not past this week's.
    private func weekSwitch(_ day: Day, today: Day) -> some View {
        ControlGroup {
            Button { model.reviewWeek = WeeklyReview.step(day, by: -1, today: today) } label: {
                Label("Previous Week", systemImage: "chevron.left")
            }
            .help("The review of the week before")
            Button { model.reviewWeek = WeeklyReview.step(day, by: 1, today: today) } label: {
                Label("Next Week", systemImage: "chevron.right")
            }
            .help("The review of the week after")
            .disabled(day >= WeeklyReview.day(for: today))
        }
        .labelStyle(.iconOnly)
        .fixedSize()
    }

    /// The note's text, or `daftar-cli review --day`'s, off the main thread.
    private func load(_ day: Day, written: String?) async {
        error = nil
        if let written, let file = store.url(of: written) {
            let text = await Task.detached(priority: .userInitiated) { try? String(contentsOf: file, encoding: .utf8) }.value
            guard !Task.isCancelled else { return }
            if let text { shown = (day, text) } else { error = "\(written) could not be read." }
            return
        }
        guard let root = store.root else { return error = "No vault is open." }
        do {
            let output = try await DaftarCLI.run(DaftarCLI.locate(), WeeklyReview.arguments(vault: root, day: day), in: root)
            guard !output.cancelled, !Task.isCancelled else { return }
            if output.status == 0 {
                shown = (day, String(decoding: output.stdout, as: UTF8.self))
            } else {
                error = Self.failure(output.stderr)
            }
        } catch {
            guard !(error is CancellationError) else { return }
            self.error = DaftarCLI.describe(error)
        }
    }

    /// `--write`, which never writes over a note, then the note.
    private func save(_ day: Day) {
        guard let root = store.root, !saving, !store.readOnly else { return }
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                let output = try await DaftarCLI.run(DaftarCLI.locate(), WeeklyReview.arguments(vault: root, day: day, write: true), in: root)
                guard output.status == 0 else { return error = Self.failure(output.stderr) }
                let path = WeeklyReview.writtenPath(String(decoding: output.stdout, as: UTF8.self), vault: root) ?? WeeklyReview.path(writtenOn: day)
                // The index takes the new file from the watcher; wait for it, a moment at most.
                store.changed([path])
                for _ in 0..<40 where !store.index.files.contains(path) { try? await Task.sleep(for: .milliseconds(50)) }
                model.open(path, store: store)
            } catch {
                self.error = DaftarCLI.describe(error)
            }
        }
    }

    /// Save is off until the week's preview is read, while it saves, in a
    /// read-only vault, and in a tab behind the one in front: the tab's
    /// views stay in the window unseen, and the key of a button no one
    /// sees still runs, so ⌘S in another tab wrote this week's review.
    static func savesOff(previewed: Bool, saving: Bool, readOnly: Bool, shown: Bool) -> Bool {
        !previewed || saving || readOnly || !shown
    }

    /// What a failed run says: its last line, as Export as PDF says it.
    static func failure(_ errors: String) -> String {
        if errors.contains("unrecognized subcommand 'review'") || errors.contains("unexpected argument '--day'") {
            return "The weekly review needs daftar-cli 0.8.0 or later: brew upgrade elcuaderno/tap/daftar-cli"
        }
        return PDFExport.failure(errors)
    }
}

/// Today's small card: the newest review in `Reviews/`, when there is one.
struct ReviewCard: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    @ViewState private var newest: String?

    var body: some View {
        // A VStack, not a Group: a `.task` on an empty Group never runs.
        VStack(alignment: .leading, spacing: 0) {
            if let path = newest {
                Card(title: "Weekly review", symbol: "calendar.badge.checkmark", color: Palette.aqua) {
                    Button { model.open(path, store: store) } label: {
                        LinkRow(path: path, symbol: "arrow.up.right", color: Palette.aqua)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the newest weekly review")
                }
            }
        }
        // Every file of the vault is looked at: once a change, off the main
        // thread, not at each drawing of the page.
        .task(id: store.revision) {
            let files = store.index.files, excluded = store.excluded
            newest = await Task.detached(priority: .utility) {
                WeeklyReview.newest(in: files.lazy.filter { !excluded.contains($0) })
            }.value
        }
    }
}
