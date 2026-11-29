import AppKit
import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// How the views were left is kept for each vault, in the state folder of
/// the test's own settings, on made-up vaults.
@MainActor
@Suite(.serialized) struct ViewMemoryStoreTests {
    let base: URL
    let a: URL
    let b: URL
    let config: URL

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "daftar-viewmemory-\(UUID().uuidString)").standardizedFileURL
        a = base.appending(path: "A")
        b = base.appending(path: "B")
        config = base.appending(path: "config/config.toml")
        for folder in [a, b, base.appending(path: "config")] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "# Alpha\n".write(to: a.appending(path: "Alpha.md"), atomically: true, encoding: .utf8)
        try "# Beta\n".write(to: b.appending(path: "Beta.md"), atomically: true, encoding: .utf8)
        try "[git]\npull_on_launch = false\n".write(to: config, atomically: true, encoding: .utf8)
    }

    func store() -> VaultStore { VaultStore(settings: AppSettings(url: config), openVault: false) }

    @Test func whatWasLeftIsThereAtTheNextStart() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let first = store()
        // With no vault nothing is kept and nothing is written.
        first.viewMemory.inspector = false
        first.viewMemory.write()
        let state = first.settings.stateDirectory
        #expect(state.path.hasPrefix(base.path))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: state.path)) ?? []).filter { $0.hasPrefix("view-") }.isEmpty)

        first.openSynchronously(a)
        // A new vault's views are the defaults, whatever the window showed before.
        #expect(first.viewMemory.inspector)
        // Opening wrote nothing: nothing changed.
        first.viewMemory.write()
        let file = ViewMemoryStore.file(of: a, in: state)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        first.viewMemory.inspector = false
        first.viewMemory.jobClosed = true
        first.viewMemory.problemsFilter = .errors
        // At Quit, as the reading places are.
        first.viewMemory.write()
        try #expect(ViewMemory(data: Data(contentsOf: file)) == first.viewMemory.memory)

        let second = store()
        second.openSynchronously(a)
        #expect(!second.viewMemory.inspector)
        #expect(second.viewMemory.jobClosed)
        #expect(second.viewMemory.problemsFilter == .errors)
        #expect(!second.viewMemory.sidebarTagsOpen && second.viewMemory.sidebarUpdatedOpen)
    }

    @Test func eachVaultKeepsItsOwn() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = store()
        store.openSynchronously(a)
        store.viewMemory.inspector = false
        store.viewMemory.sidebarTagsOpen = true
        // Leaving a vault writes what was waiting, to its own file.
        store.openSynchronously(b)
        #expect(store.viewMemory.inspector && !store.viewMemory.sidebarTagsOpen)
        let state = store.settings.stateDirectory
        try #expect(!ViewMemory(data: Data(contentsOf: ViewMemoryStore.file(of: a, in: state))).inspector)
        store.viewMemory.problemsFilter = .warnings
        store.openSynchronously(a)
        #expect(!store.viewMemory.inspector && store.viewMemory.sidebarTagsOpen)
        #expect(store.viewMemory.problemsFilter == .all)
        store.openSynchronously(b)
        #expect(store.viewMemory.inspector && store.viewMemory.problemsFilter == .warnings)
    }

    @Test func aChangeIsWrittenASecondLater() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = store()
        store.openSynchronously(a)
        let file = ViewMemoryStore.file(of: a, in: store.settings.stateDirectory)
        store.viewMemory.jobClosed = true
        #expect(!FileManager.default.fileExists(atPath: file.path))
        for _ in 0..<60 where !FileManager.default.fileExists(atPath: file.path) { try await Task.sleep(for: .milliseconds(50)) }
        try #expect(ViewMemory(data: Data(contentsOf: file)).jobClosed)
    }

    @Test func aBrokenFileIsTheDefaultsAndIsWrittenOverByTheNextChange() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = store()
        let file = ViewMemoryStore.file(of: a, in: store.settings.stateDirectory)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "{ not json".write(to: file, atomically: true, encoding: .utf8)
        store.openSynchronously(a)
        #expect(store.viewMemory.memory == ViewMemory())
        store.viewMemory.inspector = false
        store.viewMemory.write()
        try #expect(!ViewMemory(data: Data(contentsOf: file)).inspector)
    }

    @Test func aWindowsTabsTakeTheInspectorKept() {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = store()
        store.openSynchronously(a)
        store.viewMemory.inspector = false
        let tabs = WindowTabs()
        tabs.add()
        #expect(tabs.tabs.map(\.inspector) == [true, true])
        tabs.take(store.viewMemory)
        #expect(tabs.tabs.map(\.inspector) == [false, false])
        // A page hides the inspector without closing it: nothing to keep changes.
        tabs.current.page = .today
        #expect(!tabs.current.inspector && !tabs.current.inspectorShown)
        tabs.current.inspector = true
        #expect(!tabs.current.inspectorShown)
    }
}
