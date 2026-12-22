import AppKit

/// The fonts of the reader, the editor and the terminal, from the settings.
/// Persian goes to Vazirmatn wherever it appears, as on the phone: the system
/// would otherwise draw it in Geeza Pro. A note's headings are in Literata
/// until a font is chosen. Both faces are the files the reader page ships
/// (`web/src/fonts`), read from there by address: they are not registered,
/// so an installed copy of either is never mistaken for them.
@MainActor
enum Fonts {
    /// A family name, or Apple's own faces by the names people know them by.
    static func text(size: CGFloat, weight: NSFont.Weight = .regular, italic: Bool = false, name: String = AppSettings.shared.font) -> NSFont {
        let key = "t|\(name)|\(size)|\(weight.rawValue)|\(italic)"
        if let made = cache[key] { return made }
        let font = makeText(name: name, size: size, weight: weight, italic: italic)
        keep(font, as: key)
        return font
    }

    /// The setting's value while nobody chose a font. The file of settings is
    /// written with it, so a config that says "SF Pro" chose nothing.
    static let standard = "SF Pro"

    /// Whether [name], of `appearance.font`, is a font the person or the vault
    /// chose, which then draws the headings too.
    static func isChosen(_ name: String) -> Bool { !["", standard.lowercased(), "system", "-apple-system"].contains(name.lowercased()) }

    /// A heading's font at [level]: Literata at the reader's weights, 650 and
    /// 600 for levels 5 and 6, or [name] when it is a chosen font.
    static func heading(size: CGFloat, level: Int, italic: Bool = false, name: String = AppSettings.shared.font) -> NSFont {
        guard !isChosen(name), let literata = italic ? literataItalic : literata else {
            return text(size: size, weight: .semibold, italic: italic, name: name)
        }
        let weight: CGFloat = level > 4 ? 600 : 650
        let key = "h|\(size)|\(weight)|\(italic)"
        if let made = cache[key] { return made }
        // The optical size is the size itself, as WebKit sets it in the reader, inside the face's own ends.
        let axes = [axis("wght"): weight, axis("opsz"): min(72, max(7, size))]
        let descriptor = literata.addingAttributes([.variation: axes])
        let font = withPersian(NSFont(descriptor: descriptor, size: size) ?? text(size: size, weight: .semibold), weight: weight)
        keep(font, as: key)
        return font
    }

    /// How many times its own height a heading's line takes to be as high as
    /// it is in the text's font at [multiple]: Literata's letters have more
    /// room over and under them, and the lines would stand apart. The heights
    /// are the layout's own, in whole points.
    static func headingLines(_ font: NSFont, multiple: CGFloat, name: String = AppSettings.shared.font) -> CGFloat {
        let was = text(size: font.pointSize, weight: .semibold, name: name)
        return multiple * lineHeights.defaultLineHeight(for: was) / lineHeights.defaultLineHeight(for: font)
    }

    private static let lineHeights = NSLayoutManager()

    private static let literata = shipped("literata/Literata.ttf")
    private static let literataItalic = shipped("literata/Literata-Italic.ttf")
    private static let vazirmatn = shipped("vazirmatn/Vazirmatn.ttf")

    /// The face in the reader's file [path], or nil when the reader was not built.
    private static func shipped(_ path: String) -> NSFontDescriptor? {
        guard let url = Resources.reader?.appending(path: "fonts/" + path) else { return nil }
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [NSFontDescriptor])?.first
    }

    /// A variable font's axis, by the number its four letters make.
    private static func axis(_ tag: String) -> Int { tag.utf8.reduce(0) { $0 << 8 | Int($1) } }

    /// The fonts made so far, by setting, size and style: the editor asks
    /// for one for every span it styles, at every key, and making one goes
    /// through the font manager and three descriptors.
    private static var cache: [String: NSFont] = [:]

    private static func keep(_ font: NSFont, as key: String) {
        // Sizes and settings change rarely; a cache that grew past this is started again.
        if cache.count > 256 { cache.removeAll() }
        cache[key] = font
    }

    private static func makeText(name: String, size: CGFloat, weight: NSFont.Weight, italic: Bool) -> NSFont {
        var font: NSFont
        switch name.lowercased() {
        case "new york", "ui-serif", "serif":
            font = system(size, weight, design: .serif)
        case "sf pro", "system", "", "-apple-system":
            font = alternates(system(size, weight, design: .default))
        case "sf pro rounded", "rounded":
            font = system(size, weight, design: .rounded)
        default:
            let manager = NSFontManager.shared
            font = manager.font(withFamily: name, traits: weight >= .semibold ? .boldFontMask : [], weight: weight >= .semibold ? 9 : 5, size: size)
                ?? system(size, weight, design: .default)
        }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return withPersian(font, weight: weight >= .semibold ? 600 : 400)
    }

    static func code(size: CGFloat) -> NSFont {
        let name = AppSettings.shared.codeFont
        let key = "c|\(name)|\(size)"
        if let made = cache[key] { return made }
        let font = makeCode(name: name, size: size)
        keep(font, as: key)
        return font
    }

    private static func makeCode(name: String, size: CGFloat) -> NSFont {
        if !name.isEmpty, name.lowercased() != "sf mono",
            let font = NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size)
        {
            return withPersian(font)
        }
        return withPersian(NSFont.monospacedSystemFont(ofSize: size, weight: .regular))
    }

    /// The CSS font stacks for the reader, with the same choices.
    /// [heading] is nil while no font is chosen: the page's own Literata.
    static func css(name: String = AppSettings.shared.font) -> (text: String, heading: String?, code: String) {
        let text: String = switch name.lowercased() {
        case "new york", "ui-serif", "serif": "ui-serif, \"New York\""
        case "sf pro", "system", "", "-apple-system": "-apple-system, BlinkMacSystemFont"
        case "sf pro rounded", "rounded": "ui-rounded"
        default: "\"\(name)\", -apple-system"
        }
        let code = AppSettings.shared.codeFont
        let mono = code.isEmpty || code.lowercased() == "sf mono" ? "ui-monospace, \"SF Mono\"" : "\"\(code)\", ui-monospace"
        let stack = "\(text), \"Persian Fallback\", sans-serif"
        return (stack, isChosen(name) ? stack : nil, "\(mono), \"Persian Fallback\", monospace")
    }

    private static func system(_ size: CGFloat, _ weight: NSFont.Weight, design: NSFontDescriptor.SystemDesign) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    /// SF Pro's stylistic sets 1 and 7, as the Cupertino theme sets them in
    /// Obsidian: the open 4 and 6 and 9, and the straight-legged l.
    private static func alternates(_ font: NSFont) -> NSFont {
        let sets = [1, 7].map { set -> [NSFontDescriptor.FeatureKey: Int] in
            [.typeIdentifier: kStylisticAlternativesType, .selectorIdentifier: set * 2]
        }
        let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: sets])
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    /// [font] with Vazirmatn at [weight] for the letters it does not have.
    /// The file's own first style is its thinnest, so the weight is always said.
    private static func withPersian(_ font: NSFont, weight: CGFloat = 400) -> NSFont {
        let persian = (vazirmatn ?? NSFontDescriptor(fontAttributes: [.family: "Vazirmatn"])).addingAttributes([.variation: [axis("wght"): weight]])
        let descriptor = font.fontDescriptor.addingAttributes([.cascadeList: [persian]])
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }
}
