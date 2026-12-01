import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The sidebar's tree: which folders are open is kept by the store for the
/// vault, follows the note on screen, and a folder's row opens on a click.
@MainActor
@Suite(.serialized) struct SidebarTreeTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-tree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Work/Clients/Acme"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "Life"), withIntermediateDirectories: true)
        try "# Brief\n".write(to: root.appending(path: "Work/Clients/Acme/Brief.md"), atomically: true, encoding: .utf8)
        // `Clients` has a folder note; `Work` and `Life` have none.
        try "# Clients\n".write(to: root.appending(path: "Work/Clients/Clients.md"), atomically: true, encoding: .utf8)
        try "# Plan\n".write(to: root.appending(path: "Work/Plan.md"), atomically: true, encoding: .utf8)
        try "# Home\n".write(to: root.appending(path: "Life/Home.md"), atomically: true, encoding: .utf8)
        try "# Top\n".write(to: root.appending(path: "Top.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    @Test func theTreeOutlivesTheApp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        store.treeBook.set("Work", open: true)
        store.treeBook.set("Work/Clients", open: true)
        store.treeBook.set("Life", open: true)
        store.treeBook.areas = false
        // A renamed folder stays open under its new name, and a deleted one is forgotten.
        _ = try await store.move("Work/Clients", to: "Work/People")
        #expect(store.treeBook.expansion.open == ["Work", "Work/People", "Life"])
        try await store.delete("Life")
        #expect(store.treeBook.expansion.open == ["Work", "Work/People"])
        store.treeBook.write()
        // In the state folder, never in the vault and never beside the person's own configuration.
        let state = store.settings.stateDirectory
        let files = try FileManager.default.contentsOfDirectory(atPath: state.path).filter { $0.hasPrefix("tree-") }
        #expect(files.count == 1)
        #expect(state.path.hasPrefix(root.appending(path: "config").path))
        // A new launch: another store, on the same vault and the same state folder.
        let again = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        again.openSynchronously(root)
        #expect(again.treeBook.expansion == TreeExpansion(open: ["Work", "Work/People"], tags: nil, areas: false))
    }

    @Test func aFolderThatWentAwayWhileTheAppWasShutIsForgotten() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        store.treeBook.set("Work", open: true)
        store.treeBook.set("Life", open: true)
        store.treeBook.write()
        try FileManager.default.removeItem(at: root.appending(path: "Life"))
        let again = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        again.openSynchronously(root)
        #expect(again.treeBook.expansion.open == ["Work"])
    }

    @Test func aClickOnAFolderWithNoNoteOpensAndShutsIt() {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WindowModel()
        SidebarChoice.choose(.file("Work"), clicked: true, model: model, store: store)
        #expect(store.treeBook.isOpen("Work"))
        #expect(model.path == nil)
        SidebarChoice.choose(.file("Work"), clicked: true, model: model, store: store)
        #expect(!store.treeBook.isOpen("Work"))
        // The arrow keys pass over a folder without folding it.
        SidebarChoice.choose(.file("Work"), clicked: false, model: model, store: store)
        #expect(!store.treeBook.isOpen("Work"))
        // What is no folder and no file does nothing.
        SidebarChoice.choose(.file("Nowhere"), clicked: true, model: model, store: store)
        #expect(store.treeBook.expansion == TreeExpansion())
        // A file still opens.
        SidebarChoice.choose(.file("Top.md"), clicked: true, model: model, store: store)
        #expect(model.path == "Top.md")
        #expect(store.treeBook.expansion == TreeExpansion())
    }

    /// Section 11.2: a vault with no note says so in its Files section,
    /// with New Note, and one with notes does not.
    @Test func aVaultWithNoNotesSaysSo() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = root.appending(path: "Empty Vault")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let other = VaultStore(settings: AppSettings(url: root.appending(path: "config-empty/config.toml")), openVault: false)
        other.openSynchronously(empty)
        #expect(other.sidebar.noNotes && !store.sidebar.noNotes)
        let views = try AccessibilityTests()
        func said(_ store: VaultStore) async throws -> [String] {
            let found = try await views.elements(NavigationSplitView { SidebarView(model: WindowModel()) } detail: { Text("Detail") }.environment(store),
                                                 size: CGSize(width: 900, height: 700))
            return found.map { $0.name.isEmpty ? $0.value : $0.name }
        }
        let words = try await said(other)
        #expect(words.contains("This vault has no notes yet. Empty Vault holds no Markdown file."), "\(words)")
        #expect(words.contains("New Note"))
        #expect(try await !said(store).contains { $0.hasPrefix("This vault has no notes yet") })
    }

    /// The sidebar in a window off screen.
    func window(_ model: WindowModel) -> NSWindow {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 1000, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            Text("Detail")
        }.environment(store))
        window.orderBack(nil)
        return window
    }

    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
    }

    /// How many rows the sidebar's list has: AppKit's table under the SwiftUI list.
    func rows(_ window: NSWindow) -> Int {
        func table(_ view: NSView) -> NSTableView? { view as? NSTableView ?? view.subviews.lazy.compactMap(table).first }
        return window.contentView?.superview.flatMap(table)?.numberOfRows ?? -1
    }

    @Test func theTreeFollowsTheNoteOnScreen() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WindowModel()
        let window = window(model)
        defer { window.orderOut(nil) }
        try await wait { rows(window) > 0 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.treeBook.expansion.open.isEmpty)
        // Today, Board, the vault's header, and `Life`, `Work` and `Top` with both folders shut.
        let shut = rows(window)
        // As Quick Open, a link or Back opens it: not by a row of the tree.
        model.open("Work/Clients/Acme/Brief.md", store: store)
        try await wait { store.treeBook.isOpen("Work/Clients/Acme") }
        #expect(store.treeBook.expansion.open == ["Work", "Work/Clients", "Work/Clients/Acme"])
        // The rows of the three folders that opened are in the list: `Clients` and `Plan`,
        // `Acme` (the folder note is its folder's row), and `Brief`.
        try await wait { rows(window) == shut + 4 }
        #expect(rows(window) == shut + 4)
        // A click on the folder's row shuts it, and its rows leave the list.
        SidebarChoice.choose(.file("Work"), clicked: true, model: model, store: store)
        try await wait { rows(window) == shut }
        #expect(rows(window) == shut)
        SidebarChoice.choose(.file("Work"), clicked: true, model: model, store: store)
        try await wait { rows(window) == shut + 4 }
        #expect(rows(window) == shut + 4)
        // A folder the person shut stays shut while the note on screen does not change.
        store.treeBook.set("Work", open: false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!store.treeBook.isOpen("Work"))
        // A note at the top of the vault opens nothing.
        model.open("Top.md", store: store)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!store.treeBook.isOpen("Work"))
        // A search takes the tree away; cleared, the folders are as they were left.
        let before = store.treeBook.expansion
        model.query = "plan"
        try await Task.sleep(for: .milliseconds(200))
        model.query = ""
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.treeBook.expansion == before)
        #expect(before.isOpen("Work/Clients/Acme"))
    }

    @Test func aFolderNoteOpensItsFolderWithIt() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WindowModel()
        let window = window(model)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(300))
        // The folder's row carries its folder note.
        #expect(store.folder("Work")?.first { $0.path == "Work/Clients" }?.folderNote == "Work/Clients/Clients.md")
        SidebarChoice.choose(.file("Work/Clients/Clients.md"), clicked: true, model: model, store: store)
        #expect(model.path == "Work/Clients/Clients.md")
        try await wait { store.treeBook.isOpen("Work/Clients") }
        #expect(store.treeBook.isOpen("Work") && store.treeBook.isOpen("Work/Clients"))
    }
}
