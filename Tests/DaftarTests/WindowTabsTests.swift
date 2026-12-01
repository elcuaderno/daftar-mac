import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// `DAFTAR_TABS_PICTURE=/tmp/tabs swift test --filter WindowTabsTests/picture`
/// writes the bar of tabs as pictures, light and dark, with no window on screen.
private let tabsPicture = ProcessInfo.processInfo.environment["DAFTAR_TABS_PICTURE"]

/// The tabs of a window: which one is in front after a tab is made, shown,
/// moved or closed, and what the app's commands act on.
@MainActor
@Suite(.serialized) struct WindowTabsTests {
    @Test func aWindowStartsWithOneTab() {
        let tabs = WindowTabs()
        #expect(tabs.tabs.count == 1)
        #expect(tabs.current === tabs.tabs[0])
        #expect(tabs.current.tabs === tabs)
        #expect(tabs.current.isShown)
    }

    @Test func aNewTabIsAfterTheOneInFrontAndTakesItsPlace() {
        let tabs = WindowTabs()
        let first = tabs.current
        let second = tabs.add()
        #expect(tabs.tabs.map(\.id) == [first.id, second.id])
        #expect(tabs.current === second)
        #expect(!first.isShown)
        // A tab made from the first of two goes between them.
        tabs.select(first)
        let third = tabs.add()
        #expect(tabs.tabs.map(\.id) == [first.id, third.id, second.id])
        #expect(tabs.current === third)
    }

    @Test func aNewTabIsFilledBeforeItIsShownAndHasTheInspectorOfTheOneItCameFrom() {
        let tabs = WindowTabs()
        tabs.current.inspector = false
        var adopted: [ObjectIdentifier] = []
        tabs.adopt = { adopted.append($0.id) }
        let tab = tabs.add { $0.page = .today }
        #expect(tab.showsToday)
        #expect(!tab.inspector)
        // The window's first tab is adopted when the window says how, and each new one as it is made.
        #expect(adopted == [tabs.tabs[0].id, tab.id])
    }

    @Test func closingTheTabInFrontShowsTheNextOrTheOneBeforeTheLast() {
        let tabs = WindowTabs()
        let first = tabs.current
        let second = tabs.add()
        let third = tabs.add()
        var released: [ObjectIdentifier] = []
        tabs.release = { released.append($0.id) }
        tabs.select(second)
        tabs.close(second)
        #expect(tabs.tabs.map(\.id) == [first.id, third.id])
        #expect(tabs.current === third)
        tabs.close(third)
        #expect(tabs.current === first)
        #expect(released == [second.id, third.id])
        // The last tab stays: the window closes instead.
        tabs.close(first)
        #expect(tabs.tabs.count == 1)
        #expect(tabs.current === first)
    }

    @Test func closingATabBehindLeavesTheOneInFront() {
        let tabs = WindowTabs()
        let first = tabs.current
        let second = tabs.add()
        tabs.close(first)
        #expect(tabs.tabs.map(\.id) == [second.id])
        #expect(tabs.current === second)
    }

    @Test func closeOthersLeavesOneTab() {
        let tabs = WindowTabs()
        let first = tabs.current
        _ = tabs.add()
        _ = tabs.add()
        var released = 0
        tabs.release = { _ in released += 1 }
        tabs.closeOthers(than: first)
        #expect(tabs.tabs.map(\.id) == [first.id])
        #expect(tabs.current === first)
        #expect(released == 2)
    }

    @Test func nextAndPreviousGoAroundTheEnds() {
        let tabs = WindowTabs()
        let first = tabs.current
        let second = tabs.add()
        let third = tabs.add()
        tabs.step(1)
        #expect(tabs.current === first)
        tabs.step(-1)
        #expect(tabs.current === third)
        tabs.step(-1)
        #expect(tabs.current === second)
        // One tab: nothing to step to.
        let alone = WindowTabs()
        alone.step(1)
        #expect(alone.current === alone.tabs[0])
    }

