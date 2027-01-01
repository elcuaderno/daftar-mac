import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// Tonight's note of a made-up vault: the card of the home page and of Today,
/// another one in its place, and the alert of a rule with `tonight = true`.
@MainActor
@Suite(.serialized) struct TonightBookTests {
    let root: URL
    let store: VaultStore
    /// 22:00 on 2026-12-26, whose order is C F D E B H A G.
    let evening = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 22))!

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-tonight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Learning"), withIntermediateDirectories: true)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        // C is too short.
        for name in "ABCDEFGH" { try note("Learning/\(name).md", words: name == "C" ? 2 : 500) }
        try vault("")
    }

    private func note(_ path: String, words: Int) throws {
        try String(repeating: "word ", count: words).write(to: root.appending(path: path), atomically: true, encoding: .utf8)
    }

    /// The vault opened with `[tonight]` and [more] in its `.daftar.toml`.
    private func vault(_ more: String, folders: String = "\"Learning\"") throws {
        try "[tonight]\nfolders = [\(folders)]\nmin_words = 3\n\n[notifications]\nmeetings = false\ndigest = false\n\n\(more)"
            .write(to: root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
    }

    private func picked(_ now: Date? = nil) async -> String? {
        await store.tonight.refresh(store, now: now ?? evening)
        return store.tonight.note?.title
    }

    @Test func anotherIsTheNextThatFitsAndIsKeptForTheNight() async throws {
        #expect(await picked() == "F")
        #expect(store.tonight.note == TonightsNote(path: "Learning/F.md", minutes: 2))
        var order = ""
        for _ in 0..<7 {
            store.tonight.another(now: evening)
            order += await picked() ?? "-"
        }
        #expect(order == "DEBHAGF")
        // Kept on this Mac, past midnight, and over the next night.
        store.tonight.another(now: evening)
        store.openSynchronously(root)
        #expect(await picked(evening.addingTimeInterval(3 * 3600)) == "D")
        #expect(await picked(evening.addingTimeInterval(24 * 3600)) == "H")
        // Nothing of it is in the vault's own files.
        #expect(FileManager.default.fileExists(atPath: TonightBook.file(root: root, directory: store.settings.stateDirectory).path))
        #expect(try !String(contentsOf: root.appending(path: ".daftar.toml"), encoding: .utf8).contains("2026-12-26"))
    }

    @Test func aHiddenNoteIsNeverPicked() async throws {
        try vault("[files]\nhidden = [\"F.md\"]\n")
        // `openSynchronously` reads the hidden files before the vault's settings.
        store.refreshHidden()
        #expect(await picked() == "D")
        // Show Hidden Files is this Mac's: the note stays the one of every device.
        store.settings.showHidden = true
        store.refreshHidden()
        #expect(await picked() == "D")
    }

    @Test func aNoteThatChangedIsReadAgain() async throws {
        #expect(await picked() == "F")
        try note("Learning/F.md", words: 1)
        #expect(await picked() == "F")
        store.noteChanged("Learning/F.md")
        #expect(await picked() == "D")
    }

    /// A byte order mark stays before `---`, so there is no front matter, as in daftar-cli and on Android.
    @Test func aByteOrderMarkIsReadAsTheOtherAppsReadIt() async throws {
        let text = "---\ntags: a b c\n---\ntwo words\n"
        try Data(text.utf8).write(to: root.appending(path: "Learning/F.md"))
        #expect(await picked() == "D")
        try Data("\u{FEFF}\(text)".utf8).write(to: root.appending(path: "Learning/F.md"))
        store.noteChanged("Learning/F.md")
        #expect(await picked() == "F")
    }

    @Test func thereIsNoNoteWhenItIsOffOrNoneFits() async throws {
        #expect(await picked() == "F")
        try vault("", folders: "")
        #expect(await picked() == nil)
        try vault("", folders: "\"Elsewhere\"")
        #expect(await picked() == nil)
    }

    @Test func aTonightRuleRingsWithTheNoteOfTheCard() async throws {
        try vault("[notifications.rules.read]\ntonight = true\nat = \"22:30\"\n")
        func plan(_ now: Date) async -> [Notifier.Planned] {
            await Notifier.wanted(store: store, now: now) ?? []
        }
        store.tonight.another(now: evening)
        let card = await picked()
        let alert = try #require(await plan(evening).first)
        #expect(card == "D" && alert.id == "rule.read")
        #expect(alert.title == "Tonight's read" && alert.body == "D · 2 min")
        #expect(alert.userInfo == ["open": "Learning/D.md"])
        #expect(alert.at == DateComponents(year: 2026, month: 12, day: 26, hour: 22, minute: 30))
        // Past its time it is the next night's, whose count starts at none.
        let next = try #require(await plan(evening.addingTimeInterval(3600)).first)
        #expect(next.body == "H · 2 min" && next.at.day == 27)
        // A rule after midnight rings with the note of the evening before.
        try vault("[notifications.rules.read]\ntonight = true\nat = \"01:00\"\n")
        #expect(await plan(evening).first?.body == "D · 2 min")
        // With nothing to name it does not ring.
        try vault("[notifications.rules.read]\ntonight = true\nat = \"22:30\"\n", folders: "")
        #expect(await plan(evening).isEmpty)
    }

    /// `VaultFollower` cancels a plan when the vault changes: one still
    /// reading notes then must not replace the alerts of the plan after it.
    @Test func aPlanThatWasCancelledWhileItReadIsDropped() async throws {
        try vault("[notifications.rules.read]\ntonight = true\nat = \"22:30\"\n")
        let older = Task { await Notifier.wanted(store: store, now: evening) }
        older.cancel()
        #expect(await older.value == nil)
        #expect(await Notifier.wanted(store: store, now: evening)?.map(\.id) == ["rule.read"])
    }

    /// The elements of the page with a name VoiceOver says, each with its press.
    private func named(_ host: NSView) -> [(name: String, press: () -> Void)] {
        var out: [(name: String, press: () -> Void)] = []
        func walk(_ node: Any, _ depth: Int) {
            guard depth < 40, let element = node as? NSObject else { return }
            // SwiftUI's elements answer the protocol's getters without declaring it.
            func get(_ getter: String) -> Any? {
                let selector = NSSelectorFromString(getter)
                return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
            }
            let press = NSSelectorFromString("accessibilityPerformPress")
            let name = [get("accessibilityLabel"), get("accessibilityTitle")].lazy.compactMap { $0 as? String }.first { !$0.isEmpty }
            if let name, element.responds(to: press) { out.append((name, { _ = element.perform(press) })) }
            for child in get("accessibilityChildren") as? [Any] ?? [] { walk(child, depth + 1) }
        }
        walk(host, 0)
        return out
    }

    @Test(arguments: [false, true]) func theCardOpensTheNoteAndNamesAnother(today: Bool) async throws {
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let model = WindowModel()
        let window = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Group {
            if today { TodayView(model: model) } else { HomeView(model: model, pane: model.focused) }
        }.environment(store))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        /// The card's button once it names [note].
        func card(_ note: TonightsNote?) async throws -> (name: String, press: () -> Void)? {
            let name = note.map { "Tonight's read: \($0.title), in Learning, \($0.minutes) minutes to read" }
            for _ in 0..<100 {
                host.layoutSubtreeIfNeeded()
                let found = named(host).first { $0.name.hasPrefix("Tonight's read: ") }
                if found?.name == name { return found }
                try await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
        // The page finds the note by itself, of the night this test runs in.
        for _ in 0..<100 where store.tonight.note == nil { try await Task.sleep(for: .milliseconds(50)) }
        let first = try #require(store.tonight.note)
        #expect(try await card(first) != nil, "\(named(host).map(\.name))")
        try #require(named(host).first { $0.name == "Another one" }).press()
        for _ in 0..<100 where store.tonight.note == first { try await Task.sleep(for: .milliseconds(50)) }
        let second = try #require(store.tonight.note)
        #expect(second != first && model.path == nil)
        try #require(try await card(second)).press()
        #expect(model.path == second.path)
        // Turned off, the card goes.
        model.focused.request = nil
        try vault("", folders: "")
        for _ in 0..<100 where named(host).contains(where: { $0.name.hasPrefix("Tonight's read") }) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!named(host).contains { $0.name.hasPrefix("Tonight's read") || $0.name == "Another one" })
    }
}
