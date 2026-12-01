import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The page of a window with no vault, and the home page of a new one, on
/// made-up folders.
@MainActor
@Suite(.serialized) struct WelcomeViewTests {
    let base: URL
    let config: URL

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "daftar-welcome-\(UUID().uuidString)").standardizedFileURL
        config = base.appending(path: "config/config.toml")
        for name in ["Notes", "Work", "config"] { try FileManager.default.createDirectory(at: base.appending(path: name), withIntermediateDirectories: true) }
        try "# One\n".write(to: base.appending(path: "Notes/One.md"), atomically: true, encoding: .utf8)
    }

    func write(vault: String, vaults: [String]) throws {
        let list = vaults.map { "\"\($0)\"" }.joined(separator: ", ")
        try "vault = \"\(vault)\"\nvaults = [\(list)]\n".write(to: config, atomically: true, encoding: .utf8)
    }

    @Test func aVaultThatIsNotThereIsNotOpenedAndIsSaid() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let gone = base.appending(path: "Unplugged").path
        try write(vault: gone, vaults: [base.appending(path: "Notes").path, gone])
        // As at a start: the store opens the vault the file names, when its folder is there.
        let store = VaultStore(settings: AppSettings(url: config))
        #expect(store.root == nil)
        // The file still names it: nothing was written at the start.
        #expect(store.settings.vaultPath == gone)
        let said = try #require(WelcomeView.gone(store.settings.vaultPath))
        #expect(said.name == "Unplugged")
        #expect(said.folder.hasSuffix("/Unplugged"))
        // A vault that is there, or none named, says nothing.
        #expect(WelcomeView.gone(base.appending(path: "Notes").path) == nil)
        #expect(WelcomeView.gone(nil) == nil)
        #expect(WelcomeView.gone("") == nil)
        #expect(store.listedVaults.map(\.missing) == [false, true])
    }

    @Test func aVaultThatIsThereIsOpenedAtTheStart() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let notes = base.appending(path: "Notes").path
        try write(vault: notes, vaults: [notes])
        let store = VaultStore(settings: AppSettings(url: config))
        #expect(store.root?.path == notes)
    }

    @Test func onlyAFolderDroppedOpensAVault() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let note = base.appending(path: "Notes/One.md")
        let folder = base.appending(path: "Work")
        #expect(WelcomeView.folder(in: [note]) == nil)
        #expect(WelcomeView.folder(in: [URL(string: "https://example.com/vault")!]) == nil)
        #expect(WelcomeView.folder(in: [base.appending(path: "Nowhere")]) == nil)
        #expect(WelcomeView.folder(in: []) == nil)
        // The first folder among what was dropped.
        #expect(WelcomeView.folder(in: [note, folder, base.appending(path: "Notes")]) == folder)
    }

    @Test func thePageListsTheVaultsAsButtonsAndAMissingOneIsOff() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let gone = base.appending(path: "Unplugged").path
        try write(vault: gone, vaults: [base.appending(path: "Notes").path, base.appending(path: "Work").path, gone])
        let store = VaultStore(settings: AppSettings(url: config))
        let views = try AccessibilityTests()
        let found = try await views.elements(WelcomeView().environment(store), size: CGSize(width: 800, height: 700))
        views.expectNamedButtons(found)
        let buttons = found.filter { $0.role == NSAccessibility.Role.button.rawValue }.map(\.name)
        #expect(buttons.contains("Open Vault…"))
        #expect(buttons.contains { $0.hasPrefix("Notes, ") && $0.hasSuffix("/Notes") })
        #expect(buttons.contains { $0.hasPrefix("Work, ") })
        #expect(buttons.contains("Unplugged, missing"))
        let words = found.flatMap { [$0.name, $0.value] }
        #expect(words.contains { $0.contains("Your vault Unplugged is not at") && $0.contains("Connect its disk or choose another.") })
        #expect(words.contains { $0.contains("Any folder of Markdown notes works.") })
        // No picture of the icon for VoiceOver.
        #expect(!found.contains { $0.role == NSAccessibility.Role.image.rawValue })

        // Drawn: the page has no glass and no scroll view, so the picture shows it.
        let size = CGSize(width: 800, height: 700)
        let bitmap = try await OffScreen.draw(WelcomeView().environment(store).background(Palette.background), size: size, named: "welcome")
        let corner = try #require(OffScreen.color(bitmap, x: 6, y: 6, of: size))
        #expect(abs(corner.redComponent - 0xFA / 255) < 0.03, "\(corner)")
        // Something is drawn in the middle column: not one flat colour.
        var seen = Set<Int>()
        for y in stride(from: 40, to: 660, by: 4) {
            if let color = OffScreen.color(bitmap, x: 400, y: CGFloat(y), of: size) { seen.insert(Int(color.redComponent * 20)) }
        }
        #expect(seen.count > 2)
    }

    /// A disk connected while the page is up: the page looks at the folders again and stops saying the vault is gone.
    @Test func aVaultThatComesBackIsNoLongerSaidToBeGone() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let gone = base.appending(path: "Unplugged")
        try write(vault: gone.path, vaults: [gone.path])
        let store = VaultStore(settings: AppSettings(url: config))
        // Turns on the accessibility tree, as the other tests do.
        _ = try await AccessibilityTests().elements(Color.clear, size: CGSize(width: 10, height: 10))
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 800, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: WelcomeView().environment(store))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        func names() async throws -> [String] {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            _ = hosting.accessibilityChildren()
            try await Task.sleep(for: .milliseconds(600))
            var out: [String] = []
            func walk(_ node: Any, depth: Int) {
                guard depth < 40, let element = node as? NSObject else { return }
                func get(_ getter: String) -> Any? {
                    let selector = NSSelectorFromString(getter)
                    return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
                }
                func text(_ any: Any?) -> String { any as? String ?? (any as? NSAttributedString)?.string ?? "" }
                out.append(text(get("accessibilityLabel")))
                out.append(text(get("accessibilityValue")))
                for child in get("accessibilityChildren") as? [Any] ?? [] { walk(child, depth: depth + 1) }
            }
            walk(window, depth: 0)
            return out.filter { !$0.isEmpty }
        }
        var words = try await names()
        #expect(words.contains("Unplugged, missing"), "\(words)")
        #expect(words.contains { $0.contains("is not at") })
        // The disk is connected, and the app hears of it (a mount, or the app back in front).
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        words = try await names()
        #expect(!words.contains("Unplugged, missing"), "\(words)")
        #expect(words.contains { $0.hasPrefix("Unplugged, ") })
        #expect(!words.contains { $0.contains("is not at") })
    }

    @Test func theFirstRunHasNoListAndSaysWhatAVaultIs() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = VaultStore(settings: AppSettings(url: config))
        #expect(store.root == nil && store.listedVaults.isEmpty)
        let views = try AccessibilityTests()
        let found = try await views.elements(WelcomeView().environment(store), size: CGSize(width: 800, height: 700))
        let words = found.flatMap { [$0.name, $0.value] }
        #expect(words.contains { $0.contains("A vault is a folder of Markdown notes, usually a Git repository.") })
        #expect(!words.contains("Recent vaults"))
        #expect(!words.contains { $0.contains("is not at") })
        _ = try await OffScreen.draw(WelcomeView().environment(store).background(Palette.background), size: CGSize(width: 800, height: 700), dark: true, named: "welcome-first")
    }

    @Test func aNewVaultsHomePageOffersWhereToStart() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = VaultStore(settings: AppSettings(url: config), openVault: false)
        store.openSynchronously(base.appending(path: "Notes"))
        let views = try AccessibilityTests()
        let model = WindowModel()
        var found = try await views.elements(HomeView(model: model, pane: model.focused).environment(store))
        views.expectNamedButtons(found)
        var buttons = found.filter { $0.role == NSAccessibility.Role.button.rawValue }.map(\.name)
        #expect(buttons.contains("New Note") && buttons.contains("Inbox") && buttons.contains("Quick Open"), "\(buttons)")
        #expect(found.contains { ($0.name + $0.value).contains("Nothing here yet.") })
        // A note read is a list, and the offer goes.
        model.open("One.md", store: store)
        model.focused.request = nil
        found = try await views.elements(HomeView(model: model, pane: model.focused).environment(store))
        buttons = found.filter { $0.role == NSAccessibility.Role.button.rawValue }.map(\.name)
        #expect(!buttons.contains("New Note"))
        #expect(buttons.contains("One"))
    }

    @Test func anEmptyListSaysSoInOneLine() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let size = CGSize(width: 300, height: 60)
        let bitmap = try await OffScreen.draw(EmptyHint("No tasks here.", symbol: "checkmark.circle").background(Palette.background), size: size, named: "empty-hint")
        // Text in the middle, the page's colour at the edge.
        var dark = 0
        for x in stride(from: 60, to: 240, by: 1) {
            if let color = OffScreen.color(bitmap, x: CGFloat(x), y: 30, of: size), color.redComponent < 0.8 { dark += 1 }
        }
        #expect(dark > 5)
        let edge = try #require(OffScreen.color(bitmap, x: 4, y: 30, of: size))
        #expect(edge.redComponent > 0.9)
    }
}
