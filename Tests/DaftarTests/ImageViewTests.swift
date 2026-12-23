import AppKit
import DaftarCore
import Foundation
import ImageIO
import Testing
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@testable import DaftarUI

/// Pictures on their own page and in the editor, on a made-up vault in a
/// temporary folder with its own settings file.
@MainActor
@Suite(.serialized) struct ImageViewTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-images-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "uploads"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "Notes"), withIntermediateDirectories: true)
        try Self.gif(colors: [.red, .blue]).write(to: root.appending(path: "uploads/moving.gif"))
        try Self.gif(colors: [.green]).write(to: root.appending(path: "uploads/still.gif"))
        try #"<svg xmlns="http://www.w3.org/2000/svg" width="100" height="50"><rect width="100" height="50" fill="green"/></svg>"#
            .write(to: root.appending(path: "uploads/shape.svg"), atomically: true, encoding: .utf8)
        try "Top\n![[moving.gif]]\n![[still.gif]]\n![[shape.svg]]\nSee [[shape.svg]].\n"
            .write(to: root.appending(path: "Notes/Pictures.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    /// A GIF of 120 × 60 with a frame of each colour, half a second each.
    static func gif(colors: [NSColor]) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, colors.count, nil)!
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for color in colors {
            let context = CGContext(
                data: nil, width: 120, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
            CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.5]] as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// The pictures of a note are let go when the editor shows another:
    /// before, every picture of every note opened stayed for the pane's
    /// life, and a GIF's timer ran on in notes with no picture.
    @Test func thePicturesOfANoteGoWithIt() throws {
        try "No picture here.\n".write(to: root.appending(path: "Notes/Plain.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let controller = EditorController(store: store)
        let scroll = NoteTextView.scrollableNoteView()
        let view = scroll.documentView as! NoteTextView
        view.controller = controller
        controller.view = view
        controller.load("Notes/Pictures.md")
        #expect(controller.images.count >= 2)
        let moves = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #expect(controller.animator.isRunning == moves)
        if moves {
            // A window off screen stops the timer until it is back.
            let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
            window.contentView = scroll
            controller.animator.pause(window)
            #expect(!controller.animator.isRunning && controller.animator.isPaused)
            controller.animator.stop()
            #expect(!controller.animator.isPaused)
            window.contentView = nil
        }
        controller.load("Notes/Plain.md")
        #expect(controller.images.isEmpty)
        #expect(controller.animator.count == 0)
        #expect(!controller.animator.isRunning)
        controller.animator.stop()
    }

    @Test func theCursorsLineIsCountedWithoutCopyingTheText() {
        let text = "one\nدو 😀\n\nfour" as NSString
        #expect(EditorController.line(of: 0, in: text) == 0)
        #expect(EditorController.line(of: 3, in: text) == 0)
        #expect(EditorController.line(of: 4, in: text) == 1)
        #expect(EditorController.line(of: text.length - 4, in: text) == 3)
        #expect(EditorController.line(of: 999, in: text) == 3)
    }

    @Test func aPictureOpensInThePaneAndIsNeverEdited() {
        let model = WindowModel()
        model.open("Notes/Pictures.md", store: store)
        model.editing = true
        #expect(model.editing && model.showsText && !model.showsImage)
        // The mode stays edit for the notes, but a picture is read.
        model.open("uploads/shape.svg", store: store)
        #expect(model.path == "uploads/shape.svg" && model.showsImage && !model.showsText)
        #expect(!model.editing && !model.focused.canEdit)
        model.editing = true
        #expect(!model.editing)
        // Back is the note, in the editor again.
        model.goBack()
        #expect(model.path == "Notes/Pictures.md" && model.editing)
        // A link that asks for the editor shows the picture in the reader.
        model.handle(URL(string: "daftar://open?path=uploads/moving.gif&mode=edit")!, store: store)
        #expect(model.path == "uploads/moving.gif" && !model.editing)
        #expect(model.recent.prefix(2) == ["uploads/moving.gif", "uploads/shape.svg"])
    }

    @Test func thePaletteOffersZoomNotTheNotesCommands() {
        let model = WindowModel()
        model.open("uploads/shape.svg", store: store)
        let environment = EnvironmentValues()
        let ids = Set(PaletteCommands.all(model: model, store: store, openWindow: environment.openWindow, openSettings: environment.openSettings).map(\.id))
        // The View menu's zoom, under its own titles, acts on the picture; Zoom to Fit is only for a picture.
        #expect(ids.isSuperset(of: ["view.zoom-in", "view.zoom-out", "view.zoom-fit", "view.actual-size"]))
        #expect(ids.isDisjoint(with: PaletteCommands.textOnly))
        #expect(PaletteCommands.textOnly.isSuperset(of: ["note.edit", "edit.find", "note.export-pdf", "edit.read-aloud", "note.history"]))
    }

    @Test func anAnimatedGIFMovesInTheEditorAndAStillOneDoesNot() throws {
        // With Reduce Motion nothing moves: the first frame stays.
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let controller = EditorController(store: store)
        let scroll = NoteTextView.scrollableNoteView()
        let view = try #require(scroll.documentView as? NoteTextView)
        view.controller = controller
        controller.view = view
        controller.load("Notes/Pictures.md")
        defer { controller.animator.stop() }
        let text = view.string as NSString
        let image = { (embed: String) in view.textStorage?.attribute(.daftarImage, at: text.range(of: embed).location, effectiveRange: nil) as? EmbeddedImage }
        let moving = try #require(image("![[moving.gif]]"))
        let animation = try #require(moving.animation)
        #expect(animation.delays == [0.5, 0.5])
        #expect(animation.frame(at: 0.2) == 0 && animation.frame(at: 0.7) == 1 && animation.frame(at: 1.2) == 0)
        controller.animator.advance(to: 0.7)
        #expect(animation.frame == 1)
        let pixels = try #require(animation.image())
        #expect(pixels.width == 120)
        #expect(image("![[still.gif]]")?.animation == nil)
        // An SVG is drawn too, at its own size.
        #expect(image("![[shape.svg]]")?.size == NSSize(width: 100, height: 50))
        #expect(view.string.hasPrefix("Top\n![[moving.gif]]"))
    }
}

/// The picture page and the picture opened large, in a real web view: the
/// zoom keys, the bar, and a click on the picture that does not close it.
@MainActor
@Suite(.serialized) struct ImagePageTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-image-page-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "uploads"), withIntermediateDirectories: true)
        try ImageViewTests.gif(colors: [.red, .blue]).write(to: root.appending(path: "uploads/moving.gif"))
        try "# Pictures\n\n![[moving.gif]]\n".write(to: root.appending(path: "Pictures.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    /// The page of [path] in an off-screen window, once [ready] (a script) says true.
    func page(_ path: String, ready: String) async throws -> (WKWebView, NSWindow) {
        var web: WKWebView?
        let reader = ReaderView(request: ReaderRequest(path: path), store: store, onOpen: { _, _, _ in }, onTag: { _ in }, onView: { web = $0 })
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: reader.environment(store))
        window.orderBack(nil)
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(150))
            if let web, try await web.evaluateJavaScript(ready) as? Bool == true { return (web, window) }
        }
        throw CancellationError()
    }

    /// What [script] gives, as text.
    func run(_ web: WKWebView, _ script: String) async throws -> String {
        "\(try await web.evaluateJavaScript(script) ?? "")"
    }

    @Test func aPictureFileFitsAndZooms() async throws {
        let (web, window) = try await page("uploads/moving.gif", ready: "!!document.querySelector('.image-file.is-loaded')")
        defer { window.orderOut(nil) }
        let state = "[document.querySelector('.image-percent').textContent, document.querySelector('.image-file').style.width, document.querySelector('.image-info').textContent].join('|')"
        // 120 × 60 is smaller than the window: it is shown at its own size.
        let first = try await run(web, state)
        #expect(first.hasPrefix("100 %|120px|120 × 60 · ") && first.hasSuffix(" · GIF image"))
        _ = try await run(web, "daftar.imageCommand('in')")
        #expect(try await run(web, state).hasPrefix("125 %|150px|"))
        _ = try await run(web, "document.dispatchEvent(new KeyboardEvent('keydown', { key: '+' })); document.dispatchEvent(new KeyboardEvent('keydown', { key: '0' }))")
        #expect(try await run(web, state).hasPrefix("100 %|120px|"))
        // A pinch zooms; the limit is 1600 %.
        _ = try await run(
            web, "for (let i = 0; i < 50; i++) document.querySelector('.image-stage').dispatchEvent(new WheelEvent('wheel', { deltaY: -200, ctrlKey: true, bubbles: true, cancelable: true })); 1")
        #expect(try await run(web, state).hasPrefix("1600 %|1920px|"))
        // A picture has no reading cursor.
        #expect(try await run(web, "!document.querySelector('#reading-cursor.is-on')") == "1")
    }

    /// A long picture, a screenshot of a whole page, opens as wide as the
    /// window from its top; 0 shows all of it, and a double click goes back.
    @Test func aLongPictureOpensAsWideAsTheWindow() async throws {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 4000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: root.appending(path: "uploads/long.png"))
        let (web, window) = try await page("uploads/long.png", ready: "!!document.querySelector('.image-file.is-loaded')")
        defer { window.orderOut(nil) }
        let state = "[document.querySelector('.image-percent').textContent, document.querySelector('.image-file').style.width, new DOMMatrix(document.querySelector('.image-file').style.transform).f].join('|')"
        #expect(try await run(web, state) == "100 %|400px|0")
        // Scrolled, then a narrower window: the same place of the picture is at the top.
        _ = try await run(web, "document.querySelector('.image-stage').dispatchEvent(new WheelEvent('wheel', { deltaY: 1000, bubbles: true, cancelable: true })); document.querySelector('.image-stage').style.flex = 'none'; document.querySelector('.image-stage').style.width = '248px'; document.querySelector('.image-stage').style.height = '400px'; 1")
        for _ in 0..<50 where try await run(web, state) == "100 %|400px|-1000" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try await run(web, state) == "50 %|200px|-500")
        _ = try await run(web, "document.dispatchEvent(new KeyboardEvent('keydown', { key: '0' })); 1")
        #expect(try await run(web, state).hasPrefix("9 %|35.2px|"))
        _ = try await run(web, "document.querySelector('.image-stage').dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true })); 1")
        #expect(try await run(web, state).hasPrefix("50 %|200px|"))
    }

    @Test func anEmbeddedPictureOpensLargeAndAClickOnItKeepsItOpen() async throws {
        let (web, window) = try await page("Pictures.md", ready: "!!document.querySelector('#note img')?.complete")
        defer { window.orderOut(nil) }
        _ = try await run(web, "document.querySelector('#note img').click(); 1")
        let state = "[!!document.querySelector('.zoom'), document.querySelector('.zoom')?.getAttribute('role'), document.querySelector('.zoom .image-percent')?.textContent].join('|')"
        #expect(try await run(web, state) == "true|dialog|100 %")
        _ = try await run(web, "document.dispatchEvent(new KeyboardEvent('keydown', { key: '+' })); 1")
        #expect(try await run(web, state) == "true|dialog|125 %")
        // A click on the picture leaves it open; one on the backdrop closes it.
        let click = "(el) => { el.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true })); el.dispatchEvent(new PointerEvent('pointerup', { bubbles: true })); el.click(); return 1; }"
        _ = try await run(web, "(\(click))(document.querySelector('.zoom > img'))")
        #expect(try await run(web, state) == "true|dialog|125 %")
        _ = try await run(web, "(\(click))(document.querySelector('.zoom'))")
        #expect(try await run(web, "!document.querySelector('.zoom')") == "1")
        // Escape closes it too.
        _ = try await run(web, "document.querySelector('#note img').click(); document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); 1")
        #expect(try await run(web, "!document.querySelector('.zoom')") == "1")
    }
}
