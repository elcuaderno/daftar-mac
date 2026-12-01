import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The Settings window's panes, each drawn off screen and read as VoiceOver
/// reads it: a grouped form is a scroll view, which no picture shows.
@MainActor
@Suite(.serialized) struct SettingsViewsTests {
    let views: AccessibilityTests

    init() throws { views = try AccessibilityTests() }

    func words(_ page: SettingsPanes.Page) async throws -> [String] {
        let found = try await views.elements(SettingsView.content(of: page), size: CGSize(width: 660, height: 1400))
        return found.flatMap { [$0.name, $0.value] }.filter { !$0.isEmpty }
    }

    @Test func appearanceHasTheThreeMeasures() async throws {
        let words = try await words(.appearance)
        #expect(words.contains { $0.contains("Text width: 35 em") }, "\(words)")
        #expect(words.contains { $0.contains("Wide blocks: up to 60 em") })
        #expect(words.contains { $0.contains("Reading line: 18%") })
        // Under headers, with what belongs to the page and nothing of another's.
        for header in SettingsPanes.sections(of: .appearance) { #expect(words.contains { $0.caseInsensitiveCompare(header) == .orderedSame }, "\(header)") }
        #expect(!words.contains { $0.contains("Dock icon") })
    }

    /// What is wrong with the areas is said under the Areas row of This
    /// Vault › Tasks, as `daftar-cli doctor` names it; nothing when all is well.
    @Test func theAreasProblemsAreUnderTheAreasRow() async throws {
        #expect(try await !words(.tasks).contains { $0.hasPrefix("Problem: ") })
        try "[areas.work]\nname = \"Work\"\ntasks = [\"Work/Plan.md\", \"Tasks/Nope.md\"]\nfolders = [\"Gone\"]\n"
            .write(to: views.root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        views.store.openSynchronously(views.root)
        let words = try await words(.tasks)
        #expect(words.contains("Problem: area work: no note Tasks/Nope.md"), "\(words)")
        #expect(words.contains("Problem: area work: no folder Gone"))
    }

    @Test func everyPageDrawsItsSections() async throws {
        for page in [SettingsPanes.Page.general, .reading, .editor, .notifications, .terminal, .sync, .tasks, .files, .home] {
            let words = try await words(page)
            for header in SettingsPanes.sections(of: page) {
                #expect(words.contains { $0.caseInsensitiveCompare(header) == .orderedSame }, "\(page): \(header) in \(words)")
            }
        }
    }

    /// The spec's test 57: searching `zoom` finds one row, the text size, under Appearance › Text.
    @Test func searchingZoomFindsTheTextSize() async throws {
        let found = try await views.elements(SettingsSearchResults(query: "zoom") { _ in }, size: CGSize(width: 660, height: 800))
        let words = found.flatMap { [$0.name, $0.value] }.filter { !$0.isEmpty }
        #expect(words.contains("Appearance › Text"), "\(words)")
        #expect(words.contains { $0.hasPrefix("Text size: ") })
        #expect(!words.contains { $0.contains("Font size") })
        let none = try await views.elements(SettingsSearchResults(query: "zzz") { _ in }, size: CGSize(width: 660, height: 800))
        // The Settings search's empty state, with Open .daftar.toml.
        #expect(none.contains { ($0.name + $0.value).hasPrefix("No setting matches “zzz”. A key Daftar has no control for") } && none.contains { $0.name == "Open .daftar.toml" })
    }

    /// The check boxes of [view], in order, each with whether it can be pressed.
    func boxes<V: View>(_ view: V) async throws -> [Bool] {
        _ = try await views.elements(Color.clear, size: CGSize(width: 10, height: 10))
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 660, height: 1400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: view.environment(views.store))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        _ = hosting.accessibilityChildren()
        try await Task.sleep(for: .milliseconds(800))
        var out: [Bool] = []
        func walk(_ node: Any, depth: Int) {
            guard depth < 40, let element = node as? NSObject else { return }
            func get(_ getter: String, _ attribute: NSAccessibility.Attribute) -> Any? {
                let selector = NSSelectorFromString(getter)
                if element.responds(to: selector), let found = element.perform(selector)?.takeUnretainedValue() { return found }
                return element.accessibilityAttributeNames().contains(attribute) ? element.accessibilityAttributeValue(attribute) : nil
            }
            if get("accessibilityRole", .role) as? String == NSAccessibility.Role.checkBox.rawValue {
                let enabled = element.accessibilityAttributeNames().contains(.enabled)
                    ? (element.accessibilityAttributeValue(.enabled) as? NSNumber)?.boolValue
                    : (element.value(forKey: "accessibilityEnabled") as? NSNumber)?.boolValue
                out.append(enabled ?? false)
            }
            for child in get("accessibilityChildren", .children) as? [Any] ?? [] { walk(child, depth: depth + 1) }
        }
        walk(window, depth: 0)
        return out
    }

    @Test func neovimsRowsAreOffUntilNeovimIsOn() async throws {
        // Six of Writing, two of Modes, then Neovim's: its switch, the slide, the trail and the blur.
        views.store.settings.vimMode = false
        let off = try await boxes(SettingsView.content(of: .editor))
        #expect(off == Array(repeating: true, count: 9) + [false, false, false], "\(off)")
        views.store.settings.vimMode = true
        let on = try await boxes(SettingsView.content(of: .editor))
        #expect(on == Array(repeating: true, count: 12), "\(on)")
    }
}
