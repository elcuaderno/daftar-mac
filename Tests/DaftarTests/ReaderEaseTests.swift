import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing
import WebKit

@testable import DaftarUI

/// What makes the reader easy to work with, in a real web view on a made-up
/// vault: a folded heading opens with a click on it, the chevron is inside a
/// narrow pane, find reaches what is folded, an embed says where it is from,
/// a web link says where it goes, and every link has a key.
@MainActor
@Suite(.serialized) struct ReaderEaseTests {
    let root: URL
    let store: VaultStore

    static let trip = """
        # Trip

        The plan of the week, with [[Hotel]] and a #travel tag.

        ## Flights [[Hotel]]

        We fly on Monday morning from Barcelona and come back on Friday night.

        ### Seats

        Two by the window, near the zeppelin.

        ## Hotel

        One room.

        > [!note]- Closed
        >
        > A marmalade jar.

        """

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-ease-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Self.trip.write(to: root.appending(path: "Trip.md"), atomically: true, encoding: .utf8)
        try "# Hotel\n\nOne room by the sea.\n\n## Address\n\nA street.\n".write(to: root.appending(path: "Hotel.md"), atomically: true, encoding: .utf8)
        try "[reader]\nfolded = true\n".write(to: root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
    }

    /// What the page asked the app to open.
    final class Opened {
        var all: [(path: String, anchor: String?, newTab: Bool)] = []
        var beside: [String] = []
    }

    func page(_ path: String = "Trip.md", width: CGFloat = 800, opened: Opened = Opened()) async throws -> (WKWebView, NSWindow) {
        if store.root == nil { store.openSynchronously(root) }
        var web: WKWebView?
        var reader = ReaderView(
            request: ReaderRequest(path: path), store: store, onOpen: { path, anchor, newTab in opened.all.append((path, anchor, newTab)) }, onTag: { _ in },
            onView: { web = $0 })
        reader.onOpenBeside = { path, _ in opened.beside.append(path) }
        let window = NSWindow(contentRect: CGRect(x: -4000, y: -4000, width: width, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: reader.environment(store))
        window.orderBack(nil)
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(150))
            if let web, try await web.evaluateJavaScript("!!document.querySelector('#note h1[data-heading]')") as? Bool == true { return (web, window) }
        }
        throw CancellationError()
    }

    func run(_ web: WKWebView, _ script: String) async throws -> String {
        "\(try await web.evaluateJavaScript(script) ?? "")"
    }

    /// Waits until [script] is true on the page, for two seconds at most.
    func wait(_ web: WKWebView, _ script: String) async throws -> Bool {
        for _ in 0..<20 {
            if try await web.evaluateJavaScript("Boolean(\(script))") as? Bool == true { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// The headings that are shut, by their text.
    static let shut = "[...document.querySelectorAll('#note > .is-folded')].map(h => h.dataset.heading).join('|')"

    /// A click as the pointer makes it, on the first node of [selector] that [pick] takes.
    static func click(_ selector: String, modifiers: String = "") -> String {
        "document.querySelector(\(quoted(selector))).dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true\(modifiers.isEmpty ? "" : ", " + modifiers) })); 1"
    }

    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'"
    }

    // MARK: - A folded heading opens with a click on it

    @Test func aClickOnAFoldedHeadingOpensItAndIsKept() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        #expect(try await run(web, Self.shut) == "Trip|Flights [[Hotel]]|Seats|Hotel")
        // The heading's own text, not its chevron.
        _ = try await run(web, Self.click("#note > h1[data-heading]"))
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats|Hotel")
        // What it says it holds opens it too.
        _ = try await run(web, Self.click("#note > h2[data-heading='Hotel'] > .fold-hint"))
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats")
        for _ in 0..<20 where store.places.keptFolds("Trip.md")?.count != 2 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(store.places.keptFolds("Trip.md").map(Set.init) == ["2:Flights [[Hotel]]", "3:Seats"])
        // An open heading is plain text: a click on it shuts nothing.
        _ = try await run(web, Self.click("#note > h1[data-heading]"))
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats")
    }

    @Test func aLinkInAFoldedHeadingStillOpensItsNoteAndASelectionOpensNothing() async throws {
        let opened = Opened()
        let (web, window) = try await page(opened: opened)
        defer { window.orderOut(nil) }
        _ = try await run(web, Self.click("#note > h1[data-heading]"))
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats|Hotel")
        // The link in the folded heading is followed, and the heading stays shut.
        _ = try await run(web, Self.click("#note > h2[data-heading] a.internal-link"))
        for _ in 0..<20 where opened.all.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(opened.all.map(\.path) == ["Hotel.md"])
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats|Hotel")
        // A click that ends a selection of the heading's text selects, no more.
        _ = try await run(
            web,
            """
            (() => {
              const heading = document.querySelector("#note > h2[data-heading='Hotel']");
              const text = [...heading.childNodes].find((node) => node.nodeType === Node.TEXT_NODE);
              const range = document.createRange();
              range.setStart(text, 0);
              range.setEnd(text, 3);
              getSelection().removeAllRanges();
              getSelection().addRange(range);
              heading.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
              return 1;
            })()
            """)
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats|Hotel")
    }

    @Test func theChevronIsInsideANarrowPane() async throws {
        let (web, window) = try await page(width: 600)
        defer { window.orderOut(nil) }
        #expect(try await run(web, "String(window.innerWidth < 720)") == "true")
        let left = Double(try await run(web, "document.querySelector('#note > h1[data-heading] > .fold-toggle').getBoundingClientRect().left")) ?? -1
        let width = Double(try await run(web, "document.querySelector('#note > h1[data-heading] > .fold-toggle').getBoundingClientRect().width")) ?? 0
        #expect(left >= 0)
        #expect(width >= 16)
        // It does not cover the heading's first letter.
        let right = Double(try await run(web, "document.querySelector('#note > h1[data-heading] > .fold-toggle').getBoundingClientRect().right")) ?? 99
        let text = Double(try await run(web, "document.querySelector('#note').getBoundingClientRect().left + parseFloat(getComputedStyle(document.querySelector('#note')).paddingLeft)")) ?? 0
        #expect(right <= text + 0.5, "the chevron ends at \(right), the text starts at \(text), left \(left) width \(width)")
    }
}
