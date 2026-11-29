import Foundation

/// A shortcut as one value: the key and the keys held with it. The menus,
/// the palette, the tooltips and the list of shortcuts all write a shortcut
/// from this, so `⇧⌘H` is spelled one way and two commands with one
/// shortcut can be found by a test.
public struct KeyCombo: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    /// The key as it is shown: `B`, `1`, `↩`, `↑`, `Space`, `F13`.
    public var key: String
    public var modifiers: Modifiers

    public init(_ key: String, _ modifiers: Modifiers) {
        self.key = key.count == 1 ? key.uppercased() : key
        self.modifiers = modifiers
    }

    private static let glyphs: [(Character, Modifiers)] = [("⌃", .control), ("⌥", .option), ("⇧", .shift), ("⌘", .command)]

    /// As a menu shows it: ⌃⌥⇧⌘ in that order, then the key.
    public var text: String {
        Self.glyphs.reduce(into: "") { if modifiers.contains($1.1) { $0.append($1.0) } } + key
    }

    /// The keys to draw one by one: `["⇧", "⌘", "H"]`.
    public var caps: [String] {
        Self.glyphs.filter { modifiers.contains($0.1) }.map { String($0.0) } + [key]
    }

    /// A shortcut read from its text, the modifiers in any order: `⌘B`,
    /// `⇧⌘H`, `⌥⌘↑`, `⌃⇧Tab`. Text with no key, or a modifier named twice, is none.
    public static func parse(_ text: String) -> KeyCombo? {
        var modifiers: Modifiers = []
        var rest = Substring(text)
        while let first = rest.first, let glyph = glyphs.first(where: { $0.0 == first }) {
            guard !modifiers.contains(glyph.1) else { return nil }
            modifiers.insert(glyph.1)
            rest = rest.dropFirst()
        }
        guard !rest.isEmpty, !rest.contains(where: \.isWhitespace), !rest.contains(where: { c in glyphs.contains { $0.0 == c } }) else { return nil }
        return KeyCombo(String(rest), modifiers)
    }
}
