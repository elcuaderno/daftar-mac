import Foundation

/// What About Daftar says. The three apps say the same lines in the same
/// order with the same words, each laid out in its own platform's way:
/// the name and the version, the line of the website's title, the
/// publisher, the developer and the copyright, the links, the license, and
/// the credits of what the app bundles.
public enum About {
    public static let name = "Daftar"
    /// The website's title.
    public static let tagline = "A Markdown vault in Git, native everywhere."
    public static let publisher = "By El Cuaderno"
    public static let developer = "Parham Alvani"
    public static let copyright = "© 2026 El Cuaderno"
    /// The license of this repository's `LICENSE`, the GNU GPL version 3.
    public static let license = "GPL-3.0"

    /// The project's website, not its repository.
    public static let website = URL(string: "https://elcuaderno.github.io")!
    /// This app's repository.
    public static let repository = URL(string: "https://github.com/elcuaderno/daftar-mac")!
    /// The organization that publishes Daftar.
    public static let organization = URL(string: "https://github.com/elcuaderno")!
    /// A new issue, by the organization's issue forms.
    public static let issues = repository.appending(path: "issues/new/choose")
    public static let licenseFile = repository.appending(path: "blob/main/LICENSE")

    /// A link of the About view: its label and where it goes.
    public struct Link: Hashable, Sendable {
        public let title: String
        public let url: URL
    }

    public static let links: [Link] = [
        Link(title: "Website", url: website),
        Link(title: "Source code", url: repository),
        Link(title: "Report an issue", url: issues),
        Link(title: "El Cuaderno on GitHub", url: organization),
    ]

    /// A project the app bundles, with its license.
    public struct Credit: Hashable, Sendable {
        public let name: String
        public let license: String
        public let url: URL
    }

    /// What the app bundles: the reader's scripts, styles, icons and fonts
    /// (`web/`), and the terminal pane.
    public static let credits: [Credit] = [
        Credit(name: "markdown-it", license: "MIT", url: URL(string: "https://github.com/markdown-it/markdown-it")!),
        Credit(name: "markdown-it-footnote", license: "MIT", url: URL(string: "https://github.com/markdown-it/markdown-it-footnote")!),
        Credit(name: "KaTeX", license: "MIT", url: URL(string: "https://katex.org")!),
        Credit(name: "highlight.js", license: "BSD-3-Clause", url: URL(string: "https://highlightjs.org")!),
        Credit(name: "Mermaid", license: "MIT", url: URL(string: "https://mermaid.js.org")!),
        Credit(name: "Lucide", license: "ISC", url: URL(string: "https://lucide.dev")!),
        Credit(name: "Literata", license: "OFL-1.1", url: URL(string: "https://github.com/googlefonts/literata")!),
        Credit(name: "Vazirmatn", license: "OFL-1.1", url: URL(string: "https://github.com/rastikerdar/vazirmatn")!),
        Credit(name: "SwiftTerm", license: "MIT", url: URL(string: "https://github.com/migueldeicaza/SwiftTerm")!),
    ]
}
