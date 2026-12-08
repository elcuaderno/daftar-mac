import CryptoKit
import DaftarCore
import Foundation

/// The tabs each vault had when it was left, kept by the vault's folder as
/// the reading places are: `tabs-<hash>.json` in the app's state folder. A
/// change of vault writes the tabs of the vault being left and opens the
/// ones the new vault had (`docs/specs/several-vaults.md` in daftar-linux).
/// A vault that is renamed or moved is a new vault to them.
enum VaultTabs {
    /// One window's tabs: each a note's vault path, a page, or the home page.
    struct Window: Codable, Equatable {
        var tabs: [Tab]
        /// The tab in front.
        var front: Int
    }

    struct Tab: Codable, Equatable {
        /// The note in the tab; nil is the home page.
        var path: String?
        /// Today, the board and the other pages, by `Page`'s name.
        var page: String?
    }

    /// The name the state files of the vault at [root] carry: the first
    /// bytes of its path's SHA-256, as `places-<hash>.json` has.
    static func hash(of root: URL) -> String {
        SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func file(of root: URL, in directory: URL) -> URL { directory.appending(path: "tabs-\(hash(of: root)).json") }

    /// The tabs the vault at [root] had in the window the person was in;
    /// nil for a vault never left.
    static func read(_ root: URL, in directory: URL) -> Window? {
        guard let data = try? Data(contentsOf: file(of: root, in: directory)) else { return nil }
        return try? JSONDecoder().decode(Window.self, from: data)
    }

    static func write(_ windows: Window, of root: URL, in directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(windows) else { return }
        try? data.write(to: file(of: root, in: directory), options: .atomic)
    }
}

extension WindowTabs {
    /// What the window's tabs show now, to open again when the vault is opened again.
    var kept: VaultTabs.Window {
        VaultTabs.Window(
            tabs: tabs.map(\.kept),
            front: tabs.firstIndex { $0 === current } ?? 0)
    }

    /// Every tab of the window is closed and [kept]'s are opened in their
    /// place, each note at its reading place; nil, or a vault opened for
    /// the first time, is the home page. A note that is no longer in the
    /// vault's folder is left out. The tabs closed are new models' business
    /// no more: nothing of the vault before stays in the window.
    func show(_ kept: VaultTabs.Window?, store: VaultStore) {
        var front = 0
        var made: [WindowModel] = []
        for (place, tab) in (kept?.tabs ?? []).enumerated() {
            // A note that went since: its tab does not come back.
            if let path = tab.path, !store.holds(path) { continue }
            let model = WindowModel()
            model.tabs = self
            model.inspector = current.inspector
            adopt(model)
            model.show(tab, store: store)
            if place == kept?.front { front = made.count }
            made.append(model)
        }
        if made.isEmpty {
            let home = WindowModel()
            home.tabs = self
            home.inspector = current.inspector
            adopt(home)
            made = [home]
        }
        replace(with: made, front: made[min(front, made.count - 1)])
    }
}

extension WindowTabs {
    /// The window shows what a new window shows and has been nowhere: one
    /// tab on the home page. Only such a window takes the last launch's tabs.
    var isPristine: Bool {
        tabs.count == 1 && closed.isEmpty && current.showsHome && !current.isSplit && !current.canGoBack && !current.canGoForward
    }
}

extension VaultStore {
    /// The tabs of [tabs]' window, or of the window in front, are written
    /// for the next launch: at Quit, and when a window closes, so the last
    /// window closed is what a launch opens when no window was open at
    /// Quit. The same file a change of vault writes (`tabs-<hash>.json`).
    /// After Quit began nothing more is written: the windows AppKit takes
    /// down then are not the one the person was in.
    func keepTabs(of tabs: WindowTabs? = nil, quitting: Bool = false) {
        guard !quit, let root, let tabs = tabs ?? windows().first else { return }
        if quitting { quit = true }
        VaultTabs.write(tabs.kept, of: root, in: settings.stateDirectory)
    }

    /// Once in a launch, the first window shows the tabs the vault's window
    /// had at the last quit (`window.restore_tabs`), each note at its
    /// reading place. Asked by the window when it appears and by the store
    /// when the launch's vault is open, whichever is later. A window that
    /// already shows something -- a `daftar://` address came first -- keeps
    /// it, and so does a `PerfScript` run, which starts from one tab.
    func restoreTabs(into tabs: WindowTabs? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard restores, let root, let tabs = tabs ?? windows().first else { return }
        restores = false
        guard settings.restoreTabs, environment["DAFTAR_PERF"] == nil, tabs.isPristine,
            let kept = VaultTabs.read(root, in: settings.stateDirectory)
        else { return }
        tabs.show(kept, store: self)
    }

    /// [path] is a file in the vault's folder now, whatever the index knows yet.
    func holds(_ path: String) -> Bool {
        url(of: path).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }
}
