import AppKit
import DaftarCore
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

    /// The words of the editor's lists on a row, and on the chosen one with
    /// the accent at 14% behind it (28% in Neovim's menu), where a grey
    /// falls short on dark, so the whole row is in the text colour.
    @Test func theListsWordsReadOnTheChosenRow() {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                let page = NSPalette.background.usingColorSpace(.sRGB)!
                for alpha in [0.14, 0.28] {
                    let row = page.blended(withFraction: alpha, of: NSPalette.accent.usingColorSpace(.sRGB)!)!
                    let ratio = Self.ratio(NSPalette.text, on: row)
                    #expect(ratio >= 4.5, "\(appearance.rawValue), \(alpha): \(ratio)")
                }
            }
        }
    }

    /// What is on a fill of the palette, the softened colours of a dark page too.
    @Test func onAFillTheInkReads() {
        let names = ["orange", "aqua", "pink", "purple", "chartreuse", "blue", "green", "vividYellow", "red", "yellow", "mint", "warmGrey", "grey"]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                for name in names {
                    let ratio = Self.ratio(NSPalette.onFill, on: NSPalette.named(name))
                    #expect(ratio >= 4.5, "\(name), \(appearance.rawValue): \(ratio)")
                    guard appearance == .darkAqua else { continue }
                    let fill = NSPalette.named(name).usingColorSpace(.sRGB)!
                    func byte(_ part: CGFloat) -> UInt32 { UInt32((part * 255).rounded()) }
                    let soft = SoftPalette.soften(byte(fill.redComponent) << 16 | byte(fill.greenComponent) << 8 | byte(fill.blueComponent))
                    #expect(Self.ratio(NSPalette.onFill, on: NSPalette.rgb(soft)) >= 4.5, "\(name), softened")
                }
            }
        }
        // Iconic's own colours are the same in both themes: the ink that reads on each.
        for hex in ["#000000", "#ffffff", "#e93147", "#e0ac00", "#7852ee", "#00bfbc", "#777777"] {
            let value = UInt32(hex.dropFirst(), radix: 16)!
            let fill = NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
            let ratio = Self.ratio(NSColor(IconicImage.onFill(hex)), on: fill)
            #expect(ratio >= 3.8, "\(hex): \(ratio)")
        }
    }

    /// White does not read on the dark theme's light colours: a fill's words are `onFill`.
    @Test func noViewDrawsInWhite() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/DaftarUI")
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.firstMatch(of: /\.white\b/) == nil, "\(file.lastPathComponent): use Palette.onFill")
        }
    }

    /// Increase Contrast makes the greys stronger. AppKit gives its
    /// appearances only while it is on, so the greys are asked by name.
    @Test func increasedContrastMakesTheGreysStronger() {
        for (plain, high) in [(NSAppearance.Name.aqua, NSAppearance.Name.accessibilityHighContrastAqua), (.darkAqua, .accessibilityHighContrastDarkAqua)] {
            func ratios(_ grey: NSPalette.Grey, _ name: NSAppearance.Name) -> [Double] { Self.ratios([NSPalette.rgb(grey.value(in: name), alpha: 1)], plain) }
            for grey in [NSPalette.Grey.secondaryText, .faintText, .faint] {
                #expect(zip(ratios(grey, plain), ratios(grey, high)).allSatisfy { $0 < $1 })
            }
            #expect(ratios(.secondaryText, high).allSatisfy { $0 >= 7 } && ratios(.faintText, high).allSatisfy { $0 >= 4.5 })
        }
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
