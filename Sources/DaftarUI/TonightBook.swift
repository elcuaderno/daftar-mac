import CryptoKit
import DaftarCore
import Foundation
import Observation

/// Tonight's read of the open vault (`TonightsRead`, core), for every
/// window's home and Today pages and for the alert of a rule with `tonight = true`.
/// How often another note was asked for is kept for the one night in
/// `tonight-<hash>.json` in the state folder, as the Today page's folds are;
/// never in the vault, so another device still names the night's first note.
@MainActor @Observable
final class TonightBook {
    /// How often another note was asked for, and on which night.
    struct Asked: Equatable, Codable {
        var night = ""
        var count = 0
    }

    /// What the note on the two pages follows from, the night apart.
    struct Key: Equatable {
        var root: URL?
        var loading: Bool
        var revision: Int
        var settings: TonightsRead
        var asked: Asked

        @MainActor init(_ store: VaultStore) {
            root = store.root
            loading = store.loading
            revision = store.revision
            settings = store.settings.tonight
            asked = store.tonight.asked
        }
    }

    /// Tonight's note; nil when `[tonight]` is off or no note fits.
    private(set) var note: TonightsNote?
    private(set) var asked = Asked()
    @ObservationIgnored private var file: URL?
    /// What [note] was found for, or is being looked for: two home pages ask for it once.
    @ObservationIgnored private var found: (key: Key, night: Day)?

    init() {}

    /// The file of the vault at [root] in [directory], named as its reading places are.
    static func file(root: URL, directory: URL) -> URL {
        let name = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "tonight-\(name).json")
    }

    func load(root: URL, directory: URL) {
        left()
        let file = Self.file(root: root, directory: directory)
        self.file = file
        asked = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Asked.self, from: $0) } ?? Asked()
    }

    /// The vault is left: nothing of it stays for the next one.
    func left() {
        file = nil
        note = nil
        found = nil
        asked = Asked()
    }

    /// How often another was asked for on [night]; an earlier night's count is over.
    private func count(_ night: Day) -> Int { asked.night == night.description ? max(0, asked.count) : 0 }

    /// Passes over tonight's note for the next one.
    func another(now: Date = Date()) {
        let night = TonightsRead.night(now)
        asked = Asked(night: night.description, count: count(night) + 1)
        guard let file, let data = try? JSONEncoder().encode(asked) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// Finds the note the two pages show again, when what it follows from changed.
    func refresh(_ store: VaultStore, now: Date = Date()) async {
        let key = Key(store), night = TonightsRead.night(now)
        guard !key.loading, found.map({ $0.key != key || $0.night != night }) ?? true else { return }
        found = (key, night)
        let next = await read(store, night: night)
        // Something changed meanwhile, and is being looked for.
        guard let found, found.key == key, found.night == night else { return }
        if next != note { note = next }
    }

    /// The note of [night], after those passed over that night. The notes are
    /// read off the main thread, in the night's order, until one fits.
    func read(_ store: VaultStore, night: Day) async -> TonightsNote? {
        let settings = store.settings.tonight
        guard settings.isOn, let root = store.root else { return nil }
        // Always without the hidden files, as Show Hidden Files is this Mac's alone.
        let index = store.index, hidden = store.hidden, skip = count(night)
        return await Task.detached(priority: .userInitiated) {
            settings.pick(index.notes.keys.filter { settings.takes($0) && !hidden.contains($0) }, night: night, skip: skip) {
                // With its byte order mark, which `String(contentsOf:)` drops and the other apps keep: before `---` it makes front matter prose.
                (try? Data(contentsOf: root.appending(path: $0))).flatMap { String(validating: $0, as: UTF8.self) }
            }
        }.value
    }
}
