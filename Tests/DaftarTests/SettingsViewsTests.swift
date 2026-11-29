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

    func words(_ pane: SettingsPanes.Pane) async throws -> [String] {
        let found = try await views.elements(SettingsView.content(of: pane), size: CGSize(width: 660, height: 1400))
        return found.flatMap { [$0.name, $0.value] }.filter { !$0.isEmpty }
    }

    @Test func readingHasTheThreeMeasures() async throws {
        let words = try await words(.reading)
        #expect(words.contains { $0.contains("Text width: 35 em") }, "\(words)")
        #expect(words.contains { $0.contains("Wide blocks: up to 60 em") })
        #expect(words.contains { $0.contains("Reading line: 18%") })
        // Under headers, with what belongs to reading and nothing of the app's.
        for header in SettingsPanes.sections(of: .reading) { #expect(words.contains { $0.caseInsensitiveCompare(header) == .orderedSame }, "\(header)") }
        #expect(!words.contains { $0.contains("Dock icon") })
    }

    @Test func everyPaneDrawsItsSections() async throws {
        for pane in [SettingsPanes.Pane.general, .editor, .files, .git, .notifications, .terminal] {
            let words = try await words(pane)
            for header in SettingsPanes.sections(of: pane) {
                #expect(words.contains { $0.caseInsensitiveCompare(header) == .orderedSame }, "\(pane): \(header) in \(words)")
            }
        }
    }

    /// The check boxes of [view], in order, each with whether it can be pressed.
    func boxes<V: View>(_ view: V) async throws -> [Bool] {
        _ = try await views.elements(Color.clear, size: CGSize(width: 10, height: 10))
        let window = NSWindow(contentRect: CGRect(x: -4000, y: -4000, width: 660, height: 1400), styleMask: [.titled], backing: .buffered, defer: false)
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
        let off = try await boxes(EditorSettings())
        #expect(off == Array(repeating: true, count: 9) + [false, false, false], "\(off)")
        views.store.settings.vimMode = true
        let on = try await boxes(EditorSettings())
        #expect(on == Array(repeating: true, count: 12), "\(on)")
    }
}
