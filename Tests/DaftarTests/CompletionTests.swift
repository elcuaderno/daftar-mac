import AppKit
import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// `[[` and `#` completion and Copy Block Link in the editor, on a made-up
/// vault in a temporary folder with its own settings file and pasteboard.
@MainActor
@Suite(.serialized) struct CompletionTests {
    let root: URL
    let store: VaultStore
    let controller: EditorController
    let view: NoteTextView
    let window: NSWindow

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-completion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Notes"), withIntermediateDirectories: true)
        try "# Plan\n\nA first step.\n\n## Later\n- [ ] first #project/daftar\n".write(to: root.appending(path: "Notes/Plan.md"), atomically: true, encoding: .utf8)
        try "---\naliases: [k8s]\n---\n# Kubernetes\n\n## Pods\n\nA pod runs containers.\n\nServices find pods ^svc\n"
            .write(to: root.appending(path: "Notes/Kubernetes.md"), atomically: true, encoding: .utf8)
        try "#project and #home\n".write(to: root.appending(path: "Notes/Tags.md"), atomically: true, encoding: .utf8)
        let settings = AppSettings(url: root.appending(path: "config/config.toml"))
        store = VaultStore(settings: settings, openVault: false)
        store.openSynchronously(root)
        VaultStore.linkPasteboard = NSPasteboard(name: NSPasteboard.Name("daftar-test-\(UUID().uuidString)"))
        controller = EditorController(store: store)
        let scroll = NoteTextView.scrollableNoteView()
        view = scroll.documentView as! NoteTextView
        view.controller = controller
        controller.view = view
        controller.load("Notes/Plan.md")
        // A window, off screen, gives the view its undo manager.
        window = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
    }

    /// [text] typed at the end; a link's `]]` is put after the cursor, as `[[` does.
    func type(_ text: String) {
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.insertText(text, replacementRange: view.selectedRange())
        if text.contains("[[") {
            view.insertText("]]", replacementRange: view.selectedRange())
            view.setSelectedRange(NSRange(location: (view.string as NSString).length - 2, length: 0))
        }
    }

    /// The link list at the caret, opened as `[[` and ⌘K open it: what it
    /// takes the place of, and its rows.
    func rows() -> (range: NSRange, labels: [String]) {
        view.complete(nil)
        guard let bar = view.extras.linkBar else { return (NSRange(location: NSNotFound, length: 0), []) }
        return (bar.range, bar.rows.map(\.label))
    }

    /// The row [label] chosen with Down and written with Return, as the keys do.
    func choose(_ label: String, in range: NSRange) {
        guard let bar = view.extras.linkBar, let index = bar.rows.firstIndex(where: { $0.label == label }) else {
            Issue.record("no row \(label)")
            return
        }
        #expect(bar.range == range)
        for _ in 0..<(index - bar.chosen) { view.doCommand(by: #selector(NSResponder.moveDown(_:))) }
        #expect(view.extras.linkBar?.choice?.label == label)
        view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(view.extras.linkBar == nil)
    }

    @Test func aHeadingOfAnotherNote() {
        type("[[Kubernetes#")
        let (range, labels) = rows()
        #expect(labels == ["Kubernetes", "  Pods"])
        choose("  Pods", in: range)
        #expect(view.string.hasSuffix("[[Kubernetes#Pods]]"))
        #expect(view.selectedRange().location == (view.string as NSString).length)
    }

    @Test func theHeadingsOfThisNoteAsTyped() {
        type("\n### New\n[[#")
        let (range, labels) = rows()
        #expect(labels == ["Plan", "  Later", "    New"])
        choose("  Later", in: range)
        #expect(view.string.hasSuffix("[[#Later]]"))
    }

    @Test func anAliasWritesTheNoteAndTheAlias() {
        type("[[k8s")
        let (range, labels) = rows()
        #expect(labels.first == "k8s → Kubernetes")
        choose("k8s → Kubernetes", in: range)
        #expect(view.string.hasSuffix("[[Kubernetes|k8s]]"))
    }

    @Test func aBlockWithAnIdIsLinkedAsItIs() {
        type("[[Kubernetes#^")
        let (range, labels) = rows()
        #expect(labels == ["A pod runs containers.", "Services find pods  ^svc"])
        choose("Services find pods  ^svc", in: range)
        #expect(view.string.hasSuffix("[[Kubernetes#^svc]]"))
    }

    @Test func aBlockWithoutAnIdGetsOneInItsFile() async throws {
        type("[[Kubernetes^pod run")
        let (range, labels) = rows()
        #expect(labels == ["A pod runs containers."])
        choose("A pod runs containers.", in: range)
        let link = try #require(view.string.firstMatch(of: /\[\[Kubernetes#\^([a-z0-9]{6})\]\]/))
        let file = root.appending(path: "Notes/Kubernetes.md")
        for _ in 0..<100 where !((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("^" + link.1) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try String(contentsOf: file, encoding: .utf8).contains("A pod runs containers. ^\(link.1)\n"))
    }

    @Test func aTagAtAWordsStart() {
        type("Some #proj")
        let (range, labels) = rows()
        #expect((view.string as NSString).substring(with: range) == "proj")
        #expect(labels.first == "#project  1")
        #expect(labels.contains("#project/daftar  1"))
        choose("#project/daftar  1", in: range)
        #expect(view.string.hasSuffix("Some #project/daftar"))
    }

    /// Keys typed one by one, as the keyboard sends them.
    func press(_ text: String) {
        for character in text { view.insertText(String(character), replacementRange: view.selectedRange()) }
    }

    /// The keys stay in the text, so the list says itself: once when it opens, then the chosen row when the keys stop.
    @Test func voiceOverHearsTheListAndReadsItsRows() async throws {
        var said: [String] = []
        view.extras.speaker.say = { said.append($0) }
        func heard(_ count: Int) async -> Bool {
            for _ in 0..<100 where said.count < count { try? await Task.sleep(for: .milliseconds(20)) }
            return said.count == count
        }
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        press("\n#pro")
        view.complete(nil)
        let list = try #require(view.extras.linkList)
        let bar = try #require(view.extras.linkBar)
        #expect(bar.rows.count >= 2)
        #expect(await heard(1))
        #expect(said.first == "Tags, \(bar.rows.count) rows. \(CompletionList.spoken(bar.rows[0])), 1 of \(bar.rows.count)", "\(said)")
        let rows = try #require(list.accessibilityChildren() as? [DrawnRow])
        #expect(list.isAccessibilityElement() && rows.map { $0.accessibilityLabel() } == bar.rows.map(CompletionList.spoken))
        #expect(rows.map { $0.isAccessibilitySelected() } == bar.rows.indices.map { $0 == 0 })
        view.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(await heard(2))
        #expect(said.last == "\(CompletionList.spoken(bar.rows[1])), 2 of \(bar.rows.count)")
        // A row's press writes it, as a click does.
        #expect(rows[0].accessibilityPerformPress())
        #expect(view.string.hasSuffix(bar.rows[0].label.prefix { $0 != " " }) && view.extras.linkList == nil)
    }

    @Test func theListOpensOnBracketsFollowsTheTypingAndWritesOneStep() throws {
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        let before = view.string
        press("See [[")
        // `[[` closes the link and opens the list; it listens with no row until a letter is typed.
        #expect(view.string == before + "See [[]]")
        let opened = try #require(view.extras.linkBar)
        #expect(opened.kind == .link && opened.range.length == 0)
        press("kube")
        let bar = try #require(view.extras.linkBar)
        #expect(bar.range.length == 4 && bar.rows.first?.label == "Kubernetes" && bar.chosen == 0)
        // Each note with its folder, the list under the typed text, never with the keys.
        #expect(bar.rows.first?.detail == "Notes")
        let list = try #require(view.extras.linkList)
        #expect(!list.isHidden && !list.acceptsFirstResponder && list.frame.width == CompletionList.width)
        let start = try #require(view.letterCaret(at: bar.start))
        // 4 points under the typed text, or over it when the editor has no room below (a small screen, as a runner's).
        let under = abs(list.frame.minY - (start.maxY + 4)) < 0.5
        let over = abs(list.frame.maxY - (start.minY - 4)) < 0.5
        #expect(under || over)
        view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(view.string == before + "See [[Kubernetes]]")
        #expect(view.selectedRange() == NSRange(location: (view.string as NSString).length, length: 0))
        #expect(view.extras.linkBar == nil && view.extras.linkList == nil)
        // Undo takes the row back out.
        view.undoManager?.undo()
        #expect(!view.string.contains("Kubernetes"))
    }

    @Test func aNameNoNoteHasGetsARowThatLinksIt() throws {
        type("[[Brand new")
        let (range, labels) = rows()
        #expect(labels.last == "Link to new note \u{201C}Brand new\u{201D}")
        #expect(view.extras.linkBar?.rows.last?.kind == .newNote)
        choose("Link to new note \u{201C}Brand new\u{201D}", in: range)
        #expect(view.string.hasSuffix("[[Brand new]]"))
        // A name a note has gets no such row, in any case.
        type("\n[[plan")
        #expect(!rows().labels.contains { $0.hasPrefix("Link to new note") })
    }

    @Test func escapeClosesTheListAndOpensNoListOfWords() throws {
        type("[[Kub")
        #expect(!rows().labels.isEmpty)
        let text = view.string
        view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(view.extras.linkBar == nil && view.extras.linkList == nil && view.string == text)
        // Outside a link Escape asks for completion; nothing opens and nothing changes.
        type("\nplain wor")
        let plain = view.string
        view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        view.complete(nil)
        #expect(view.extras.linkBar == nil && view.string == plain)
        // Return with no list is a new line.
        view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(view.string == plain + "\n")
    }

    @Test func theListClosesWhenTheCaretLeavesTheLink() throws {
        type("[[Kub")
        _ = rows()
        #expect(view.extras.linkBar != nil)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.followCompletion()
        #expect(view.extras.linkBar == nil && view.extras.linkList == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DAFTAR_COMPLETION_PICTURE"] != nil)) func picture() throws {
        let path = try #require(ProcessInfo.processInfo.environment["DAFTAR_COMPLETION_PICTURE"])
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            window.appearance = NSAppearance(named: appearance)
            view.closeCompletion()
            type("\nSee [[k")
            _ = rows()
            let list = try #require(view.extras.linkList)
            let back = NSView(frame: NSRect(x: 0, y: 0, width: list.frame.width + 40, height: list.frame.height + 40))
            back.appearance = NSAppearance(named: appearance)
            back.wantsLayer = true
            back.layer?.backgroundColor = NSPalette.background.cgColor
            list.removeFromSuperview()
            back.addSubview(list)
            list.setFrameOrigin(NSPoint(x: 20, y: 20))
            let bitmap = try #require(back.bitmapImageRepForCachingDisplay(in: back.bounds))
            back.cacheDisplay(in: back.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(path)-\(name).png"))
        }
    }

    @Test func copyBlockLinkGivesTheParagraphAnId() throws {
        view.setSelectedRange(NSRange(location: ("# Plan\n\nA fir" as NSString).length, length: 0))
        controller.copyBlockLink()
        let id = try #require(view.string.firstMatch(of: /A first step\. \^([a-z0-9]{6})\n/)?.1)
        #expect(VaultStore.linkPasteboard.string(forType: .string) == "[[Plan#^\(id)]]")
        // The cursor stays where it was, and a second time adds nothing.
        #expect(view.selectedRange().location == ("# Plan\n\nA fir" as NSString).length)
        controller.copyBlockLink()
        #expect(view.string.components(separatedBy: "^").count == 2)
        #expect(VaultStore.linkPasteboard.string(forType: .string) == "[[Plan#^\(id)]]")
        // On a heading, the heading's link.
        view.setSelectedRange(NSRange(location: 2, length: 0))
        controller.copyBlockLink()
        #expect(VaultStore.linkPasteboard.string(forType: .string) == "[[Plan#Plan]]")
    }

    @Test func copyBlockLinkInTheReaderWritesTheFile() async throws {
        store.copyBlockLink("Notes/Kubernetes.md", line: 7)
        let text = try String(contentsOf: root.appending(path: "Notes/Kubernetes.md"), encoding: .utf8)
        let id = try #require(text.firstMatch(of: /A pod runs containers\. \^([a-z0-9]{6})\n/)?.1)
        #expect(VaultStore.linkPasteboard.string(forType: .string) == "[[Kubernetes#^\(id)]]")
    }
}
