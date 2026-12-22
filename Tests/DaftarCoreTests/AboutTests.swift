import Foundation
import Testing

@testable import DaftarCore

/// What About Daftar says: the lines the three apps share, and credits for
/// what the app really bundles.
@Suite struct AboutTests {
    /// macOS says "requires a newer macOS" by the app's Info.plist: it has
    /// to name the version the package is built for.
    @Test func theAppAsksForTheMacOSItIsBuiltFor() throws {
        let manifest = try String(contentsOf: Self.package.appending(path: "Package.swift"), encoding: .utf8)
        let built = try #require(manifest.firstMatch(of: /\.macOS\(\.v([0-9]+)\)/)).1
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: Self.package.appending(path: "Support/Info.plist")), format: nil) as? [String: Any]
        #expect(info?["LSMinimumSystemVersion"] as? String == "\(built).0")
    }

    static let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func theLinksAreTheOrganizationsAndThisRepositorys() {
        #expect(About.links.map(\.title) == ["Website", "Source code", "Report an issue", "El Cuaderno on GitHub"])
        #expect(
            About.links.map(\.url.absoluteString) == [
                "https://elcuaderno.github.io",
                "https://github.com/elcuaderno/daftar-mac",
                "https://github.com/elcuaderno/daftar-mac/issues/new/choose",
                "https://github.com/elcuaderno",
            ])
        #expect(About.licenseFile.absoluteString == "https://github.com/elcuaderno/daftar-mac/blob/main/LICENSE")
    }

    @Test func theLicenseIsTheRepositorys() throws {
        let text = try String(contentsOf: Self.package.appending(path: "LICENSE"), encoding: .utf8)
        #expect(text.contains("GNU GENERAL PUBLIC LICENSE") && text.contains("Version 3, 29 June 2007"))
        #expect(About.license == "GPL-3.0")
    }

    /// Every package the reader bundles is credited, and nothing it does not
    /// bundle: esbuild only builds it.
    @Test func theCreditsAreWhatTheAppBundles() throws {
        let data = try Data(contentsOf: Self.package.appending(path: "web/package.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let web = Set((json["devDependencies"] as? [String: String] ?? [:]).keys).subtracting(["esbuild"])
        let swift = try String(contentsOf: Self.package.appending(path: "Package.swift"), encoding: .utf8)
        let named: [String: String] = [
            "markdown-it": "markdown-it", "markdown-it-footnote": "markdown-it-footnote", "katex": "KaTeX", "highlight.js": "highlight.js",
            "mermaid": "Mermaid", "lucide-static": "Lucide",
        ]
        #expect(Set(named.keys) == web, "a package of web/package.json has no credit, or a credit no package")
        #expect(swift.contains("migueldeicaza/SwiftTerm"))
        #expect(Set(About.credits.map(\.name)) == Set(named.values).union(["SwiftTerm", "Literata", "Vazirmatn"]))
        let fonts = Self.package.appending(path: "web/src/fonts")
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: fonts.path)).subtracting([".DS_Store"]) == ["literata", "vazirmatn"], "a font with no credit")
    }
}
