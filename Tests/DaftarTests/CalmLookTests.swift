import AppKit
import DaftarCore
import SwiftUI
import Testing
import WebKit

@testable import DaftarUI

/// Where `CalmLookTests.picture` writes a note in the reader and in the
/// editor, when asked: `DAFTAR_LOOK_PICTURE=/tmp/look swift test --filter CalmLookTests/picture`
/// writes `/tmp/look-reader-light.png` and the like, with no window on screen.
private let lookPicture = ProcessInfo.processInfo.environment["DAFTAR_LOOK_PICTURE"]

/// The headings' colours and typeface, and Persian's, in the editor and in
/// the reader: one colour leads the eye, Literata draws a note's headings
/// until a font is chosen, and both faces are the app's own files.
@MainActor
@Suite(.serialized) struct CalmLookTests {
    static let note = """
        # The garden in March

        Some text with **bold**, _italic_, `code`, a [[Link]], ==a mark== and #garden in it.

        ## Before the first warm week, sow what stands the cold

        The beds by the wall take the peas and the broad beans, 24 to a row.

        ### Seeds with _late_ frost and `code`

        #### Fourth level 0123456789

        ##### Fifth level

        ###### Sixth level

        ## باغ در ماه اسفند و می‌خواهیم بکاریم ۱۴۰۵

        ### فهرست بذرها برای 2027

        هوا هنوز سرد است، اما می‌توان نخود و باقلا کاشت. هر ردیف ۲۴ دانه، یا 24 دانه.
        """

    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-calm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Self.note.write(to: root.appending(path: "Garden.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    private func editor(width: CGFloat = 900, height: CGFloat = 900) -> (NoteTextView, NSScrollView, NSWindow, EditorController) {
        let controller = EditorController(store: store)
        let scroll = NoteTextView.scrollableNoteView()
        let view = scroll.documentView as! NoteTextView
        view.controller = controller
        controller.view = view
        let window = TestWindow(contentRect: NSRect(x: -30000, y: -30000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = scroll
        controller.load("Garden.md")
        view.layoutSubtreeIfNeeded()
        return (view, scroll, window, controller)
    }

    /// The file a font's glyphs for [text] are read from.
    private func file(_ font: NSFont, _ text: String) -> String {
        let used = CTFontCreateForString(font, text as CFString, CFRange(location: 0, length: text.utf16.count))
        return (CTFontCopyAttribute(used, kCTFontURLAttribute) as? URL)?.path ?? ""
    }

    @Test func aHeadingIsInTheShippedLiterataAtTheReadersWeights() {
        for level in 1...6 {
            let font = Fonts.heading(size: 26, level: level, name: "SF Pro")
            #expect(font.familyName == "Literata" && font.pointSize == 26)
            #expect(file(font, "Garden 24").hasSuffix("Reader/fonts/literata/Literata.ttf"))
            let axes = CTFontCopyVariation(font) as? [Int: Double] ?? [:]
            #expect(axes[0x7767_6874] == (level > 4 ? 600 : 650), "wght, \(axes)")
            #expect(axes[0x6F70_737A] == 26, "opsz, \(axes)")
        }
    }

    @Test func persianIsInTheShippedVazirmatnAndLatinNeverIs() {
        let fonts = [Fonts.heading(size: 20, level: 2, name: "SF Pro"), Fonts.text(size: 16, name: "SF Pro"), Fonts.text(size: 16, name: "New York"), Fonts.code(size: 14)]
        for font in fonts {
            #expect(file(font, "باغ").hasSuffix("Reader/fonts/vazirmatn/Vazirmatn.ttf"), "\(font.fontName)")
            #expect(file(font, "۱۴۰۵").hasSuffix("Reader/fonts/vazirmatn/Vazirmatn.ttf"), "\(font.fontName)")
            for latin in ["Garden", "0123456789", "é ñ ç"] { #expect(!file(font, latin).contains("Vazirmatn"), "\(font.fontName): \(latin)") }
        }
    }

    /// The file's first style is its thinnest: Persian has the weight of the words beside it.
    @Test func persianHasTheWeightOfTheTextAroundIt() {
        let weight = { (font: NSFont) -> Double? in
            (CTFontCopyVariation(CTFontCreateForString(font, "باغ" as CFString, CFRange(location: 0, length: 3))) as? [Int: Double])?[0x7767_6874]
        }
        // An axis at the face's own value, 400, may be left unsaid.
        #expect((weight(Fonts.text(size: 16, name: "SF Pro")) ?? 400) == 400)
        #expect(weight(Fonts.text(size: 16, weight: .semibold, name: "SF Pro")) == 600)
        #expect(weight(Fonts.heading(size: 26, level: 1, name: "SF Pro")) == 650)
        #expect((weight(Fonts.code(size: 14)) ?? 400) == 400)
    }

    @Test func aWordInAHeadingKeepsTheHeadingsFace() {
        let (view, _, _, _) = editor()
        let at = (view.string as NSString).range(of: "late").location
        let font = view.textStorage?.attribute(.font, at: at, effectiveRange: nil) as? NSFont
        #expect(font == Fonts.heading(size: CGFloat(store.settings.textSize) * 1.12, level: 3, italic: true))
    }

    @Test func aChosenFontDrawsTheHeadingsToo() {
        #expect(Fonts.heading(size: 26, level: 1, name: "Georgia").familyName == "Georgia")
        #expect(Fonts.heading(size: 26, level: 1, name: "New York") == Fonts.text(size: 26, weight: .semibold, name: "New York"))
        #expect(Fonts.css(name: "Georgia").heading == Fonts.css(name: "Georgia").text)
        // The settings file is written with "SF Pro": nobody chose it.
        for name in ["SF Pro", "system", ""] { #expect(Fonts.css(name: name).heading == nil && !Fonts.isChosen(name)) }
        #expect(ReaderView.appearance(store.settings)["fontHeading"] == nil)
        store.settings.font = "Georgia"
        #expect((ReaderView.appearance(store.settings)["fontHeading"] as? String)?.hasPrefix("\"Georgia\"") == true)
    }

    @Test func onlyTheFirstLevelHasAColourInTheEditor() {
        let (view, _, _, _) = editor()
        #expect((1...6).map { NSPalette.heading($0) } == [NSPalette.heading1, NSPalette.text, NSPalette.text, NSPalette.text, NSPalette.text, NSPalette.muted])
        let text = view.string as NSString
        for (words, colour) in [("garden in March", NSPalette.heading1), ("Before the first", NSPalette.text), ("Fourth level", NSPalette.text), ("Sixth level", NSPalette.muted)] {
            let at = text.range(of: words).location
            #expect(view.textStorage?.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor == colour, "\(words)")
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                #expect(ContrastTests.ratio(NSPalette.muted, on: NSPalette.background) >= 4.5)
            }
        }
    }

    /// Literata's letters have more room over and under them than SF Pro's:
    /// a heading's line is as high as it was in the text's font all the same.
    @Test func aHeadingsLineIsAsHighAsInTheTextsFont() {
        func height(_ font: NSFont, _ multiple: CGFloat, _ words: String) -> CGFloat {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = multiple
            let view = NSTextView(usingTextLayoutManager: true)
            view.frame = CGRect(x: 0, y: 0, width: 2000, height: 400)
            view.textStorage?.setAttributedString(NSAttributedString(string: words, attributes: [.font: font, .paragraphStyle: paragraph]))
            let manager = view.textLayoutManager!
            manager.ensureLayout(for: manager.documentRange)
            return manager.usageBoundsForTextContainer.height
        }
        for words in ["The garden", "باغ در اسفند"] {
            for size in [14, 18, 25.6] as [CGFloat] {
                let font = Fonts.heading(size: size, level: 1, name: "SF Pro")
                let multiple = Fonts.headingLines(font, multiple: 1.65, name: "SF Pro")
                let was = height(Fonts.text(size: size, weight: .semibold, name: "SF Pro"), 1.65, words)
                #expect(abs(height(font, multiple, words) - was) <= 0.5, "\(words) at \(size): \(height(font, multiple, words)), it was \(was)")
            }
        }
    }

    @Test func theReaderDrawsHeadingsInItsOwnFaces() async throws {
        let (web, window) = try await reader()
        defer { window.orderOut(nil) }
        func ask(_ script: String) async throws -> String { "\(try await web.evaluateJavaScript(script) ?? "")" }
        // The page asks for its faces itself, and waits for them 0.3 s at most: a busy machine may take longer.
        let loaded = "[...document.fonts].filter((f) => f.status === 'loaded' && !f.family.includes('KaTeX')).map((f) => f.family.replaceAll('\"', '') + ' ' + f.style).sort().join()"
        var faces = try await ask(loaded)
        for _ in 0..<100 where !faces.contains("Literata normal,Persian Fallback normal") {
            try await Task.sleep(for: .milliseconds(100))
            faces = try await ask(loaded)
        }
        #expect(faces.contains("Literata normal,Persian Fallback normal"))
        let style = { (selector: String, property: String) in "getComputedStyle(document.querySelector('\(selector)')).\(property)" }
        #expect(try await ask(style("#note h2", "fontFamily")).hasPrefix("Literata"))
        #expect(try await ask(style("#note h1.inline-title", "fontFamily")).hasPrefix("Literata"))
        #expect(try await ask(style("#note p", "fontFamily")).hasPrefix("-apple-system"))
        for level in ["h2", "h3", "h4", "h5"] { #expect(try await ask("\(style("#note " + level, "color")) === \(style("body", "color"))") == "1", "\(level)") }
        #expect(try await ask("\(style("#note h1", "color")) !== \(style("body", "color"))") == "1")
        // One line of a heading is 1.3 times its letters, whatever the face.
        #expect(try await ask("(() => { const h = document.querySelector('#note h4'); return Math.abs(h.getBoundingClientRect().height - 1.3 * parseFloat(getComputedStyle(h).fontSize)) < 1; })()") == "1")
        // A chosen font takes their place, and leaves again.
        _ = try await web.callAsyncJavaScript("await daftar.show({ path: 'Garden.md', title: 'Garden', text: '## Two', links: {}, properties: [], fontText: 'Georgia', fontHeading: 'Georgia' })", contentWorld: .page)
        #expect(try await ask(style("#note h2", "fontFamily")) == "Georgia")
        _ = try await web.callAsyncJavaScript("await daftar.show({ path: 'Garden.md', title: 'Garden', text: '## Two', links: {}, properties: [], fontText: '-apple-system' })", contentWorld: .page)
        #expect(try await ask(style("#note h2", "fontFamily")).hasPrefix("Literata"))
    }

    private func reader(dark: Bool = false, size: CGSize = CGSize(width: 900, height: 1000)) async throws -> (WKWebView, NSWindow) {
        var web: WKWebView?
        let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: ReaderView(
            request: ReaderRequest(path: "Garden.md"), store: store, revision: store.revision, onOpen: { _, _, _ in }, onTag: { _ in }, onView: { web = $0 }).environment(store))
        window.orderBack(nil)
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(100))
            if let web, try await web.evaluateJavaScript("!!document.querySelector('#note h6') && window.innerHeight > 0") as? Bool == true { return (web, window) }
        }
        window.orderOut(nil)
        throw CancellationError()
    }

    @Test(.enabled(if: lookPicture != nil)) func picture() async throws {
        let base = lookPicture ?? ""
        for dark in [false, true] {
            let name = dark ? "dark" : "light"
            let (web, window) = try await reader(dark: dark)
            let image = try await web.takeSnapshot(configuration: nil)
            try #require(NSBitmapImageRep(data: image.tiffRepresentation!)?.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(base)-reader-\(name).png"))
            window.orderOut(nil)
            let (view, scroll, editorWindow, controller) = editor()
            editorWindow.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            _ = (view, controller)
            let bitmap = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
            scroll.cacheDisplay(in: scroll.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(base)-editor-\(name).png"))
        }
    }
}