    @Test func aTabMovesAmongTheOthersAndStaysInFront() {
        let tabs = WindowTabs()
        let first = tabs.current
        let second = tabs.add()
        let third = tabs.add()
        tabs.move(third, to: 0)
        #expect(tabs.tabs.map(\.id) == [third.id, first.id, second.id])
        #expect(tabs.current === third)
        tabs.move(third, to: 99)
        #expect(tabs.tabs.map(\.id) == [first.id, second.id, third.id])
    }

    /// The menus act on the tab in front of the window in front.
    @Test func theMenusFollowTheTabInFront() {
        let tabs = WindowTabs()
        let first = tabs.current
        ActiveWindow.shared.model = first
        let second = tabs.add()
        #expect(ActiveWindow.shared.model === second)
        tabs.close(second)
        #expect(ActiveWindow.shared.model === first)
        // Another window's tabs do not take the menus.
        let other = WindowTabs()
        _ = other.add()
        #expect(ActiveWindow.shared.model === first)
        ActiveWindow.shared.model = nil
    }

    /// ⌘W closes a tab while there is more than one; the red button, and the
    /// last tab, close the window.
    @Test func closeClosesATabUntilOneIsLeft() {
        let window = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let tabs = WindowTabs()
        tabs.window = window
        #expect(WindowTabs.of(window) === tabs)
        #expect(!TabClose.closesTab(window, sender: nil))
        let second = tabs.add()
        #expect(!TabClose.closesTab(window, sender: NSButton()))
        #expect(tabs.tabs.count == 2)
        #expect(TabClose.closesTab(window, sender: NSMenuItem()))
        #expect(tabs.tabs.count == 1)
        #expect(tabs.current !== second)
        #expect(!TabClose.closesTab(window, sender: NSMenuItem()))
        // A window that is not Daftar's closes as ever.
        let plain = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        plain.isReleasedWhenClosed = false
        #expect(!TabClose.closesTab(plain, sender: NSMenuItem()))
    }

    /// A window on screen with its tabs, as `TabbedWindow` gives a Daftar window its tabs.
    private func window(with tabs: WindowTabs) -> NSWindow {
        let window = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        tabs.window = window
        window.orderBack(nil)
        return window
    }

    /// A tab dropped on another window's bar leaves its window for that one,
    /// with what it shows; a window whose last tab left closes.
    @Test func aTabGoesToAnotherWindow() {
        let here = WindowTabs(), there = WindowTabs()
        let hereWindow = window(with: here), thereWindow = window(with: there)
        defer { hereWindow.orderOut(nil); thereWindow.orderOut(nil) }
        let first = here.current
        let second = here.add { $0.page = .today }
        var released: [ObjectIdentifier] = [], adopted: [ObjectIdentifier] = []
        here.release = { released.append($0.id) }
        there.adopt = { adopted.append($0.id) }
        #expect(WindowTabs.tab(dragged: second.tabID) === second)
        there.take(second, at: 0)
        #expect(here.tabs.map(\.id) == [first.id])
        #expect(here.current === first)
        #expect(there.tabs.first === second)
        #expect(there.current === second)
        #expect(second.tabs === there)
        #expect(second.showsToday)
        #expect(released == [second.id])
        #expect(adopted.last == second.id)
        // The last tab of a window: the window goes.
        there.take(first, at: nil)
        #expect(!hereWindow.isVisible)
        #expect(there.tabs.contains { $0 === first })
        #expect(there.current === first)
        #expect(first.tabs === there)
    }

    /// A tab dropped in its own bar moves there and stays as it is.
    @Test func aTabDroppedInItsOwnBarMoves() {
        let tabs = WindowTabs()
        let first = tabs.current
        let second = tabs.add()
        tabs.take(second, at: 0)
        #expect(tabs.tabs.map(\.id) == [second.id, first.id])
        #expect(tabs.current === second)
    }

