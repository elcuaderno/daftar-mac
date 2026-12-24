import AppKit
import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// A code block in the editor has the reader's colours (`web/src/code.js`),
/// and italic has a colour, which is all that shows it in Persian.
@MainActor
@Suite(.serialized) struct EditorCodeTests {
    let root: URL
    let store: VaultStore
    let controller: EditorController
    let view: NoteTextView

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-code-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        controller = EditorController(store: store)
        let scroll = NoteTextView.scrollableNoteView()
        view = scroll.documentView as! NoteTextView
        view.controller = controller
        controller.view = view
    }

    func open(_ note: String) throws {
        try note.write(to: root.appending(path: "Note.md"), atomically: true, encoding: .utf8)
        controller.load("Note.md")
    }

    /// The colour of the first letter of [word].
    func colour(_ word: String) -> NSColor? {
        let at = (view.string as NSString).range(of: word)
        guard at.location != NSNotFound else { return nil }
        return view.textStorage?.attribute(.foregroundColor, at: at.location, effectiveRange: nil) as? NSColor
    }

    func type(_ letters: String, before word: String) {
        view.insertText(letters, replacementRange: NSRange(location: (view.string as NSString).range(of: word).location, length: 0))
    }

    @Test func aBlockHasTheReadersColours() throws {
        try open("Text\n\n```yaml\n# why\nimage: nginx\nreplicas: 3\n```\n\n```bash\nsudo mytool --all\n```\n\nimage after\n")
        #expect(colour("# why") === NSPalette.code(.comment))
        #expect(colour("image:") === NSPalette.code(.key))
        #expect(colour("nginx") === NSPalette.code(.string))
        #expect(colour("3\n") === NSPalette.code(.literal))
        #expect(colour("sudo") === NSPalette.code(.keyword))
        #expect(colour("mytool") === NSPalette.text)
        #expect(colour("--all") === NSPalette.code(.key))
        #expect(colour("image after") === NSPalette.text)
    }

    /// A quote that opens in one line colours the lines under it, and gives them back.
    @Test func aStringOverLinesFollowsItsQuotes() throws {
        try open("```python\nx = 1\nreturn y\n\"\"\"\n```\n")
        #expect(colour("return") === NSPalette.code(.keyword))
        type("\"\"\"", before: "x = 1")
        #expect(colour("return") === NSPalette.code(.string))
        view.insertText("", replacementRange: (view.string as NSString).range(of: "\"\"\"x"))
        #expect(colour("return") === NSPalette.code(.keyword))
        type("z", before: "return")
        #expect(colour("zreturn") === NSPalette.text)
    }

    @Test func aBlockInACalloutHasItsColours() throws {
        try open("> [!note] T\n> ```yaml\n> image: nginx\n> ```\n")
        #expect(colour("image:") === NSPalette.code(.key))
        #expect(colour("nginx") === NSPalette.code(.string))
    }

    /// A language no grammar knows, and a very long block, are coloured a line at a time.
    @Test func otherBlocksAreColouredByTheLine() throws {
        try open("```mermaid\nend \"a\"\n```\n")
        #expect(colour("end") === NSPalette.code(.keyword))
        #expect(colour("\"a\"") === NSPalette.code(.string))
        try open("```python\nreturn 1\n" + String(repeating: "a = b\n", count: 2_100) + "```\n")
        #expect(colour("return") === NSPalette.code(.keyword))
        #expect(colour("1\n") === NSPalette.code(.literal))
    }

    @Test func theLanguageTypedInTheFenceColoursTheBlock() throws {
        try open("```\nimage: nginx\n```\n")
        #expect(colour("image") === NSPalette.text)
        view.insertText("yaml", replacementRange: NSRange(location: 3, length: 0))
        #expect(colour("image") === NSPalette.code(.key))
    }

    @Test func italicHasItsColourAndLeavesTheOthersTheirs() throws {
        try open("Line\n\nA _slanted_ and _کج_ word, ==a _marked_ one==, _a **strong** b_, _a [[Link]] c_\n\n- [x] a _closed_ one\n")
        #expect(colour("slanted") === NSPalette.italic)
        #expect(colour("کج") === NSPalette.italic)
        #expect(colour("marked") === NSPalette.text)
        #expect(colour("strong") === NSPalette.strong)
        #expect(colour("Link") === NSPalette.link)
        #expect(colour("closed") === NSPalette.secondaryText)
    }

    /// The colours are read from `reader.css`: the page's and the editor's are one set.
    @Test func theColoursAreThePages() throws {
        let css = try String(contentsOf: #require(Resources.reader).appending(path: "reader.css"), encoding: .utf8)
        let names: [CodeColours.Role: String] = [.keyword: "keyword", .string: "string", .literal: "literal", .comment: "comment", .key: "key", .punctuation: "punctuation"]
        for (role, name) in names {
            let values = css.matches(of: try Regex("--code-\(name): #([0-9a-f]{6});", as: (Substring, Substring).self)).compactMap { UInt32($0.output.1, radix: 16) }
            #expect(values.count >= 2, "\(name)")
            for (appearance, value) in zip([NSAppearance.Name.aqua, .darkAqua], values) {
                NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                    let drawn = NSPalette.code(role).usingColorSpace(.sRGB)!, page = NSPalette.rgb(value)
                    #expect(abs(drawn.redComponent - page.redComponent) + abs(drawn.greenComponent - page.greenComponent) + abs(drawn.blueComponent - page.blueComponent) < 0.01, "\(name), \(appearance.rawValue)")
                }
            }
        }
    }

    /// A key in a block of the longest size coloured whole.
    @Test func aKeyInALongBlockIsQuick() throws {
        let line = "  name: \"value\" # note\n"
        try open("```yaml\nfirst: 1\n" + String(repeating: line, count: (CodeColours.longest - 100) / line.count) + "```\n")
        var times: [Double] = []
        for _ in 0..<12 {
            let start = ContinuousClock.now
            type("a", before: "first")
            times.append(Double((ContinuousClock.now - start).components.attoseconds) / 1e15)
        }
        print("CODE-KEY ms:", times.map { String(format: "%.1f", $0) }.joined(separator: " "))
        #expect(times.sorted()[6] < 100)
    }
}
