import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// `DAFTAR_CRUMBS_PICTURE=/tmp/crumbs swift test --filter BreadcrumbTests/picture`
/// writes the breadcrumb's crumbs as pictures, light and dark, with no window on screen.
private let crumbsPicture = ProcessInfo.processInfo.environment["DAFTAR_CRUMBS_PICTURE"]

/// The path over a note, as it is drawn: plain text, and an icon only where
/// the vault gave one.
@MainActor
@Suite(.serialized) struct BreadcrumbTests {
    /// A vault with a folder that has an icon of its own, folders that have
    /// none, and a note with an emoji.
    private func vault() throws -> (root: URL, store: VaultStore) {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-crumbs-\(UUID().uuidString)/Notes")
        for folder in ["Companies/Baly/Tools", "Travels/2026", ".daftar"] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        try "# Tools\n".write(to: root.appending(path: "Companies/Baly/Tools/Tools.md"), atomically: true, encoding: .utf8)
        try "# Lisbon\n".write(to: root.appending(path: "Travels/2026/Lisbon.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        store.setIcon("Travels", icon: "lucide-briefcase", color: "orange")
        store.setIcon("Travels/2026/Lisbon.md", icon: "🌊", color: nil)
        return (root, store)
    }

    /// Which folders draw an icon in the breadcrumb: one the vault gave that
    /// folder itself. (A rule's icon is not its own: `iconsAndFolderRules` in the core's tests.)
    @Test func onlyAFolderWithAnIconOfItsOwnShowsOne() throws {
        let (_, store) = try vault()
        #expect(store.iconic.own("Travels")?.name == "lucide-briefcase")
        #expect(store.iconic.own("Travels/2026") == nil && store.iconic.own("Companies/Baly") == nil)
        #expect(store.iconic.icon(for: "Travels/2026/Lisbon.md", folder: false)?.isEmoji == true)
    }

    /// A nested path, and a pane of a split, too narrow for its path.
    @Test func picture() async throws {
        guard let crumbsPicture else { return }
        let (_, store) = try vault()
        let model = WindowModel()
        model.open("Companies/Baly/Tools/Tools.md", store: store)
        let shots: [(String, String, CGFloat)] = [
            ("nested", "Companies/Baly/Tools/Tools.md", 620), ("own-icons", "Travels/2026/Lisbon.md", 620), ("split", "Companies/Baly/Tools/Tools.md", 260),
        ]
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (shot, path, width) in shots {
                let size = CGSize(width: width, height: 34)
                let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: look)
                let row = BreadcrumbRow(path: path, model: model).padding(.horizontal, 12)
                    .frame(width: size.width, height: size.height, alignment: .leading).clipped()
                    .background(Palette.background).environment(store)
                let hosting = NSHostingView(rootView: row)
                window.contentView = hosting
                window.orderBack(nil)
                defer { window.orderOut(nil) }
                hosting.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(600))
                hosting.layoutSubtreeIfNeeded()
                let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: "\(crumbsPicture)-\(shot)-\(name).png"))
            }
        }
    }
}
