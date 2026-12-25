import AppKit
import SwiftUI
import Testing

@testable import DaftarUI

/// Where the tests of the app's small views write their pictures, when asked:
/// `DAFTAR_VIEWS_PICTURE=/tmp/views swift test --filter WelcomeViewTests`
/// writes `/tmp/views-<name>.png`, each drawn by the view itself with no
/// window on screen. Glass and scroll views come out blank this way.
let viewsPicture = ProcessInfo.processInfo.environment["DAFTAR_VIEWS_PICTURE"]

/// A window of a test, which never animates its coming and going. AppKit
/// runs a window's open and close animation (`_NSWindowTransformAnimation`)
/// on a thread of the system's pool, and for a window off screen, or with
/// the screen locked, the close never ends: each window a test ordered out
/// kept a thread. Seventy windows into a full run the pool was empty, the
/// full-text search's fill never started and the main thread waited for it
/// for ever.
final class TestWindow: NSWindow {
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        animationBehavior = .none
    }

    /// Where it was put: AppKit moves a window with a title bar onto the
    /// screen, and a row under the person's pointer there chose itself.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A SwiftUI view drawn off screen into a bitmap.
@MainActor
enum OffScreen {
    static func draw<V: View>(_ view: V, size: CGSize, dark: Bool = false, wait: Int = 500, named name: String? = nil) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(wait))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        if let viewsPicture, let name {
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(viewsPicture)-\(name).png"))
        }
        return bitmap
    }

    /// The colour at a point of the view, in points from its top left corner.
    static func color(_ bitmap: NSBitmapImageRep, x: CGFloat, y: CGFloat, of size: CGSize) -> NSColor? {
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        return bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)
    }
}
