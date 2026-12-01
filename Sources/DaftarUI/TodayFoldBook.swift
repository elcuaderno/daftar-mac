import CryptoKit
import DaftarCore
import Foundation
import Observation

/// What is folded on the Today page of one vault (`TodayFolds`), shared by
/// every window: the page's views come and go with each note opened, and
/// the folds stay. Written to `today-<hash>.json` in the state folder a
/// second after the last change and when the app quits, as `PlaceBook`
/// writes the reading places; never to the vault, never to the settings.
@MainActor @Observable
final class TodayFoldBook {
    private(set) var folds = TodayFolds()
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var save: Task<Void, Never>?
    /// The ids the page has now, asked at a write so the file holds no
    /// project that is gone; nil while the vault is not read yet.
    @ObservationIgnored var listed: () -> Set<String>? = { nil }

    init() {}

    /// The file of the vault at [root] in [directory], named as its reading places are.
    static func file(root: URL, directory: URL) -> URL {
        let name = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "today-\(name).json")
    }

    /// The folds of the vault at [root]; what waited to be written for the vault before is written first.
    func load(root: URL, directory: URL) {
        write()
        let file = Self.file(root: root, directory: directory)
        self.file = file
        folds = (try? Data(contentsOf: file)).map(TodayFolds.init(data:)) ?? TodayFolds()
    }

    /// The vault is left: its folds are written, and none stays for the next one.
    func left() {
        write(pruning: false)
        file = nil
        folds = TodayFolds()
    }

    func flip(_ id: String) {
        folds.flip(id)
        later()
    }

    /// The whole sentence of a task, or its two lines: kept while the app runs only.
    func flipWhole(_ task: String) { folds.flipWhole(task) }

    private func later() {
        guard file != nil else { return }
        save?.cancel()
        save = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    /// Now, if anything is waiting to be written.
    func write(pruning: Bool = true) {
        guard let save, let file else { return }
        save.cancel()
        self.save = nil
        let kept = (pruning ? listed() : nil).map(folds.pruned(to:)) ?? folds
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? kept.data.write(to: file, options: .atomic)
    }
}

extension VaultStore {
    /// Every fold id the Today page has now (`TodayFolds.ids`), by its
    /// cards' titles; nil while the vault is being read, when no task is known yet.
    var todayFoldIds: Set<String>? {
        guard root != nil, !loading else { return nil }
        let groups = taskGroups()
        return TodayFolds.ids((TodayCards.all + [TodayCards.doToday]).map { card in (card.title, taskSections(card.tasks(groups))) })
            .union(TodayCards.slippedWaitingIds)
    }
}

/// The cards of tasks on the Today page: a title, which names the card in
/// the kept folds too, and the group it lists.
struct TodayCards: Sendable {
    var title: String
    /// False for a group that is always shown whole: what is due.
    var folds = true
    var tasks: @Sendable (TaskLists.Groups) -> [VaultTask]

    static let overdue = TodayCards(title: "Overdue", folds: false) { $0.overdue }
    static let today = TodayCards(title: "Due today", folds: false) { $0.today }
    static let inProgress = TodayCards(title: "In progress") { $0.inProgress }
    static let slipped = TodayCards(title: "Slipped") { $0.slipped }
    static let waiting = TodayCards(title: "Waiting") { $0.waiting }
    static let upcoming = TodayCards(title: "Next 7 days") { $0.upcoming }
    /// In the page's order (`TodayLayout.sections`) of the full layout.
    static let all = [overdue, today, inProgress, slipped, waiting, upcoming]
    /// The short layout's one list (`docs/specs/redesign.md`, 7.2), kept by the card id `doToday`.
    static let doToday = TodayCards(title: "doToday") { $0.doTodayTasks(today: .today()) }
    /// The short layout's card of what slipped and what waits: its two groups fold under the card id `slippedWaiting`.
    static let slippedWaiting = "slippedWaiting"
    static let slippedWaitingIds: Set<String> = [
        TodayFolds.id(card: slippedWaiting, section: TaskLists.Section(path: "slipped", project: "", rows: []).id),
        TodayFolds.id(card: slippedWaiting, section: TaskLists.Section(path: "waiting", project: "", rows: []).id),
    ]
    /// Do today's rows as the page draws them and the keys go through them:
    /// the first `TodayLayout.doTodayShown` until `Show all N`, and how many are kept back.
    @MainActor
    static func doTodayRows<Item>(_ all: [Item], model: WindowModel) -> (shown: [Item], hidden: Int) {
        TodayLayout.firstRows(all, whole: model.todayWhole.contains(doToday.title), shown: TodayLayout.doTodayShown)
    }
    /// The cards of [layout], in the page's order.
    static func cards(_ layout: TodayLayout.Layout) -> [TodayCards] { layout == .short ? [doToday] : all }
}
