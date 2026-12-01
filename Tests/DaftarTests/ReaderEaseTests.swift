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

        The plan of the week, with [[Hotel]], a #travel tag and [the portal](https://example.org/a%20b?x=1).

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
        try "".write(to: root.appending(path: "Blank.md"), atomically: true, encoding: .utf8)
        try "# Embeds\n\n![[Hotel#Address]]\n\n![[Hotel#Gone]]\n\n![[Blank]]\n\n![[Hotel#^nope]]\n".write(
            to: root.appending(path: "Embeds.md"), atomically: true, encoding: .utf8)
        let long = "adb shell am start -a android.intent.action.VIEW -d \"https://www.google.com/maps/timeline\" com.google.android.apps.maps --and --more --flags"
        try "Run it:\n\n```bash\n\(long)\n```\n\n```bash\nls\n```\n\n```text\n\(long) \(long)\n```\n\n```\nplain\n```\n\n```go\nx := 1\n```\n".write(
            to: root.appending(path: "Code.md"), atomically: true, encoding: .utf8)
        try "See [[Hotel]], [[Blank]] and [the portal](https://example.org/x), with #travel.\n\nAlone: [[Hotel#Address]].\n\n## Under\n\nHidden [[Hotel]].\n".write(
            to: root.appending(path: "Links.md"), atomically: true, encoding: .utf8)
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
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: width, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: reader.environment(store))
        window.orderBack(nil)
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(150))
            if let web, try await web.evaluateJavaScript("!!document.querySelector('#note h1')") as? Bool == true { return (web, window) }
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

    // MARK: - Find reaches what is folded

    /// Types [text] into the find bar, as the keyboard does.
    static func type(_ text: String) -> String {
        "(() => { const input = document.querySelector('.find-bar input'); input.value = \(quoted(text)); input.dispatchEvent(new Event('input', { bubbles: true })); return 1; })()"
    }

    static let count = "document.querySelector('.find-count').textContent"

    @Test func findOpensTheFoldedSectionOfItsMatchAndKeepsThePersonsFolds() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        _ = try await run(web, "daftar.findCommand('open'); 1")
        // The note is searched at a pause in the typing, not at the letter:
        // read in the same turn as the typing, since a loaded machine can take
        // longer than the pause between two calls.
        #expect(try await run(web, Self.type("zeppelin").replacingOccurrences(of: "return 1;", with: "return \(Self.count);")).isEmpty)
        #expect(try await wait(web, "\(Self.count) === '1 of 1'"))
        // Every section over the match is open, and the match is on screen.
        #expect(try await run(web, Self.shut) == "Hotel")
        let seen = """
            (() => {
              const block = [...document.querySelectorAll('#note > p')].find((p) => p.textContent.includes('zeppelin'));
              const box = block.getBoundingClientRect();
              return !block.classList.contains('folded-away') && box.height > 0 && box.top >= 0 && box.bottom <= innerHeight;
            })()
            """
        #expect(try await wait(web, seen))
        // Another search: what the last one opened is shut again, and a closed callout is opened and counted.
        _ = try await run(web, Self.type("marmalade"))
        #expect(try await wait(web, "document.querySelector('#note details').open"))
        #expect(try await run(web, Self.count) == "1 of 1")
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats")
        #expect(try await run(web, "String(document.querySelector('#note details').open)") == "true")
        // A search with no match: the note is folded as it was.
        _ = try await run(web, Self.type("nothing of the kind"))
        #expect(try await wait(web, "\(Self.count) === 'No match'"))
        #expect(try await run(web, Self.shut) == "Trip|Flights [[Hotel]]|Seats|Hotel")
        #expect(try await run(web, "String(document.querySelector('#note details').open)") == "false")
        // The find told the app of no fold: the note still opens folded, as the person left it.
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.places.keptFolds("Trip.md") == nil)
    }

    @Test func returnDoesNotWaitAndEscapeLeavesThePlaceFoundOpen() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        _ = try await run(web, "daftar.findCommand('open'); 1")
        _ = try await run(web, Self.type("room"))
        let key = { (name: String) in
            "document.querySelector('.find-bar input').dispatchEvent(new KeyboardEvent('keydown', { key: '\(name)', bubbles: true, cancelable: true })); 1"
        }
        // Return searches at once.
        _ = try await run(web, key("Enter"))
        #expect(try await run(web, Self.count) == "1 of 1")
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats")
        // Escape closes the bar, and the place that was found stays to be read.
        _ = try await run(web, key("Escape"))
        #expect(try await run(web, "String(document.querySelector('.find-bar').classList.contains('is-open'))") == "false")
        #expect(try await run(web, Self.shut) == "Flights [[Hotel]]|Seats")
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.places.keptFolds("Trip.md") == nil)
    }

    @Test func aFoldThePersonSetDuringAFindIsNotShutAgain() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        _ = try await run(web, "daftar.findCommand('open'); 1")
        _ = try await run(web, Self.type("zeppelin"))
        #expect(try await wait(web, "\(Self.count) === '1 of 1'"))
        // The person shuts and opens "Flights" by its chevron: it is theirs now.
        let chevron = "document.querySelector('#note > h2[data-heading] > .fold-toggle').click(); 1"
        _ = try await run(web, chevron)
        _ = try await run(web, chevron)
        _ = try await run(web, Self.type("nothing of the kind"))
        #expect(try await wait(web, "\(Self.count) === 'No match'"))
        #expect(try await run(web, Self.shut) == "Trip|Seats|Hotel")
    }

    @Test func aFoldThePersonSetsDuringAFindKeepsTheSectionsTheFindOpenedShut() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        _ = try await run(web, "daftar.findCommand('open'); 1")
        _ = try await run(web, Self.type("zeppelin"))
        #expect(try await wait(web, "\(Self.count) === '1 of 1'"))
        #expect(try await run(web, Self.shut) == "Hotel")
        // The person opens "Hotel": the app is told of that, and the sections
        // the find opened only to show its match are still the person's shut ones.
        _ = try await run(web, "document.querySelector('#note > h2[data-heading=\"Hotel\"] > .fold-toggle').click(); 1")
        for _ in 0..<20 where store.places.keptFolds("Trip.md") == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(store.places.keptFolds("Trip.md").map(Set.init) == ["1:Trip", "2:Flights [[Hotel]]", "3:Seats"])
    }

    @Test func whatAFindOpenedIsNeverShutInTheNextNote() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        _ = try await run(web, "daftar.findCommand('open'); 1")
        _ = try await run(web, Self.type("zeppelin"))
        #expect(try await wait(web, "\(Self.count) === '1 of 1'"))
        // Another note with a "Trip" heading is drawn, open, with the bar still open.
        _ = try await run(web, "daftar.show({ path: 'Other.md', text: '# Trip\\n\\nNothing here.\\n\\n## Hotel\\n\\nA bed.\\n', folds: [], folded: false }); 1")
        #expect(try await wait(web, "\(Self.count) === 'No match' && document.querySelector('#note h1')?.dataset.heading === 'Trip'"))
        #expect(try await run(web, Self.shut) == "")
    }

    // MARK: - An embed says where it is from

    @Test func anEmbedNamesItsNoteOpensItAndIsNeverAnEmptyBox() async throws {
        let opened = Opened()
        let (web, window) = try await page("Embeds.md", opened: opened)
        defer { window.orderOut(nil) }
        #expect(try await wait(web, "document.querySelectorAll('#note .embed:not(.is-loading)').length === 4"))
        let bodies = "[...document.querySelectorAll('#note .embed > .embed-body')].map((body) => body.textContent.trim()).join('|')"
        #expect(try await run(web, bodies) == "A street.|No section “Gone” in this note.|The note is empty.|No block “^nope” in this note.")
        #expect(try await run(web, "[...document.querySelectorAll('#note .embed > .embed-title')].map((title) => title.textContent).join('|')")
            == "Hotel › Address|Hotel › Gone|Blank|Hotel › nope")
        // The title is a link: a click opens the note at the heading, and ⌘ and ⌥ are the link's.
        _ = try await run(web, Self.click("#note .embed > .embed-title"))
        _ = try await run(web, Self.click("#note .embed > .embed-title", modifiers: "metaKey: true"))
        _ = try await run(web, Self.click("#note .embed > .embed-title", modifiers: "altKey: true"))
        for _ in 0..<20 where opened.all.count < 2 || opened.beside.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(opened.all.map(\.path) == ["Hotel.md", "Hotel.md"])
        #expect(opened.all.map(\.anchor) == ["Address", "Address"])
        #expect(opened.all.map(\.newTab) == [false, true])
        #expect(opened.beside == ["Hotel.md"])
    }

    // MARK: - A web link says where it goes

    /// The pointer comes to rest on the first node of [selector].
    static func rest(on selector: String) -> String {
        "document.querySelector(\(quoted(selector))).dispatchEvent(new MouseEvent('mouseover', { bubbles: true })); 1"
    }

    @Test func aWebLinkSaysWhereItGoesBeforeItIsClicked() async throws {
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        let link = "#note a[href^='https://example.org']"
        _ = try await run(web, Self.rest(on: link))
        // Not at once: the pointer rests first.
        #expect(try await run(web, "String(document.querySelector('.preview.is-open') === null)") == "true")
        #expect(try await wait(web, "document.querySelector('.preview.is-open[data-kind=link]')"))
        #expect(try await run(web, "document.querySelector('.preview .preview-title').textContent") == "example.org")
        #expect(try await run(web, "document.querySelector('.preview .preview-url').textContent") == "https://example.org/a b?x=1")
        // A click in the card's body follows nothing, and the card takes no Tab stop.
        #expect(try await run(web, "String(document.querySelectorAll('.preview a[href], .preview button').length)") == "0")
        // A key closes it, as it closes a note's card.
        _ = try await run(web, "document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift', bubbles: true })); 1")
        #expect(try await run(web, "String(document.querySelector('.preview.is-open') === null)") == "true")
        // A tag and a link to a note have no such card.
        _ = try await run(web, Self.rest(on: "#note a.tag"))
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await run(web, "String(document.querySelector('.preview.is-open') === null)") == "true")
    }

    @Test func theSettingThatTurnsLinkCardsOffTurnsThisOneOff() async throws {
        store.openSynchronously(root)
        store.settings.linkPreview = false
        let (web, window) = try await page()
        defer { window.orderOut(nil) }
        _ = try await run(web, Self.rest(on: "#note a[href^='https://example.org']"))
        try await Task.sleep(for: .milliseconds(600))
        #expect(try await run(web, "String(document.querySelector('.preview.is-open') === null)") == "true")
    }

    // MARK: - Code blocks have no header row

    @Test func aCodeBlocksLanguageAndButtonsAreInItsCornerAndLongLinesCanWrap() async throws {
        let (web, window) = try await page("Code.md")
        defer { window.orderOut(nil) }
        #expect(try await wait(web, "document.querySelectorAll('#note .code-block').length === 5"))
        // The language where it says something: not for plain text, not for a block with none.
        #expect(try await run(web, "[...document.querySelectorAll('#note .code-block')].map((block) => block.querySelector('.code-lang')?.textContent ?? '-').join('|')") == "bash|bash|-|-|go")
        // Plain text wraps from the start; code scrolls.
        let wrapped = "[...document.querySelectorAll('#note .code-block')].map((block) => (block.classList.contains('is-wrapped') ? 'wrap' : 'scroll') + ':' + block.querySelector('.code-wrap').getAttribute('aria-pressed')).join('|')"
        #expect(try await run(web, wrapped) == "scroll:false|scroll:false|wrap:true|wrap:true|scroll:false")
        // The corner is over the block, not a row above the code: a one-line block is one line and its padding high.
        let heights = """
            (() => {
              const block = document.querySelectorAll('#note .code-block')[1];
              const pre = block.querySelector('pre');
              const style = getComputedStyle(pre);
              return String(Math.abs(block.offsetHeight - pre.offsetHeight) < 1 && pre.offsetHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom) < 1.5 * parseFloat(style.lineHeight));
            })()
            """
        #expect(try await run(web, heights) == "true")
        // A long line that scrolls ends before the corner when it is scrolled to its end.
        let clear = """
            (() => {
              const block = document.querySelector('#note .code-block');
              const pre = block.querySelector('pre');
              if (pre.scrollWidth <= pre.clientWidth) return 'does not scroll';
              pre.scrollLeft = pre.scrollWidth;
              const range = document.createRange();
              range.selectNodeContents(pre.querySelector('code'));
              const end = Math.max(...[...range.getClientRects()].map((box) => box.right));
              const corner = block.querySelector('.code-head').getBoundingClientRect().left;
              return end <= corner + 1 ? 'true' : `the line ends at ${end}, the corner starts at ${corner}`;
            })()
            """
        let ends = try await run(web, clear)
        #expect(ends == "true")
        // The plain text block wraps: nothing to scroll, and more than one line.
        #expect(try await run(web, "(() => { const pre = document.querySelectorAll('#note .code-block')[2].querySelector('pre'); return String(pre.scrollWidth <= pre.clientWidth + 1 && pre.offsetHeight > 3 * parseFloat(getComputedStyle(pre).lineHeight)); })()") == "true")
        // Wrap on one bash block is for every bash block, and no other language.
        _ = try await run(web, "document.querySelector('#note .code-block .code-wrap').click(); 1")
        #expect(try await run(web, wrapped) == "wrap:true|wrap:true|wrap:true|wrap:true|scroll:false")
        #expect(try await run(web, "(() => { const pre = document.querySelector('#note .code-block pre'); return String(pre.scrollWidth <= pre.clientWidth + 1); })()") == "true")
        // The choice holds for the page: the note drawn again keeps it.
        _ = try await run(web, "document.querySelectorAll('#note .code-block')[1].querySelector('.code-wrap').click(); 1")
        #expect(try await run(web, wrapped) == "scroll:false|scroll:false|wrap:true|wrap:true|scroll:false")
        // Away from the pointer the buttons show nothing, yet they are still
        // Tab stops: `display: none` took them from the keyboard and VoiceOver.
        // (The test's window is not key, so `:focus-within`, which brings them
        // out, never matches here.)
        let focusable = """
            (() => {
              const button = document.querySelectorAll('#note .code-block')[4].querySelector('.code-copy');
              const before = button.getBoundingClientRect().width;
              button.focus();
              return String(document.activeElement === button && before <= 1 && getComputedStyle(button).display !== 'none');
            })()
            """
        #expect(try await run(web, focusable) == "true")
    }

    // MARK: - Every link has a key

    static func key(_ name: String) -> String {
        "document.body.dispatchEvent(new KeyboardEvent('keydown', { key: '\(name)', bubbles: true, cancelable: true })); 1"
    }

    /// The hints on the page, by their letters; "-" when no link is hinted.
    static let hinted = "document.getElementById('link-hints') ? [...document.querySelectorAll('#link-hints .link-hint:not([hidden])')].map((chip) => chip.textContent).join('|') : '-'"

    @Test func everyLinkOnScreenHasLettersThatFollowIt() async throws {
        let opened = Opened()
        let (web, window) = try await page("Links.md", opened: opened)
        defer { window.orderOut(nil) }
        #expect(try await wait(web, "document.querySelectorAll('#note a.internal-link').length === 4"))
        #expect(try await run(web, Self.hinted) == "-")
        // f: a letter on each link that can be seen, in the page's order. The link under the folded heading has none.
        _ = try await run(web, Self.key("f"))
        #expect(try await run(web, Self.hinted) == "a|s|d|f|g")
        // A hint is on its link, and is not read: the links themselves are.
        let placed = """
            (() => {
              const chips = [...document.querySelectorAll('#link-hints .link-hint')];
              const links = [...document.querySelectorAll('#note a')].filter((link) => !link.closest('.folded-away'));
              return String(chips.every((chip, index) => {
                const at = chip.getBoundingClientRect(), link = links[index].getClientRects()[0];
                return chip.getAttribute('aria-hidden') === 'true' && Math.abs(at.left - link.left) <= 10 && Math.abs(at.top - link.top) <= 10;
              }));
            })()
            """
        #expect(try await run(web, placed) == "true")
        // The second link's letter follows it, as a click would, and the hints go.
        _ = try await run(web, Self.key("s"))
        for _ in 0..<20 where opened.all.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(opened.all.map(\.path) == ["Blank.md"])
        #expect(opened.all.last?.newTab == false)
        #expect(try await run(web, Self.hinted) == "-")
        // F: the same, in a new tab.
        _ = try await run(web, Self.key("F"))
        #expect(try await run(web, "String(document.getElementById('link-hints').classList.contains('is-new-tab'))") == "true")
        _ = try await run(web, Self.key("g"))
        for _ in 0..<20 where opened.all.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(opened.all.last?.path == "Hotel.md")
        #expect(opened.all.last?.anchor == "Address")
        #expect(opened.all.last?.newTab == true)
        // Go › Link Hints and the palette start the same mode through the page's API.
        _ = try await run(web, "daftar.linkHints(true); 1")
        #expect(try await run(web, Self.hinted) == "a|s|d|f|g")
        #expect(try await run(web, "String(document.getElementById('link-hints').classList.contains('is-new-tab'))") == "true")
        _ = try await run(web, Self.key("Escape"))
        // Escape, a key that is no hint's letter, and a scroll each end the mode, and follow nothing.
        for end in [Self.key("Escape"), Self.key("j"), Self.key("x"), Self.key("ArrowDown"), "window.dispatchEvent(new Event('scroll')); 1"] {
            _ = try await run(web, Self.key("f"))
            #expect(try await run(web, Self.hinted) == "a|s|d|f|g")
            _ = try await run(web, end)
            #expect(try await run(web, Self.hinted) == "-")
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(opened.all.count == 2)
    }

    @Test func returnOnABlockOfSeveralLinksAsksWhichAndOnOneLinkFollowsIt() async throws {
        let opened = Opened()
        let (web, window) = try await page("Links.md", opened: opened)
        defer { window.orderOut(nil) }
        #expect(try await wait(web, "document.querySelectorAll('#note a.internal-link').length === 4"))
        let put = { (index: Int) in
            "document.querySelectorAll('#note > p')[\(index)].dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true, button: 0 })); 1"
        }
        // The first paragraph has four links: Return hints these four and no other.
        _ = try await run(web, put(0))
        _ = try await run(web, Self.key("Enter"))
        #expect(try await run(web, Self.hinted) == "a|s|d|f")
        #expect(opened.all.isEmpty)
        _ = try await run(web, Self.key("a"))
        for _ in 0..<20 where opened.all.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(opened.all.map(\.path) == ["Hotel.md"])
        // The second has one: Return follows it at once, as before.
        _ = try await run(web, put(1))
        _ = try await run(web, Self.key("Enter"))
        for _ in 0..<20 where opened.all.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try await run(web, Self.hinted) == "-")
        #expect(opened.all.last?.anchor == "Address")
    }
}
