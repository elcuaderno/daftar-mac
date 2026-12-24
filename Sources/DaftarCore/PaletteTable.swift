import Foundation

/// The themes beside naz, naz soft and Daylight: what each makes of a colour
/// of naz or of Daylight (`docs/specs/palettes.json` in daftar-linux, whose
/// copy `just palettes` takes). The app names only the base colours; the
/// reader page's CSS is made from the same file.
public struct PaletteTable: Sendable, Equatable {
    public struct Theme: Sendable, Equatable {
        public var name: String
        public var colors: [UInt32: UInt32]

        /// [rgb] as the theme has it; a colour it says nothing of stays.
        public func color(_ rgb: UInt32) -> UInt32 { colors[rgb] ?? rgb }
    }

    /// By the values of `appearance.light_palette` and `appearance.dark_palette`.
    public var light: [String: Theme]
    public var dark: [String: Theme]

    public static let empty = PaletteTable(light: [:], dark: [:])

    public init(light: [String: Theme], dark: [String: Theme]) {
        self.light = light
        self.dark = dark
    }

    public init(json: Data) throws {
        struct File: Decodable {
            struct Theme: Decodable { var name: String, colors: [String: String] }
            var light: [String: Theme], dark: [String: Theme]
        }
        struct Failure: Error { var value: String }
        func value(_ hex: String) throws -> UInt32 {
            guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { throw Failure(value: hex) }
            return value
        }
        func themes(_ from: [String: File.Theme]) throws -> [String: Theme] {
            try from.mapValues { theme in
                Theme(name: theme.name, colors: Dictionary(uniqueKeysWithValues: try theme.colors.map { (try value($0), try value($1)) }))
            }
        }
        let file = try JSONDecoder().decode(File.self, from: json)
        self.init(light: try themes(file.light), dark: try themes(file.dark))
    }
}
