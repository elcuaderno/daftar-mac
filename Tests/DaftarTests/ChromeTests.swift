import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The head every sheet shares, drawn off screen: neither the tile nor the
/// header has glass or a scroll view, so the picture shows them.
@MainActor
@Suite(.serialized) struct ChromeTests {
    /// The tile's box in points, from the pixels that are not clear, and the bitmap.
    func tile(_ size: IconTile.Size) async throws -> (box: CGRect, bitmap: NSBitmapImageRep, canvas: CGSize) {
        let canvas = CGSize(width: 80, height: 80)
        let bitmap = try await OffScreen.draw(IconTile(symbol: "number", colors: [.red, .blue], size: size), size: canvas, wait: 250, named: "tile-\(Int(size.rawValue))")
        let scale = CGFloat(bitmap.pixelsWide) / canvas.width
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let box = CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale, width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        return (box, bitmap, canvas)
    }

    @Test func aTileIsASquareOfItsSizeWithRoundCorners() async throws {
        for size in IconTile.Size.allCases {
            let (box, bitmap, canvas) = try await tile(size)
            #expect(abs(box.width - size.rawValue) <= 1 && abs(box.height - size.rawValue) <= 1, "\(size): \(box)")
            // In the middle of the canvas.
            #expect(abs(box.midX - 40) <= 1 && abs(box.midY - 40) <= 1)
            // The corner is cut away, and the edge's middle is the tile's colour.
            let corner = try #require(OffScreen.color(bitmap, x: box.minX + 0.75, y: box.minY + 0.75, of: canvas))
            #expect(corner.alphaComponent < 0.3, "\(size): \(corner)")
            let edge = try #require(OffScreen.color(bitmap, x: box.midX, y: box.minY + 1.5, of: canvas))
            #expect(edge.alphaComponent > 0.9)
            // The gradient: red at the top left, blue at the bottom right.
            let first = try #require(OffScreen.color(bitmap, x: box.minX + size.corner, y: box.minY + 2, of: canvas))
            let last = try #require(OffScreen.color(bitmap, x: box.maxX - size.corner, y: box.maxY - 2, of: canvas))
            #expect(first.redComponent > first.blueComponent && last.blueComponent > last.redComponent)
            // The symbol is white, in the middle.
            var white = 0
            for x in stride(from: box.minX + 3, to: box.maxX - 3, by: 0.5) {
                for y in stride(from: box.minY + 3, to: box.maxY - 3, by: 0.5) {
                    if let color = OffScreen.color(bitmap, x: x, y: y, of: canvas), color.redComponent > 0.9, color.greenComponent > 0.9, color.blueComponent > 0.9 { white += 1 }
                }
            }
            #expect(white > 10, "\(size): no symbol")
        }
        // One shape at every size.
        #expect(IconTile.Size.large.corner == 11 && IconTile.Size.regular.corner == 8 && IconTile.Size.small.corner == 7)
        #expect(IconTile.Size.large.symbol == 20)
    }