    /// Move Tab to New Window: the tab leaves, and the window that opens has it alone.
    @Test func aTabMovesToANewWindow() {
        let tabs = WindowTabs()
        let first = tabs.current
        let second = tabs.add { $0.page = .board }
        let made = WindowTabs()
        var opened = 0
        tabs.moveToNewWindow(second) {
            opened += 1
            // What the new window's view does when it appears.
            made.takeHandoff()
        }
        #expect(opened == 1)
        #expect(tabs.tabs.map(\.id) == [first.id])
        #expect(made.tabs.map(\.id) == [second.id])
        #expect(made.current === second)
        #expect(second.showsBoard)
        // The only tab of a window does not move: it is its window already.
        tabs.moveToNewWindow(first) { opened += 1 }
        #expect(opened == 1)
        // A window opened by New Window takes nothing.
        let plain = WindowTabs()
        let own = plain.current
        plain.takeHandoff()
        #expect(plain.tabs.map(\.id) == [own.id])
    }

    /// Merge All Windows: the other windows' tabs come after this one's, and those windows close.
    @Test func everyWindowsTabsComeToOne() {
        let here = WindowTabs(), there = WindowTabs()
        let hereWindow = window(with: here), thereWindow = window(with: there)
        defer { hereWindow.orderOut(nil); thereWindow.orderOut(nil) }
        let mine = here.current
        let theirs = there.current
        let more = there.add()
        here.mergeAll()
        #expect(here.tabs.prefix(1).map(\.id) == [mine.id])
        #expect(Set(here.tabs.map(\.id)) == [mine.id, theirs.id, more.id])
        #expect(here.current === mine)
        #expect(!thereWindow.isVisible)
        #expect(theirs.tabs === here && more.tabs === here)
    }

