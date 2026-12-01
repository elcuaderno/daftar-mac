import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// Where `LauncherPanelTests.picture` writes the panel's rows, when asked:
/// `DAFTAR_LAUNCHER_PICTURE=/tmp/launcher swift test --filter LauncherPanelTests/picture`
/// writes `/tmp/launcher-rows.png`, drawn by the views with no window on screen.
private let launcherPicture = ProcessInfo.processInfo.environment["DAFTAR_LAUNCHER_PICTURE"]

/// A view that can have the keys, standing for the note under the panel.
private struct KeysProbe: NSViewRepresentable {
    final class Probe: NSView {
        override var acceptsFirstResponder: Bool { true }
    }
    func makeNSView(context: Context) -> Probe { Probe(frame: CGRect(x: 0, y: 0, width: 50, height: 50)) }
    func updateNSView(_ view: Probe, context: Context) {}
}

/// Quick Open and the command palette as one panel over the window: who has
/// the keys, what Return does with each modifier, and what ⌘W closes.
@MainActor
@Suite(.serialized) struct LauncherPanelTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-launcher-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Work"), withIntermediateDirectories: true)
        for (path, text) in [("Plan.md", "# Plan\n\n## Steps\n\nFirst.\n"), ("Work/Planet.md", "# Planet\n"), ("Diary.md", "# Diary\n"), ("Other.md", "# Other\n")] {
            try text.write(to: root.appending(path: path), atomically: true, encoding: .utf8)
        }
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    private func find<V: NSView>(_ type: V.Type, in view: NSView?) -> V? {
        guard let view else { return nil }
        return view as? V ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    /// A window off screen with something that has the keys, and the panel's layer over it.
    private func window(_ tabs: WindowTabs) -> NSWindow {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(x: -5000, y: -5000, width: 1000, height: 700), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NavigationSplitView {
            Text("Sidebar")
        } detail: {
            KeysProbe()
        }
        .overlay { LauncherLayer(tabs: tabs) }
        .environment(store))
        // Not `tabs.window`: a window registered as Daftar's is one that another
        // suite running beside this one merges (`mergeAll`) or moves to its vault.
        window.orderBack(nil)
        return window
    }

    @Test func thePanelTakesTheKeysAtOnceAndGivesThemBack() async throws {
        let tabs = WindowTabs()
        let model = tabs.current
        let window = window(tabs)
        defer { window.orderOut(nil) }
        try await wait { find(KeysProbe.Probe.self, in: window.contentView) != nil }
        let probe = try #require(find(KeysProbe.Probe.self, in: window.contentView))
        #expect(window.makeFirstResponder(probe))
        #expect(find(LauncherField.Field.self, in: window.contentView) == nil)

        model.openSwitcher()
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.currentEditor() != nil }
        let field = try #require(find(LauncherField.Field.self, in: window.contentView))
        // The field has the keys, and the monitor that held them for it lets them through.
        #expect(field.currentEditor() != nil && window.firstResponder === field.currentEditor())
        #expect(model.switcherFieldFocused)
        #expect(field.accessibilityLabel() == "Quick Open")
        // The panel is over the window's own views: a click at the field is the field's.
        try await wait { field.frame.width > 100 }
        let middle = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        let hit = try #require(window.contentView?.superview?.hitTest(middle))
        #expect(sequence(first: hit, next: \.superview).contains { $0 === field })
        #expect(field.currentEditor().map { $0.frame.width > 100 } == true)

        // Escape closes it, and what had the keys has them again.
        let keys = try #require(field.delegate as? LauncherField.Coordinator)
        #expect(keys.take(#selector(NSResponder.cancelOperation(_:))))
        #expect(!model.launcherOpen)
        try await wait { window.firstResponder === probe }
        #expect(window.firstResponder === probe)
        #expect(find(LauncherField.Field.self, in: window.contentView) == nil)

        // ⇧⌘P is the same panel on the commands, with a field of its own text.
        model.openSwitcher()
        model.switcherQuery = "plan"
        model.palette = true
        #expect(!model.quickOpen && model.switcherQuery.isEmpty)
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.accessibilityLabel() == "Command Palette" }
        let palette = try #require(find(LauncherField.Field.self, in: window.contentView))
        #expect(palette.accessibilityLabel() == "Command Palette")
        try await wait { palette.currentEditor() != nil }
        #expect(window.firstResponder === palette.currentEditor())
        // Every other key is the field's own.
        let paletteKeys = try #require(palette.delegate as? LauncherField.Coordinator)
        #expect(!paletteKeys.take(#selector(NSResponder.deleteBackward(_:))))
        #expect(!paletteKeys.take(#selector(NSResponder.moveLeft(_:))))
        #expect(!paletteKeys.take(NSSelectorFromString("noop:"), command: true))
        // ⌘P over the palette is Quick Open again.
        model.openSwitcher()
        #expect(model.quickOpen && !model.palette)
        model.closeLauncher()
    }

    @Test func returnOpensHereInANewTabOrInTheOtherPane() async throws {
        let tabs = WindowTabs()
        let model = tabs.current
        let window = window(tabs)
        defer { window.orderOut(nil) }
        func keys() async throws -> LauncherField.Coordinator {
            try await wait { find(LauncherField.Field.self, in: window.contentView)?.currentEditor() != nil }
            return try #require(find(LauncherField.Field.self, in: window.contentView)?.delegate as? LauncherField.Coordinator)
        }
        let enter = #selector(NSResponder.insertNewline(_:)), down = #selector(NSResponder.moveDown(_:))

        // Return opens the first row here; Down chooses the next one.
        model.openSwitcher()
        var panel = try await keys()
        model.switcherQuery = "plan"
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.stringValue == "plan" }
        #expect(panel.take(down) && panel.take(enter))
        #expect(model.path == "Work/Planet.md")
        #expect(!model.launcherOpen)

        // Nothing typed: the notes read last, without the one on screen.
        model.open("Diary.md", store: store)
        model.open("Other.md", store: store)
        model.openSwitcher()
        panel = try await keys()
        #expect(panel.take(enter))
        #expect(model.path == "Diary.md")

        // ⌘Return, which AppKit sends as `noop:`, opens in a new tab and leaves this one.
        model.openSwitcher()
        panel = try await keys()
        model.switcherQuery = "plan#steps"
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.stringValue == "plan#steps" }
        #expect(panel.take(NSSelectorFromString("noop:"), command: true, isReturn: true))
        #expect(tabs.tabs.count == 2)
        #expect(tabs.current !== model && tabs.current.path == "Plan.md")
        #expect(model.path == "Diary.md" && !model.launcherOpen)
        tabs.close(tabs.current)
        try await wait { tabs.chrome === model }

        // ⌥Return opens in the other pane, which is made for it, and the focus stays.
        model.openSwitcher()
        panel = try await keys()
        model.switcherQuery = "other"
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.stringValue == "other" }
        #expect(panel.take(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), option: true))
        #expect(model.isSplit)
        #expect(model.path == "Diary.md")
        #expect(model.other(than: model.focused)?.path == "Other.md")

        // Return with nothing found opens nothing and leaves the panel.
        model.openSwitcher()
        panel = try await keys()
        model.switcherQuery = "zzzz"
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.stringValue == "zzzz" }
        #expect(panel.take(enter))
        #expect(model.quickOpen && model.path == "Diary.md")
        model.closeLauncher()
    }

    /// ⌘Return opens a new tab: the view that had the keys before the panel is the tab
    /// left, whose views stay in the window unseen, and it is not given them back.
    @Test func aNewTabIsNotLeftWithTheKeysOfTheTabBehind() async throws {
        let tabs = WindowTabs()
        let model = tabs.current
        let window = window(tabs)
        defer { window.orderOut(nil) }
        try await wait { find(KeysProbe.Probe.self, in: window.contentView) != nil }
        let probe = try #require(find(KeysProbe.Probe.self, in: window.contentView))
        #expect(window.makeFirstResponder(probe))
        model.openSwitcher()
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.currentEditor() != nil }
        let panel = try #require(find(LauncherField.Field.self, in: window.contentView)?.delegate as? LauncherField.Coordinator)
        model.switcherQuery = "plan#steps"
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.stringValue == "plan#steps" }
        #expect(panel.take(NSSelectorFromString("noop:"), command: true, isReturn: true))
        #expect(tabs.tabs.count == 2 && tabs.current !== model)
        // The layer shows the new tab, with no panel: the field leaves the window.
        try await wait { tabs.chrome !== model && find(LauncherField.Field.self, in: window.contentView) == nil }
        #expect(find(LauncherField.Field.self, in: window.contentView) == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(window.firstResponder !== probe)
    }

    /// A tab chosen while the panel is open (⌘T, a tab's key) closes the panel of the tab
    /// left, and its key monitor with it: the keys typed next are the new tab's.
    @Test func anotherTabClosesThePanel() {
        let tabs = WindowTabs()
        let first = tabs.current
        first.openSwitcher()
        #expect(first.quickOpen)
        let second = tabs.add()
        #expect(tabs.current === second)
        #expect(!first.launcherOpen)
        second.palette = true
        tabs.select(first)
        #expect(!second.launcherOpen && !first.launcherOpen)
    }

    @Test func anAngleInQuickOpenRunsACommandAndTheWindowKeepsTheOnesUsed() async throws {
        let tabs = WindowTabs()
        let model = tabs.current
        let window = window(tabs)
        defer { window.orderOut(nil) }
        model.openSwitcher()
        try await wait { find(LauncherField.Field.self, in: window.contentView)?.currentEditor() != nil }
        let field = try #require(find(LauncherField.Field.self, in: window.contentView))
        let panel = try #require(field.delegate as? LauncherField.Coordinator)
        model.switcherQuery = "> board"
        try await wait { field.stringValue == "> board" && field.accessibilityLabel() == "Command Palette" }
        #expect(field.accessibilityLabel() == "Command Palette")
        #expect(panel.take(#selector(NSResponder.insertNewline(_:))))
        #expect(!model.launcherOpen)
        try await wait { model.showsBoard }
        #expect(model.showsBoard)
        // Every tab of the window has the commands used last.
        #expect(model.usedCommands == ["go.board"])
        let second = tabs.add()
        #expect(second.usedCommands == ["go.board"])
        second.used("go.today")
        #expect(model.usedCommands == ["go.today", "go.board"])
        // A tab with no window keeps its own.
        let alone = WindowModel()
        alone.used("go.home")
        #expect(alone.usedCommands == ["go.home"] && model.usedCommands.first == "go.today")
    }

    /// ⌘W with the panel open closes the panel and no tab, and the tab keys wait for it.
    @Test func closeClosesThePanelFirst() throws {
        let window = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let tabs = WindowTabs()
        tabs.window = window
        let first = tabs.current
        first.openSwitcher()
        // One tab: ⌘W would close the window.
        #expect(TabClose.closesTab(window, sender: NSMenuItem()))
        #expect(!first.launcherOpen && tabs.tabs.count == 1)
        #expect(!TabClose.closesTab(window, sender: NSMenuItem()))
        let second = tabs.add()
        second.palette = true
        let tab = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        #expect(!TabKeys.takes(tab, in: window))
        #expect(tabs.current === second)
        #expect(TabClose.closesTab(window, sender: NSMenuItem()))
        #expect(!second.launcherOpen && tabs.tabs.count == 2)
        // The red button closes the window, panel or not.
        second.palette = true
        #expect(!TabClose.closesTab(window, sender: NSButton()))
        second.closeLauncher()
        #expect(TabKeys.takes(tab, in: window))
        #expect(tabs.current === first)
        #expect(TabClose.closesTab(window, sender: NSMenuItem()))
        #expect(tabs.tabs.count == 1)
    }

    @Test func picture() async throws {
        guard let launcherPicture else { return }
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let rows = VStack(spacing: 1) {
                LauncherRow(symbol: "doc.text", title: "Plan for the Week", marks: [0, 1, 2, 3], detail: "Work › Projects", chosen: true)
                LauncherRow(symbol: "doc.text", title: "Planet", marks: [0, 1, 2, 3], detail: "Learning › Astronomy", detailMarks: [], chosen: false)
                LauncherRow(symbol: "number", title: "## Steps", marks: [3, 4], detail: "Plan — Work", chosen: false)
                LauncherRow(symbol: "doc.text", title: "An old concept", detail: "Archive", chosen: false, dimmed: true)
                LauncherRow(symbol: "arrow.triangle.2.circlepath", title: "Sync Now", marks: [0, 5], detail: "Git", shortcut: "⇧⌘S", chosen: false)
                LauncherRow(symbol: "sun.max.fill", title: "Today", detail: "Go", shortcut: "⌘1", chosen: true)
                Divider().padding(.top, 6)
                LauncherKeys(keys: Launcher.keys(.files, hasRows: true))
            }
            .padding(6)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(20)
            try await draw(rows, size: CGSize(width: 660, height: 300), appearance: appearance, to: "\(launcherPicture)-rows-\(name).png")
        }
    }

    private func draw<V: View>(_ view: V, size: CGSize, appearance: NSAppearance.Name, to path: String) async throws {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        let hosting = NSHostingView(rootView: view.environment(store).frame(width: size.width, height: size.height).background(Palette.background))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(900))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: path))
    }
}