    @Test func theHeaderSaysItsTitleAsAHeadingAndHidesTheTile() async throws {
        let views = try AccessibilityTests()
        let header = SheetHeader(symbol: "clock.arrow.circlepath", colors: [Palette.aqua, Palette.blue], title: "History", subtitle: "Plan") {
            Button("Done") {}
        }
        let found = try await views.elements(header.padding(20), size: CGSize(width: 520, height: 90))
        #expect(found.contains { $0.role == NSAccessibility.Role.staticText.rawValue && ($0.name + $0.value).contains("History") }
            || found.contains { $0.role == "AXHeading" && ($0.name + $0.value).contains("History") }, "\(found)")
        #expect(found.contains { ($0.name + $0.value).contains("Plan") })
        #expect(found.contains { $0.role == NSAccessibility.Role.button.rawValue && $0.name == "Done" })
        #expect(!found.contains { $0.role == NSAccessibility.Role.image.rawValue })
    }

    @Test func theHeaderIsOneHeightWhateverItSays() async throws {
        let size = CGSize(width: 520, height: 82)
        func top(_ header: some View, _ name: String) async throws -> CGFloat {
            // The tile's first opaque row: the header is centred in the canvas, so its height shows there.
            let bitmap = try await OffScreen.draw(header.padding(Metrics.sheetPadding), size: size, wait: 250, named: name)
            for y in stride(from: CGFloat(0), to: size.height, by: 0.5) {
                if let color = OffScreen.color(bitmap, x: Metrics.sheetPadding + 21, y: y, of: size), color.alphaComponent > 0.9 { return y }
            }
            return -1
        }
        let short = try await top(SheetHeader(symbol: "number", colors: [Palette.accent, Palette.purple], title: "Rename #kit", subtitle: "1 note has this tag"), "header-short")
        let long = try await top(
            SheetHeader(
                symbol: "folder.badge.gearshape", colors: [Palette.purple, Palette.blue],
                title: "Move a Note With a Very Long Name That Does Not Fit in a Sheet of This Width at All",
                subtitle: "Companies/Some Company/Interviews/Notes of the first call with the hiring manager.md"),
            "header-long")
        // The tile is 42 points high in an 82-point canvas: 20 points from the top, for both.
        #expect(abs(short - 20) <= 1, "\(short)")
        #expect(abs(long - short) <= 0.5, "\(long) and \(short)")
    }

    /// The hand-made tiles and their radii do not come back: a sheet's head
    /// is `SheetHeader`, and a corner is one of `Metrics`.
    @Test func noSheetDrawsItsOwnTileOrRadius() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/DaftarUI")
        let names = try FileManager.default.contentsOfDirectory(atPath: sources.path)
            .filter { $0.hasSuffix("Sheet.swift") || ["HistoryView.swift", "Assistant.swift", "GraphView.swift", "IconPicker.swift"].contains($0) }
            // The task form is its own work under way; it takes the shared header with that.
            .filter { $0 != "TaskEditSheet.swift" }
        #expect(names.count >= 9)
        let radius = try NSRegularExpression(pattern: #"cornerRadius: [0-9]"#)
        for name in names.sorted() {
            let text = try String(contentsOf: sources.appending(path: name), encoding: .utf8)
            #expect(!text.contains("LinearGradient("), "\(name) draws a tile of its own: use SheetHeader or IconTile")
            #expect(radius.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) == nil, "\(name) has a corner radius of its own: use Metrics")
            #expect(!text.contains(".quaternary.opacity(0.35)") && !text.contains(".quaternary.opacity(0.5)"), "\(name): an inset panel is insetPanel()")
        }
    }

    /// Format is the `.textFormatting` group, which SwiftUI puts after Edit
    /// as Apple's order has it; a `CommandMenu("Format")` would stand after View.
    @Test func formatIsInApplesPlace() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/DaftarUI")
        let format = try String(contentsOf: sources.appending(path: "FormatCommands.swift"), encoding: .utf8)
        #expect(format.contains("CommandGroup(replacing: .textFormatting)"))
        for name in try FileManager.default.contentsOfDirectory(atPath: sources.path) where name.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appending(path: name), encoding: .utf8)
            #expect(!text.contains("CommandMenu(\"Format\")"), "\(name): Format is the .textFormatting group")
        }
    }

    /// A chip's outline is round at its ends. A continuous capsule's
    /// outline had a straight cut at each end, drawn as a tick that stood
    /// out of the curve (`Capsule(style: .circular)` draws none).
    @Test func aChipsOutlineIsRoundAtItsEnds() async throws {
        let canvas = CGSize(width: 220, height: 50)
        let chip = Chip(text: "1 in progress", symbol: "circle.lefthalf.filled", color: .black)
        let bitmap = try await OffScreen.draw(chip.frame(maxWidth: .infinity, maxHeight: .infinity), size: canvas, wait: 250, named: "chip")
        // A pixel of the outline: drawn, and dark (the window is clear).
        func ink(_ x: Int, _ y: Int) -> Bool {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.alphaComponent > 0.3 && color.brightnessComponent < 0.9
        }
        // The leftmost column with ink, and how many rows have ink there.
        var first: Int?
        for x in 0..<bitmap.pixelsWide where first == nil {
            for y in 0..<bitmap.pixelsHigh where ink(x, y) { first = x; break }
        }
        let x = try #require(first)
        // The chip's height is read in its middle, where the outline is straight on every macOS:
        // how near its end the curve passes depends on the system (macOS 26 drew nothing 6 pixels in).
        var top = Int.max, bottom = -1, inked = 0
        for y in 0..<bitmap.pixelsHigh {
            if ink(bitmap.pixelsWide / 2, y) { top = min(top, y); bottom = max(bottom, y) }
            if ink(x, y) { inked += 1 }
        }
        try #require(bottom > top, "no outline in the chip's middle")
        // At its very end a round outline touches a few rows, not a third of the chip's height.
        #expect(Double(inked) < Double(bottom - top) / 3, "\(inked) rows of \(bottom - top)")
    }
}
