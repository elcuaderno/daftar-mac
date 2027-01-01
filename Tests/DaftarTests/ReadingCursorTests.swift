import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing
import WebKit

@testable import DaftarUI

/// The reader's cursor in a real web view, on a made-up note: a band on
/// the line being read in a long paragraph, the file line it tells the app,
/// and a scroll that brings the cursor to what is on screen.
@MainActor
@Suite(.serialized) struct ReadingCursorTests {
    let root: URL
    let store: VaultStore
    /// Each file line the reader told the app, in order.
    final class Lines { var all: [Int] = [] }
    let lines = Lines()

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-reading-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let words = (1...40).map { "word\($0)" }.joined(separator: " ")
        // Line 2 starts a paragraph of three file lines, each longer than the page is wide.
        let note = "# Long\n\n\(words) first\n\(words) second\n\(words) third\n\nShort one.\n\n"
            + (1...60).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        try note.write(to: root.appending(path: "Long.md"), atomically: true, encoding: .utf8)
        try "# Box\n\n> [!warning] A title\n>\n> The callout's body.\n\nAfter it.\n".write(to: root.appending(path: "Callout.md"), atomically: true, encoding: .utf8)
        let code = (1...4000).map { "let value\($0) = \($0) * 2" }.joined(separator: "\n")
        try "# Code\n\n```swift\n\(code)\n```\n".write(to: root.appending(path: "Code.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    func page(_ path: String = "Long.md", line: Int? = nil, width: CGFloat = 800) async throws -> (WKWebView, NSWindow) {
        var web: WKWebView?
        let lines = self.lines
        let reader = ReaderView(
            request: ReaderRequest(path: path, line: line), store: store, onOpen: { _, _, _ in }, onTag: { _ in },
            onCursor: { lines.all.append($0) }, onView: { web = $0 })
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: width, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: reader.environment(store))
        window.orderBack(nil)
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(150))
            // The page with its size: with every suite running at once the note can be drawn
            // before the web view has one, and a key then finds nothing on a screen of no height.
            if let web, try await web.evaluateJavaScript("!!document.querySelector('#reading-cursor') && window.innerHeight > 0") as? Bool == true {
                return (web, window)
            }
        }
        throw CancellationError()
    }

    func run(_ web: WKWebView, _ script: String) async throws -> String {
        "\(try await web.evaluateJavaScript(script) ?? "")"
    }

    func key(_ web: WKWebView, _ key: String) async throws {
        _ = try await run(web, "document.dispatchEvent(new KeyboardEvent('keydown', { key: '\(key)' })); 1")
        try await Task.sleep(for: .milliseconds(60))
    }

    /// Whether the band shows, and its top on the page.
    func band(_ web: WKWebView) async throws -> (on: Bool, top: Double) {
        let on = try await run(web, "document.querySelector('#reading-line').classList.contains('is-on')") == "1"
        let top = Double(try await run(web, "parseFloat(document.querySelector('#reading-line').style.top)")) ?? -1
        return (on, top)
    }

    @Test func aLongParagraphIsReadALineAtATime() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        // The heading, then the long paragraph's first line.
        try await key(web, "g")
        try await key(web, "j")
        let first = try await band(web)
        #expect(first.on)
        #expect(lines.all.last == 2)
        // A line down: the band moves down, still in the paragraph.
        try await key(web, "j")
        let second = try await band(web)
        #expect(second.on && second.top > first.top)
        #expect(lines.all.last == 2)
        // On down to the second file line of the paragraph.
        var guard_ = 0
        while lines.all.last == 2, guard_ < 10 {
            try await key(web, "j")
            guard_ += 1
        }
        #expect(lines.all.last == 3)
        // Past its last line: the short paragraph, one line, with no band.
        while lines.all.last ?? 0 < 6, guard_ < 30 {
            try await key(web, "j")
            guard_ += 1
        }
        #expect(lines.all.last == 6)
        #expect(try await band(web).on == false)
        // Back up: the long paragraph's last line, of the third file line.
        try await key(web, "k")
        #expect(lines.all.last == 4)
        #expect(try await band(web).on)
    }

    @Test func aScrollBringsTheCursorToTheScreen() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        try await key(web, "g")
        lines.all = []
        _ = try await run(web, "window.scrollTo(0, 1500); 1")
        // WebKit sends a scroll's event with the next frame it draws, and a busy CI machine draws none
        // of a window off screen for minutes. The event is sent here; the page's own timer then follows it.
        for _ in 0..<600 where lines.all.isEmpty {
            _ = try await run(web, "window.dispatchEvent(new Event('scroll')); 1")
            try await Task.sleep(for: .milliseconds(100))
        }
        // A paragraph far down: the editor opens there, not at the top.
        #expect((lines.all.last ?? 0) > 20)
        let top = Double(try await run(web, "parseFloat(document.querySelector('#reading-cursor').style.top) - window.scrollY")) ?? -1
        #expect(top >= 0 && top < 600)
    }

    /// A band that is off keeps the place it had, which in a longer note was far down:
    /// the page stays as long as the note, with no empty screens under its end.
    @Test func aBandLeftFarDownDoesNotMakeThePageLonger() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        // On the heading, of one line: the band is off.
        try await key(web, "g")
        #expect(try await band(web).on == false)
        let before = Double(try await run(web, "document.documentElement.scrollHeight")) ?? 0
        // As a paragraph of many lines far down a longer note left it.
        _ = try await run(web, "Object.assign(document.querySelector('#reading-line').style, { top: (document.documentElement.scrollHeight + 50000) + 'px', height: '24px', left: '40px', width: '600px' }); 1")
        try await Task.sleep(for: .milliseconds(300))
        let after = Double(try await run(web, "document.documentElement.scrollHeight")) ?? 0
        #expect(before > 600)
        #expect(after == before)
    }

    /// Back from the editor: the reader opens at the editor's line, not at the top.
    @Test func theReaderOpensAtTheEditorsLine() async throws {
        let (web, window) = try await page(line: 100)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(600))
        let y = Double(try await run(web, "window.scrollY")) ?? 0
        // Line 100 is far down a page of 60 paragraphs.
        #expect(y > 500)
        #expect(try await run(web, "document.querySelector('#reading-cursor').classList.contains('is-on')") == "1")
    }

    /// `appearance.text_width` is the widest line, 0 the whole window; a
    /// narrow pane has small margins, as the editor has.
    @Test func theTextWidthIsASettingAndANarrowPaneHasSmallMargins() async throws {
        let style = "[getComputedStyle(document.getElementById('note')).maxWidth, getComputedStyle(document.getElementById('note')).paddingLeft].join('|')"
        var (web, window) = try await page(width: 1400)
        #expect(try await run(web, style) == "\(16 * 35)px|40px")
        window.orderOut(nil)
        store.settings.textWidth = 60
        (web, window) = try await page(width: 1400)
        #expect(try await run(web, style) == "\(16 * 60)px|40px")
        window.orderOut(nil)
        store.settings.textWidth = 0
        (web, window) = try await page(width: 1400)
        #expect(try await run(web, style) == "none|40px")
        window.orderOut(nil)
        (web, window) = try await page(width: 600)
        #expect(try await run(web, style) == "none|16px")
        window.orderOut(nil)
    }

    /// In a callout the cursor is the callout's width, inside its edge, not
    /// a band across its border; outside one it is the note's width and more.
    @Test func theCursorStaysInsideACallout() async throws {
        let (web, window) = try await page("Callout.md")
        defer { window.orderOut(nil) }
        let edges = """
            (() => { const c = document.querySelector('#reading-cursor').getBoundingClientRect();
              const box = document.querySelector('.callout').getBoundingClientRect();
              return [c.left >= box.left, c.right <= box.right, c.width > box.width - 8].join(','); })()
            """
        try await key(web, "g")
        try await key(web, "j")
        #expect(lines.all.last == 2)
        #expect(try await run(web, edges) == "true,true,true")
        // The body, a part of its own.
        try await key(web, "j")
        #expect(lines.all.last == 4)
        #expect(try await run(web, edges) == "true,true,true")
        // After it, wider than the callout again.
        try await key(web, "j")
        #expect(lines.all.last == 6)
        #expect(try await run(web, edges) == "false,false,true")
    }

    @Test func noBandWhenTheSettingIsZero() async throws {
        store.settings.readingLine = 0
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        try await key(web, "g")
        try await key(web, "j")
        #expect(lines.all.last == 2)
        #expect(try await band(web).on == false)
        // A paragraph at a time.
        try await key(web, "j")
        #expect(lines.all.last == 6)
    }

    // The reading caret (`docs/specs/look.md` in daftar-linux, "Tests every app has (the reading caret)").

    /// The letter the caret is on, read from the page at the caret's place; "" with no caret.
    func letter(_ web: WKWebView) async throws -> String {
        try await run(web, """
            (() => { const c = document.querySelector('#reading-caret');
              if (!c || !c.classList.contains('is-on')) return '';
              const x = parseFloat(c.style.left) + 1 - window.scrollX, y = parseFloat(c.style.top) + parseFloat(c.style.height) / 2 - window.scrollY;
              const r = document.caretRangeFromPoint(x, y);
              return r && r.startContainer.data ? r.startContainer.data[r.startOffset] : ''; })()
            """)
    }

    /// The caret's left edge on the page.
    func caretLeft(_ web: WKWebView) async throws -> Double {
        Double(try await run(web, "parseFloat(document.querySelector('#reading-caret').style.left)")) ?? -1
    }

    @Test func theCaretGoesALetterAtATime() async throws {
        store.settings.readingCaret = true
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        try await key(web, "g")
        #expect(try await letter(web) == "L")
        try await key(web, "j")
        for _ in 0..<3 { try await key(web, "l") }
        #expect(try await letter(web) == "d")
        #expect(lines.all.last == 2)
        try await key(web, "h")
        #expect(try await letter(web) == "r")
    }

    @Test func theCaretGoesOnToTheNextBlock() async throws {
        store.settings.readingCaret = true
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        try await key(web, "g")
        var guard_ = 0
        while lines.all.last ?? 0 < 6, guard_ < 30 {
            try await key(web, "j")
            guard_ += 1
        }
        // The paragraph's last line, then its last letter.
        try await key(web, "k")
        try await key(web, "$")
        #expect(lines.all.last == 4)
        #expect(try await letter(web) == "d")
        try await key(web, "l")
        #expect(try await letter(web) == "S")
        #expect(lines.all.last == 6)
        try await key(web, "h")
        #expect(try await letter(web) == "d")
        #expect(lines.all.last == 4)
    }

    @Test func theCaretKeepsItsPlaceAcrossLines() async throws {
        store.settings.readingCaret = true
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        try await key(web, "g")
        try await key(web, "j")
        for _ in 0..<5 { try await key(web, "w") }
        #expect(try await letter(web) == "w")
        let left = try await caretLeft(web)
        try await key(web, "j")
        #expect(lines.all.last == 2)
        #expect(abs(try await caretLeft(web) - left) < 40)
        try await key(web, "k")
        #expect(try await caretLeft(web) == left)
        #expect(try await letter(web) == "w")
    }

    @Test func theCaretIsOffWithNoSetting() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        try await key(web, "g")
        try await key(web, "j")
        try await key(web, "l")
        #expect(try await letter(web) == "")
        #expect(lines.all.last == 2)
        try await key(web, "j")
        #expect(try await band(web).on)
    }

    @Test func aClickPutsTheCaretOnTheLetter() async throws {
        store.settings.readingCaret = true
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        let inside = try await run(web, """
            (() => { const p = [...document.querySelectorAll('#note p')].find((el) => el.textContent.includes('word7 '));
              const node = p.firstChild; const at = node.data.indexOf('word7 ');
              const range = document.createRange(); range.setStart(node, at); range.setEnd(node, at + 5);
              const box = range.getBoundingClientRect();
              p.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, button: 0, clientX: box.left + box.width / 2, clientY: box.top + box.height / 2 }));
              const c = document.querySelector('#reading-caret');
              const middle = parseFloat(c.style.left) + parseFloat(c.style.width) / 2 - window.scrollX;
              return c.classList.contains('is-on') && middle > box.left && middle < box.right; })()
            """)
        #expect(inside == "1")
        #expect(lines.all.last == 2)
    }

    @Test func theCaretMovesTheLineWithNoBand() async throws {
        store.settings.readingLine = 0
        store.settings.readingCaret = true
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        try await key(web, "g")
        try await key(web, "j")
        try await key(web, "j")
        // The paragraph's second line, not the short one under it.
        #expect(lines.all.last == 2)
        #expect(try await band(web).on == false)
        #expect(try await letter(web) == "w")
    }

    /// A key measures the lines beside the caret, not a code block of thousands of lines.
    @Test func theCaretInALongCodeBlockIsQuick() async throws {
        store.settings.readingCaret = true
        let (web, window) = try await page("Code.md")
        defer { window.orderOut(nil) }
        try await key(web, "g")
        try await key(web, "j")
        // Ten lines down, still on the first screen.
        for _ in 0..<10 { try await key(web, "j") }
        // The letters a key measures are counted, not timed: a CI machine is slow, and a count is the same on each.
        let measured = Double(try await run(web, """
            (() => { let count = 0;
              const own = Range.prototype.setStart;
              Range.prototype.setStart = function (...args) { count++; return own.apply(this, args); };
              const keys = ['l', 'l', 'w', 'h', '$', '0'];
              for (const key of keys) document.dispatchEvent(new KeyboardEvent('keydown', { key }));
              Range.prototype.setStart = own;
              return count / keys.length; })()
            """)) ?? 0
        // The whole block is some 65,000 for a key.
        #expect(measured > 0 && measured < 1000, "\(measured) letters measured for a key")
        #expect(try await letter(web) == "l")
        #expect(lines.all.last == 13)
    }
}
