import AppKit
import Foundation
import Testing

@testable import DaftarUI

/// Text must read on what it is drawn on: the contrast ratio of WCAG 2,
/// worked out from the palette's colours in both appearances, against the
/// reader's paper, the panels of the cards and the window.
@MainActor
@Suite struct ContrastTests {
    /// The relative luminance of [color], in sRGB.
    static func luminance(_ color: NSColor) -> Double {
        let color = color.usingColorSpace(.sRGB)!
        func linear(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
    }

    /// The ratio of [text] laid over [ground], 1 to 21.
    static func ratio(_ text: NSColor, on ground: NSColor) -> Double {
        let text = text.usingColorSpace(.sRGB)!, ground = ground.usingColorSpace(.sRGB)!
        let alpha = text.alphaComponent
        let seen = NSColor(
            srgbRed: text.redComponent * alpha + ground.redComponent * (1 - alpha), green: text.greenComponent * alpha + ground.greenComponent * (1 - alpha),
            blue: text.blueComponent * alpha + ground.blueComponent * (1 - alpha), alpha: 1)
        let a = luminance(seen), b = luminance(ground)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Each of [colors] against each ground, in [appearance].
    static func ratios(_ colors: [NSColor], _ appearance: NSAppearance.Name) -> [Double] {
        var out: [Double] = []
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            let grounds = [NSPalette.background, NSPalette.panel, NSColor.windowBackgroundColor].map { $0.usingColorSpace(.sRGB)! }
            for color in colors {
                let resolved = color.usingColorSpace(.sRGB)!
                out += grounds.map { ratio(resolved, on: $0) }
            }
        }
        return out
    }

    @Test func secondaryTextReadsAtFourAndAHalf() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let ratios = Self.ratios([NSPalette.secondaryText], appearance)
            #expect(ratios.allSatisfy { $0 >= 4.5 }, "\(appearance.rawValue): \(ratios)")
        }
        // What it replaced: the system's secondary grey did not, on light.
        #expect(Self.ratios([.secondaryLabelColor], .aqua).contains { $0 < 4.5 })
    }

    @Test func aHintReadsAtThree() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let ratios = Self.ratios([NSPalette.faintText], appearance)
            #expect(ratios.allSatisfy { $0 >= 3 }, "\(appearance.rawValue): \(ratios)")
        }
        #expect(Self.ratios([.tertiaryLabelColor], .aqua).allSatisfy { $0 < 3 })
    }

    /// A page, a card and Settings say secondary text with `subdued()`; a
    /// row of a list that selects keeps `.secondary`, which turns white on
    /// the selection, and the home page is over its picture.
    @Test func thePagesUseTheReadableGrey() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/DaftarUI")
        for name in ["PageChrome", "PlacePages", "TodayView", "UpcomingView", "WorkViews", "DrillView", "WeeklyReviewPage", "BoardHeader",
                     "JobBoardView", "TaskListViews", "SettingsViews", "VaultSettingsView", "WelcomeView"] {
            let text = try String(contentsOf: sources.appending(path: name + ".swift"), encoding: .utf8)
            #expect(!text.contains(".foregroundStyle(.secondary)"), "\(name): use subdued()")
            #expect(!text.contains(".foregroundStyle(.tertiary)"), "\(name): use faint()")
        }
    }
}
