import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// Search in Vault (⇧⌘F) puts the cursor in the sidebar's search field.
@MainActor
@Suite(.serialized) struct SearchFocusTests {
    @Test func searchInVaultFocusesTheField() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "# Note\n\nText.\n".write(to: root.appending(path: "Note.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        let model = WindowModel()
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 1000, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.tabbingIdentifier = "daftar.main"
        window.contentView = NSHostingView(rootView: NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            Text("Detail")
        }.environment(store))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        // Another Daftar window, opened first and so found first by a search of the app's windows:
        // the field focused must be the one of the window whose model was asked.
        let other = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.tabbingIdentifier = "daftar.main"
        other.contentView = NSHostingView(rootView: Text("Another window"))
        other.orderBack(nil)
        defer { other.orderOut(nil) }
        // The sidebar is in the window when its search field is: with every suite running at once
        // that takes seconds, and a request made before the sidebar is there is heard by no one.
        func hasField(_ view: NSView) -> Bool { view is NSSearchField || view.subviews.contains(where: hasField) }
        for _ in 0..<200 where !(window.contentView?.superview.map(hasField) ?? false) { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(200))
        model.searchRequests += 1
        // The field edits in a text view of its own, inside the field. With every suite running at
        // once the window gets its search field late: the request waits for it, and so does the test.
        func focused() -> Bool {
            (window.firstResponder as? NSView).map { sequence(first: $0, next: \.superview).contains { $0 is NSSearchField } } == true
        }
        for _ in 0..<60 where !focused() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(focused())
        #expect((other.firstResponder as? NSView) == nil)
    }

    /// ⌘F on the board asks for its filter field, and leaves the reader's find alone.
    @Test func findOnTheBoardAsksForItsFilter() {
        let model = WindowModel()
        model.showsBoard = true
        let reader = model.readerFind
        model.find(.showFindInterface)
        #expect(model.boardFind == 1)
        // Find Next has nothing to go to on the board.
        model.find(.nextMatch)
        #expect(model.boardFind == 1)
        #expect(model.readerFind == reader)
        model.showsBoard = false
        model.find(.showFindInterface)
        #expect(model.boardFind == 1)
    }

    /// The results under the field are reached from it: Down and Up choose a row, Return opens it,
    /// ⌘Return opens it in a new tab, and Escape on an empty field gives the keys back. The keys are
    /// given to the field's delegate as AppKit gives them, with no keyboard.
    @Test func theResultsAreReachedFromTheField() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Work"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "# Plan\n\nFirst.\n".write(to: root.appending(path: "Plan.md"), atomically: true, encoding: .utf8)
        try "# Planet\n\nSecond.\n".write(to: root.appending(path: "Work/Planet.md"), atomically: true, encoding: .utf8)
        try "# Diary\n\nWe made a plan today.\n".write(to: root.appending(path: "Diary.md"), atomically: true, encoding: .utf8)
        try "# Other\n\nNothing.\n".write(to: root.appending(path: "Other.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        store.settings.meaningSearch = false
        let tabs = WindowTabs()
        let model = tabs.current
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 1000, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NavigationSplitView {
            SidebarView(model: model)
        } detail: {
            Text("Detail")
        }.environment(store))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func find<V: NSView>(_ type: V.Type, in view: NSView?) -> V? {
            guard let view else { return nil }
            return view as? V ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        }
        try await wait { find(NSSearchField.self, in: window.contentView?.superview) != nil }
        let field = try #require(find(NSSearchField.self, in: window.contentView?.superview))
        let keys = try #require(field.delegate as? SidebarSearchField.Coordinator)
        func focused() -> Bool {
            (window.firstResponder as? NSView).map { sequence(first: $0, next: \.superview).contains { $0 === field } } == true
        }
        func press(_ selector: Selector, commandReturn: Bool = false) -> Bool { keys.take(selector, in: field, commandReturn: commandReturn) }
        let down = #selector(NSResponder.moveDown(_:)), up = #selector(NSResponder.moveUp(_:))
        let enter = #selector(NSResponder.insertNewline(_:)), escape = #selector(NSResponder.cancelOperation(_:))

        // With no results the arrows and Return are the field's own.
        #expect(SearchField.focus(in: window))
        #expect(!press(down) && !press(enter))

        // Two notes by name, then one by its text.
        model.query = "plan"
        try await wait { model.searchCount == 3 }
        #expect(model.searchCount == 3)
        try await wait { field.stringValue == "plan" }
        #expect(model.searchSelected == 0)
        // The row chosen is the list's selection.
        func selected() -> Int { find(NSTableView.self, in: window.contentView?.superview)?.selectedRow ?? -1 }
        try await wait { selected() >= 0 }
        let first = selected()
        #expect(first >= 0)
        #expect(press(down))
        #expect(model.searchSelected == 1)
        try await wait { selected() > first }
        #expect(selected() > first)
        #expect(press(down) && press(down) && press(down))
        // It stops at the last row, and at the first.
        #expect(model.searchSelected == 2)
        #expect(press(up) && press(up) && press(up))
        #expect(model.searchSelected == 0)
        // Every other command is the field's: editing keys, the cursor's moves.
        #expect(!press(#selector(NSResponder.deleteBackward(_:))))
        #expect(!press(#selector(NSResponder.moveLeft(_:))))
        #expect(!press(NSSelectorFromString("noop:")))
        // Escape with text in the field is the field's too: it empties it.
        #expect(!press(escape))

        // Return opens the row chosen: the hit in the text, with its word to find in the note.
        #expect(press(down) && press(down))
        #expect(focused())
        #expect(press(enter))
        try await wait { model.path == "Diary.md" }
        #expect(model.path == "Diary.md")
        #expect(model.findText == "plan")
        // The keys go to the note, so it is read at once.
        #expect(!focused())

        // A new query starts at the first row, and Return opens a note found by name with nothing to find.
        model.query = "planet"
        try await wait { model.searchCount == 1 && field.stringValue == "planet" }
        #expect(model.searchSelected == 0)
        model.findText = nil
        #expect(press(enter))
        try await wait { model.path == "Work/Planet.md" }
        #expect(model.path == "Work/Planet.md")
        #expect(model.findText == nil)

        // ⌘Return, which AppKit sends as `noop:`, opens the row in a new tab and leaves this one.
        model.query = "plan"
        try await wait { model.searchCount == 3 }
        #expect(press(NSSelectorFromString("noop:"), commandReturn: true))
        try await wait { tabs.tabs.count == 2 }
        #expect(tabs.tabs.count == 2)
        #expect(tabs.current.path == "Plan.md")
        #expect(model.path == "Work/Planet.md")

        // Escape on an empty field gives the keys back.
        model.query = ""
        try await wait { field.stringValue.isEmpty }
        #expect(SearchField.focus(in: window))
        #expect(focused())
        #expect(press(escape))
        #expect(!focused())
        // VoiceOver hears how many results there are and which keys reach them.
        model.query = "plan"
        try await wait { model.searchCount == 3 && field.stringValue == "plan" }
        #expect(field.accessibilityHelp()?.hasPrefix("3 results. Up and Down Arrow choose, Return opens") == true)
    }
}