    /// ⌃Tab and ⇧⌘] show the next tab, ⌃⇧Tab and ⇧⌘[ the one before; other keys are left alone.
    @Test func theTabKeys() throws {
        let tabs = WindowTabs()
        let window = window(with: tabs)
        defer { window.orderOut(nil) }
        let first = tabs.current
        let second = tabs.add()
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: code))
        }
        #expect(TabKeys.takes(try key(48, .control), in: window))
        #expect(tabs.current === first)
        #expect(TabKeys.takes(try key(48, [.control, .shift]), in: window))
        #expect(tabs.current === second)
        #expect(TabKeys.takes(try key(30, [.command, .shift]), in: window))
        #expect(tabs.current === first)
        #expect(TabKeys.takes(try key(33, [.command, .shift]), in: window))
        #expect(tabs.current === second)
        // Tab alone, ⌘], and a key of another window are not the tabs' keys.
        #expect(!TabKeys.takes(try key(48, []), in: window))
        #expect(!TabKeys.takes(try key(30, .command), in: window))
        #expect(!TabKeys.takes(try key(48, .control), in: nil))
        #expect(tabs.current === second)
        // One tab: the keys go on to whoever wants them.
        tabs.close(second)
        #expect(!TabKeys.takes(try key(48, .control), in: window))
    }

    @Test func aTabIsNamedByItsPageOrItsNote() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-tabs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Work"), withIntermediateDirectories: true)
        try "# Plan\n".write(to: root.appending(path: "Work/Plan.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        let tabs = WindowTabs()
        #expect(tabs.current.title(store: store) == root.lastPathComponent)
        tabs.current.openTab("Work/Plan.md", store: store)
        #expect(tabs.tabs.count == 2)
        #expect(tabs.current.path == "Work/Plan.md")
        #expect(tabs.current.title(store: store) == "Plan")
        tabs.current.page = .today
        #expect(tabs.current.title(store: store) == "Today")
        // A note that is not in the vault opens the home page in the new tab.
        tabs.current.openTab("Gone.md", store: store)
        #expect(tabs.tabs.count == 3)
        #expect(tabs.current.path == nil)
    }

    // MARK: Reopen Closed Tab, and tabs of one name

    /// A vault with notes of one name in several folders, and its store.
    private func vault() throws -> (root: URL, store: VaultStore) {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-tabs-\(UUID().uuidString)")
        for folder in ["Companies/Baly/Tools", "Companies/Snapp/Tools", "Work"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        for note in ["Companies/Baly/Tools/Tools.md", "Companies/Snapp/Tools/Tools.md", "Work/Plan.md", "Scratchpad.md"] {
            try "# Note\n\none\n\ntwo\n\nthree\n".write(to: root.appending(path: note), atomically: true, encoding: .utf8)
        }
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        return (root, store)
    }

    @Test func aClosedTabOpensAgainWhereItWasOnItsNoteAtItsPlace() throws {
        let (_, store) = try vault()
        let tabs = WindowTabs()
        tabs.adopt = { $0.places = store.places }
        let first = tabs.current
        #expect(!tabs.canReopen && tabs.reopenClosed(store: store) == nil)
        first.open("Scratchpad.md", store: store)
        let second = tabs.add { $0.open("Work/Plan.md", store: store) }
        second.cursorLine = 4
        let third = tabs.add { $0.page = .board }
        tabs.close(second)
        #expect(tabs.closed == [WindowTabs.ClosedTab(tab: VaultTabs.Tab(path: "Work/Plan.md", page: nil), place: 1)])
        #expect(tabs.canReopen)
        let again = try #require(tabs.reopenClosed(store: store))
        #expect(tabs.tabs.map(\.id) == [first.id, again.id, third.id])
        #expect(tabs.current === again && again.tabs === tabs)
        #expect(again.path == "Work/Plan.md" && again.request?.line == 4)
        // It is a new tab: the history of the one closed is not kept.
        #expect(!again.canGoBack && !tabs.canReopen)
        // A page comes back as a page, over the note it had under it.
        third.open("Scratchpad.md", store: store)
        third.showsJobs = true
        tabs.close(third)
        let page = try #require(tabs.reopenClosed(store: store))
        #expect(page.showsJobs && page.path == "Scratchpad.md" && tabs.tabs.last === page)
        page.goBack()
        #expect(!page.showsPage && page.path == "Scratchpad.md")
    }

    @Test func anEmptyTabIsNotKeptAndOnlyTheLastTenAre() throws {
        let (_, store) = try vault()
        let tabs = WindowTabs()
        tabs.close(tabs.add())
        #expect(!tabs.canReopen)
        for _ in 0..<12 { tabs.close(tabs.add { $0.open("Work/Plan.md", store: store) }) }
        tabs.close(tabs.add { $0.page = .today })
        #expect(tabs.closed.count == WindowTabs.closedKept)
        #expect(tabs.closed.last?.tab == VaultTabs.Tab(path: nil, page: "today"))
        // The only tab is never closed, so never kept.
        tabs.close(tabs.current)
        #expect(tabs.tabs.count == 1 && tabs.closed.count == WindowTabs.closedKept)
    }

    @Test func theOtherTabsClosedTogetherComeBackInTheirPlaces() throws {
        let (_, store) = try vault()
        let tabs = WindowTabs()
        tabs.current.open("Scratchpad.md", store: store)
        let kept = tabs.add { $0.open("Work/Plan.md", store: store) }
        tabs.add { $0.open("Companies/Baly/Tools/Tools.md", store: store) }
        tabs.add { $0.page = .today }
        tabs.closeOthers(than: kept)
        #expect(tabs.tabs.count == 1 && tabs.closed.count == 3)
        while tabs.reopenClosed(store: store) != nil {}
        #expect(tabs.tabs.map(\.path) == ["Scratchpad.md", "Work/Plan.md", "Companies/Baly/Tools/Tools.md", nil])
        #expect(tabs.tabs.last?.showsToday == true)
    }

    @Test func aTabWhoseNoteWentIsPassedOverAndAChangeOfVaultForgetsThemAll() throws {
        let (root, store) = try vault()
        let tabs = WindowTabs()
        tabs.close(tabs.add { $0.open("Scratchpad.md", store: store) })
        tabs.close(tabs.add { $0.open("Work/Plan.md", store: store) })
        try FileManager.default.removeItem(at: root.appending(path: "Work/Plan.md"))
        // The note closed last is gone: the one before it comes back.
        #expect(tabs.reopenClosed(store: store)?.path == "Scratchpad.md")
        #expect(!tabs.canReopen)
        // Only gone notes left: nothing opens, and nothing is left to try.
        tabs.close(tabs.add { $0.open("Companies/Baly/Tools/Tools.md", store: store) })
        try FileManager.default.removeItem(at: root.appending(path: "Companies/Baly/Tools/Tools.md"))
        let before = tabs.tabs.count
        #expect(tabs.reopenClosed(store: store) == nil && tabs.tabs.count == before && !tabs.canReopen)
        // Another vault's tabs replace these: its window reopens nothing of the vault before.
        tabs.close(tabs.add { $0.open("Scratchpad.md", store: store) })
        #expect(tabs.canReopen)
        tabs.show(nil, store: store)
        #expect(!tabs.canReopen && tabs.closed.isEmpty)
    }

    // MARK: The tabs across launches

    /// A launch: a store of its own on the same vault and state folder, as
    /// the app has after Quit and a start.
    private func launch(_ root: URL, restore: Bool = true) -> (store: VaultStore, tabs: WindowTabs) {
        let settings = AppSettings(url: root.appending(path: "config/config.toml"))
        if settings.restoreTabs != restore { settings.restoreTabs = restore }
        let store = VaultStore(settings: settings, openVault: false)
        store.openSynchronously(root)
        let tabs = WindowTabs()
        tabs.adopt = { $0.places = store.places }
        store.windows = { [tabs] }
        return (store, tabs)
    }

    @Test func aLaunchOpensTheTabsOfTheLastQuit() throws {
        let (root, _) = try vault()
        let (store, tabs) = launch(root)
        // Nothing was kept yet: the first launch shows the home page.
        store.restoreTabs(into: tabs, environment: [:])
        #expect(tabs.isPristine)
        tabs.current.open("Scratchpad.md", store: store)
        let plan = tabs.add { $0.open("Work/Plan.md", store: store) }
        plan.cursorLine = 4
        tabs.add { $0.open("Companies/Baly/Tools/Tools.md", store: store) }
        tabs.current.page = .board
        tabs.add()
        tabs.select(plan)
        // Quit: the tabs of the window in front, and the reading places.
        store.keepTabs(quitting: true)
        store.places.write()
        // What AppKit takes down after Quit began is not written over it.
        store.keepTabs(of: WindowTabs())

        let (next, again) = launch(root)
        #expect(again.isPristine)
        next.restoreTabs(into: again, environment: [:])
        #expect(again.tabs.map(\.path) == ["Scratchpad.md", "Work/Plan.md", "Companies/Baly/Tools/Tools.md", nil])
        #expect(again.tabs.map(\.page) == [nil, nil, .board, nil])
        #expect(again.current.path == "Work/Plan.md" && again.current.request?.line == 4)
        #expect(again.chrome === again.current)
        // A tab opened again was never left: Back leads nowhere, but under a page to its note.
        #expect(again.tabs.map(\.canGoBack) == [false, false, true, false])
        // Only the tab in front has its views; the others are made when they are first shown.
        #expect(again.tabs.map(\.wasShown) == [false, true, false, false])
        again.select(again.tabs[0])
        #expect(again.tabs.map(\.wasShown) == [true, true, false, false])
        // Once in a launch: a second window opens on the home page.
        let second = WindowTabs()
        next.restoreTabs(into: second, environment: [:])
        #expect(second.isPristine)
    }

    @Test func aNoteThatWentIsLeftOutAndTheSettingOffStartsOnTheHomePage() throws {
        let (root, _) = try vault()
        let (store, tabs) = launch(root)
        tabs.current.open("Scratchpad.md", store: store)
        tabs.add { $0.open("Work/Plan.md", store: store) }
        // The window closes with the app still running: its tabs are kept then.
        store.keepTabs(of: tabs)
        try FileManager.default.removeItem(at: root.appending(path: "Work/Plan.md"))

        let (off, home) = launch(root, restore: false)
        off.restoreTabs(into: home, environment: [:])
        #expect(home.isPristine)
        // The setting is asked once in a launch: on again, the next launch opens them.
        let (on, again) = launch(root, restore: true)
        on.restoreTabs(into: again, environment: [:])
        #expect(again.tabs.map(\.path) == ["Scratchpad.md"])
    }

    @Test func aWindowThatShowsSomethingKeepsItAndAMeasuredRunStartsFromOneTab() throws {
        let (root, _) = try vault()
        let (store, tabs) = launch(root)
        tabs.current.open("Scratchpad.md", store: store)
        tabs.add { $0.open("Work/Plan.md", store: store) }
        store.keepTabs(quitting: true)

        // A `daftar://` address reached the window first: its note stays, alone.
        let (addressed, window) = launch(root)
        window.current.handle(URL(string: "daftar://open?path=Work/Plan.md")!, store: addressed)
        addressed.restoreTabs(into: window, environment: [:])
        #expect(window.tabs.map(\.path) == ["Work/Plan.md"])
        // `DAFTAR_PERF`: the script's own tabs, from one.
        let (measured, one) = launch(root)
        measured.restoreTabs(into: one, environment: ["DAFTAR_PERF": "/tmp/script"])
        #expect(one.isPristine)
        // With no window yet the store waits for one, and then it opens them.
        let (early, late) = launch(root)
        early.windows = { [] }
        early.restoreTabs(environment: [:])
        #expect(late.isPristine && early.restores)
        early.restoreTabs(into: late, environment: [:])
        #expect(late.tabs.map(\.path) == ["Scratchpad.md", "Work/Plan.md"] && !early.restores)
    }

    /// A launch with no vault, and a vault chosen in the window that is open:
    /// that window takes the tabs then, and a window opened later shows the home page.
    @Test func aVaultChosenInAnOpenWindowTakesTheTabsThenAndNoLaterWindowDoes() throws {
        let (root, _) = try vault()
        let (store, tabs) = launch(root)
        tabs.current.open("Scratchpad.md", store: store)
        tabs.add { $0.open("Work/Plan.md", store: store) }
        store.keepTabs(quitting: true)

        let chosen = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        let window = WindowTabs()
        chosen.windows = { [window] }
        // The window appeared with no vault: nothing to open yet.
        chosen.restoreTabs(into: window, environment: [:])
        #expect(window.isPristine && chosen.restores)
        chosen.open(root)
        #expect(chosen.root != nil && !chosen.restores)
        #expect(window.tabs.map(\.path) == ["Scratchpad.md", "Work/Plan.md"])
        let later = WindowTabs()
        chosen.restoreTabs(into: later, environment: [:])
        #expect(later.isPristine)
    }

    /// The bar of tabs, drawn: two notes of one name say their folders, a
    /// page and the home page have their icons.
    @Test func picture() async throws {
        guard let tabsPicture else { return }
        let (_, store) = try vault()
        let tabs = WindowTabs()
        tabs.current.open("Companies/Baly/Tools/Tools.md", store: store)
        tabs.add { $0.open("Companies/Snapp/Tools/Tools.md", store: store) }
        tabs.add { $0.open("Work/Plan.md", store: store) }
        tabs.add { $0.page = .today }
        tabs.add()
        tabs.select(tabs.tabs[1])
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let size = CGSize(width: 900, height: 44)
            let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: look)
            let hosting = NSHostingView(rootView: TabStrip(tabs: tabs).environment(store).frame(width: size.width, height: size.height).background(Palette.background))
            window.contentView = hosting
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(600))
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(tabsPicture)-\(name).png"))
        }
    }
}
