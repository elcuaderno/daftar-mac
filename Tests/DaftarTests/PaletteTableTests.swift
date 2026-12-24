import AppKit
import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// The themes of `palettes.json` in the app's own colours.
@MainActor
@Suite struct PaletteTableTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let copy = root.appending(path: "Sources/DaftarUI/Resources/palettes.json")

    /// Each pair of choices that a theme is in, and the first ones again after it.
    static func inEachTheme(_ body: (String, NSAppearance.Name) throws -> Void) rethrows {
        defer { _ = NSPalette.choose(light: .daylight, dark: .naz) }
        for light in AppSettings.LightPalette.allCases {
            _ = NSPalette.choose(light: light, dark: .naz)
            try body(light.title, .aqua)
        }
        for dark in AppSettings.DarkPalette.allCases {
            _ = NSPalette.choose(light: .daylight, dark: dark)
            try body(dark.title, .darkAqua)
        }
    }

    @Test func theCopyIsTheSpecs() throws {
        let copy = try Data(contentsOf: Self.copy)
        var specs = [Self.root.deletingLastPathComponent().appending(path: "daftar-linux/docs/specs/palettes.json")]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if let named = ProcessInfo.processInfo.environment["PALETTES_JSON"], !named.isEmpty { specs.append(URL(filePath: named)) }
        for spec in specs { #expect(try Data(contentsOf: spec) == copy, "\(spec.path) is not the copy: run just palettes") }
    }

    @Test func everyThemeIsAChoiceWithItsName() {
        let light = AppSettings.LightPalette.allCases.filter { $0 != .daylight }, dark = AppSettings.DarkPalette.allCases.filter { $0 != .naz && $0 != .soft }
        #expect(Dictionary(uniqueKeysWithValues: light.map { ($0.rawValue, $0.title) }) == NSPalette.table.light.mapValues(\.name))
        #expect(Dictionary(uniqueKeysWithValues: dark.map { ($0.rawValue, $0.title) }) == NSPalette.table.dark.mapValues(\.name))
    }

    /// A colour the table does not name would stay naz's in every theme.
    @Test func theTableNamesEveryColourOfTheApp() throws {
        let sources = Self.root.appending(path: "Sources/DaftarUI")
        var found = 0
        for name in ["WindowModel", "EditorTable"] {
            let text = try String(contentsOf: sources.appending(path: name + ".swift"), encoding: .utf8)
            for match in text.matches(of: /dark: 0x([0-9A-F]{6}), light: 0x([0-9A-F]{6})/) {
                found += 1
                let dark = UInt32(match.1, radix: 16)!, light = UInt32(match.2, radix: 16)!
                for theme in NSPalette.table.dark.values { #expect(theme.colors[dark] != nil, "\(theme.name): \(match.1)") }
                // White on a fill is white in every light theme.
                for theme in NSPalette.table.light.values where light != 0xFFFFFF { #expect(theme.colors[light] != nil, "\(theme.name): \(match.2)") }
            }
        }
        #expect(found > 40)
    }

    @Test func aChoiceChangesTheColours() {
        var pages: [String: UInt32] = [:]
        Self.inEachTheme { name, appearance in
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                let page = NSPalette.background.usingColorSpace(.sRGB)!
                func byte(_ part: CGFloat) -> UInt32 { UInt32((part * 255).rounded()) }
                pages[name] = byte(page.redComponent) << 16 | byte(page.greenComponent) << 8 | byte(page.blueComponent)
            }
        }
        #expect(pages == ["Daylight": 0xFAF9F5, "Albero": 0xF7EEDC, "Nítido": 0xFFFFFF, "naz": 0x323232, "naz, soft": 0x2F2F2D, "Carbón": 0, "Nítido noche": 0])
        #expect(!NSPalette.choose(light: .daylight, dark: .naz))
    }

    @Test func theWordsReadInEveryTheme() {
        let names = ["orange", "aqua", "pink", "purple", "chartreuse", "blue", "green", "vividYellow", "red", "yellow", "mint", "warmGrey", "grey"]
        Self.inEachTheme { theme, appearance in
            let strong = theme.hasPrefix("Nítido")
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                for ground in [NSPalette.background, NSPalette.panel] {
                    #expect(ContrastTests.ratio(NSPalette.text, on: ground) >= (strong ? 15 : 7), "text, \(theme)")
                    #expect(ContrastTests.ratio(NSPalette.secondaryText, on: ground) >= (strong ? 7 : 4.5), "secondary text, \(theme)")
                    #expect(ContrastTests.ratio(NSPalette.faintText, on: ground) >= (strong ? 4.5 : 3), "a hint, \(theme)")
                }
                for name in names { #expect(ContrastTests.ratio(NSPalette.onFill, on: NSPalette.named(name)) >= 4.5, "\(name) as a fill, \(theme)") }
                let row = NSPalette.background.usingColorSpace(.sRGB)!.blended(withFraction: 0.28, of: NSPalette.accent.usingColorSpace(.sRGB)!)!
                #expect(ContrastTests.ratio(NSPalette.text, on: row) >= 4.5, "a chosen row, \(theme)")
            }
        }
    }

    @Test func thePageIsToldBoth() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = AppSettings(url: folder.appending(path: "config.toml"))
        defer { _ = NSPalette.choose(light: .daylight, dark: .naz) }
        let before = ReaderView.shownKey(settings)
        #expect(ReaderView.appearance(settings)["palette"] as? String == "naz" && ReaderView.appearance(settings)["lightPalette"] as? String == "daylight")
        settings.lightPalette = .albero
        settings.darkPalette = .soft
        #expect(ReaderView.appearance(settings)["palette"] as? String == "soft" && ReaderView.appearance(settings)["lightPalette"] as? String == "albero")
        #expect(ReaderView.shownKey(settings) != before)
    }
}
