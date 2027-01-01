import AppKit
import DaftarCore
import SwiftUI
import Testing

@testable import DaftarUI

/// New Task and quick capture reading a task typed as one line, on a made-up
/// vault in a temporary folder. `DAFTAR_VIEWS_PICTURE=/tmp/views` writes both
/// as pictures. The windows here never ask for the keys, which the suites
/// beside this one need; the test of Return itself does, so it runs alone:
/// `DAFTAR_KEYS=1 swift test --filter QuickAddViewTests`.
@MainActor
@Suite(.serialized) struct QuickAddViewTests {
    let root: URL
    let store: VaultStore
    let tomorrow = Day.today().adding(days: 1)
    let today = Day.today()

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-quick-add-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: root.appending(path: "Tasks"), withIntermediateDirectories: true)
        try "# Work\n\n## Beta\n\n- [ ] Old\n\n## Later\n".write(to: root.appending(path: "Tasks/Work.md"), atomically: true, encoding: .utf8)
        try "- [ ] First\n".write(to: root.appending(path: "Tasks/HatchUp.md"), atomically: true, encoding: .utf8)
        try "# Inbox\n".write(to: root.appending(path: "Inbox.md"), atomically: true, encoding: .utf8)
        try "[areas.hatchup]\nname = \"HatchUp\"\ntasks = [\"Tasks/HatchUp.md\"]\n".write(to: root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        store.settings.captureTarget = "Inbox.md"
        store.settings.captureHeading = ""
    }

    func text(_ path: String) -> String { (try? String(contentsOf: root.appending(path: path), encoding: .utf8)) ?? "" }

    func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }

    /// New Task's sheet in a window off screen, with its text's field.
    func sheet(_ new: NewTask, keys: Bool = false) async throws -> (TestWindow, NSTextField) {
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 720, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: TaskEditSheet(new: new).environment(store))
        window.contentView = hosting
        if keys { window.makeKeyAndOrderFront(nil) } else { window.orderBack(nil) }
        hosting.layoutSubtreeIfNeeded()
        func field() -> NSTextField? { fields(hosting).first { ($0.placeholderString ?? "").hasPrefix("Call Sara") } }
        try await wait { field()?.stringValue == new.text }
        return (window, try #require(field()))
    }

    /// The names VoiceOver reads in [window]; the one that is [pressed] is pressed.
    @discardableResult
    func names(in window: NSWindow, pressing pressed: String? = nil) -> [String] {
        var names: [String] = []
        func call(_ element: NSObject, _ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
        }
        func walk(_ node: Any, depth: Int) {
            guard depth < 40, let element = node as? NSObject else { return }
            if let name = call(element, "accessibilityLabel") as? String, !name.isEmpty {
                names.append(name)
                if name == pressed, names.count(where: { $0 == pressed }) == 1 { _ = element.perform(NSSelectorFromString("accessibilityPerformPress")) }
            }
            for child in call(element, "accessibilityChildren") as? [Any] ?? [] { walk(child, depth: depth + 1) }
        }
        if let view = window.contentView { walk(view, depth: 0) }
        return names
    }

    func event(_ modifiers: NSEvent.ModifierFlags, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    }

    /// Waits for [done], for up to ten seconds, and asks no more once it is:
    /// the main thread is the other suites' too.
    func wait(until done: () -> Bool) async throws {
        for _ in 0..<100 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @Test func theSheetWritesTheLineAsItWasRead() async throws {
        let (window, _) = try await sheet(NewTask(path: "Tasks/Work.md", headingLine: 2, text: "Call Sara tomorrow p2 @hatchup every week"))
        defer { window.orderOut(nil) }
        try await wait { names(in: window).contains("@HatchUp") }
        let said = names(in: window)
        for chip in ["Scheduled tomorrow", "High priority", "@HatchUp", "Repeats every week"] { #expect(said.contains(chip), "\(said)") }
        #expect(window.performKeyEquivalent(with: try event(.command, in: window)))
        #expect(text("Tasks/HatchUp.md") == "- [ ] First\n- [ ] Call Sara ⏫ 🔁 every week ➕ \(today) ⏳ \(tomorrow)\n")
        #expect(!text("Tasks/Work.md").contains("Sara"))
    }

    @Test func aChipClickedKeepsItsWords() async throws {
        let (window, _) = try await sheet(NewTask(path: "Tasks/Work.md", headingLine: nil, text: "Plan the talk for tomorrow"))
        defer { window.orderOut(nil) }
        try await wait { names(in: window).contains("Scheduled tomorrow") }
        names(in: window, pressing: "Scheduled tomorrow")
        try await wait { !names(in: window).contains("Scheduled tomorrow") }
        #expect(window.performKeyEquivalent(with: try event(.command, in: window)))
        #expect(text("Tasks/Work.md").hasSuffix("- [ ] Plan the talk for tomorrow ➕ \(today)\n"), "\(text("Tasks/Work.md"))")
    }

    @Test func addAnotherWritesAndEmptiesTheLine() async throws {
        let (window, field) = try await sheet(NewTask(path: "Tasks/Work.md", headingLine: 2, text: "Call Sara tomorrow p2"))
        defer { window.orderOut(nil) }
        try await wait { names(in: window).contains("Add Another") }
        names(in: window, pressing: "Add Another")
        try await wait { field.stringValue.isEmpty }
        #expect(field.stringValue.isEmpty)
        #expect(text("Tasks/Work.md").contains("- [ ] Old\n- [ ] Call Sara ⏫ ➕ \(today) ⏳ \(tomorrow)\n\n## Later"), "\(text("Tasks/Work.md"))")
        // Nothing is left to add twice.
        names(in: window, pressing: "Add Another")
        #expect(text("Tasks/Work.md").components(separatedBy: "Sara").count == 2)
    }

    @Test func aTextSentFromAnotherAppIsRead() async throws {
        let (window, _) = try await sheet(NewTask(path: "Tasks/Work.md", headingLine: nil, text: "Reply to [the friday note](https://example.com) tomorrow"))
        defer { window.orderOut(nil) }
        #expect(window.performKeyEquivalent(with: try event(.command, in: window)))
        #expect(text("Tasks/Work.md").hasSuffix("- [ ] Reply to [the friday note](https://example.com) ➕ \(today) ⏳ \(tomorrow)\n"), "\(text("Tasks/Work.md"))")
    }

    /// Return adds the task, and ⇧Return adds it and takes the next one.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DAFTAR_KEYS"] != nil)) func returnAndShiftReturn() async throws {
        let (window, field) = try await sheet(NewTask(path: "Tasks/Work.md", headingLine: 2), keys: true)
        defer { window.orderOut(nil) }
        func enter(_ words: String, _ modifiers: NSEvent.ModifierFlags) async throws {
            window.makeFirstResponder(field)
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.insertText(words, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            try await Task.sleep(for: .milliseconds(300))
            NSApp.sendEvent(try event(modifiers, in: window))
            try await Task.sleep(for: .milliseconds(300))
        }
        try await enter("Call Sara tomorrow p2", .shift)
        #expect(field.stringValue.isEmpty)
        try await enter("Buy paper", .shift)
        #expect(field.stringValue.isEmpty)
        try await enter("Water plants daily", [])
        #expect(text("Tasks/Work.md").contains("""
            - [ ] Old
            - [ ] Call Sara ⏫ ➕ \(today) ⏳ \(tomorrow)
            - [ ] Buy paper ➕ \(today)
            - [ ] Water plants 🔁 every day ➕ \(today) ⏳ \(today)

            ## Later
            """), "\(text("Tasks/Work.md"))")
    }

    /// The panel's own controller: its Return, with an area's note and with the capture note.
    @Test func aCaptureGoesWhereItsLineSays() async throws {
        let controller = QuickCaptureController()
        controller.store = store
        controller.model.areas = store.quickAddAreas
        controller.model.draft = "Call Sara tomorrow @hatchup"
        controller.add(task: true)
        try await wait { text("Tasks/HatchUp.md").contains("Sara") }
        #expect(controller.model.error == nil && controller.model.draft.isEmpty)
        #expect(text("Tasks/HatchUp.md") == "- [ ] First\n- [ ] Call Sara ➕ \(today) ⏳ \(tomorrow)\n")
        controller.model.draft = "Buy paper p1"
        controller.add(task: true)
        try await wait { text("Inbox.md").contains("paper") }
        #expect(text("Inbox.md").contains("- [ ] Buy paper 🔺 ➕ \(today)\n"))
        // A thought is written as it was typed.
        controller.model.draft = "See Sara tomorrow p1"
        controller.add(task: false)
        try await wait { text("Inbox.md").contains("See Sara") }
        #expect(text("Inbox.md").contains("See Sara tomorrow p1\n"))
    }

    /// The chips come while the panel is open, and it grows to show them.
    @Test func thePanelGrowsForItsChips() async throws {
        _ = NSApplication.shared
        let model = CaptureModel()
        model.areas = store.quickAddAreas
        let panel = CapturePanel()
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let hosting = CaptureView.hosting(CaptureView(model: model, add: { _ in }, close: {}))
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        let before = panel.frame.height
        model.draft = "Call Sara tomorrow p2"
        try await wait { panel.frame.height > before + 10 }
        #expect(panel.frame.height > before + 10, "\(before) to \(panel.frame.height)")
        #expect(panel.frame.height >= hosting.fittingSize.height)
    }

    @Test func pictures() async throws {
        guard viewsPicture != nil else { return }
        let model = CaptureModel()
        model.areas = store.quickAddAreas
        model.target = "Scratchpad.md"
        model.draft = "Call Sara tomorrow p2 @hatchup every week"
        for dark in [true, false] {
            for box in [true, false] {
                model.asTask = box
                _ = try await OffScreen.draw(CaptureView(model: model, add: { _ in }, close: {}), size: CGSize(width: 560, height: 150), dark: dark, named: "capture-\(box ? "task" : "thought")\(dark ? "" : "-light")")
            }
            _ = try await OffScreen.draw(TaskEditSheet(new: NewTask(path: "Tasks/Work.md", headingLine: 2, text: model.draft)).environment(store), size: CGSize(width: 680, height: 600), dark: dark, named: "new-task\(dark ? "" : "-light")")
        }
    }
}
