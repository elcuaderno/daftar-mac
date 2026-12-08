import AppKit
import DaftarCore
import SwiftUI

/// About Daftar, the app's own window in place of AppKit's panel: the
/// lines of `About`, which the Linux and Android apps show too, in their
/// order. Every address is a link.
struct AboutView: View {
    var version = AboutView.bundleVersion

    /// The app's version, from its Info.plist; `dev` out of a bundle.
    static var bundleVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            VStack(spacing: 2) {
                Text(About.name).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("Version \(version)").subdued().textSelection(.enabled)
            }
            Text(About.tagline).multilineTextAlignment(.center)
            VStack(spacing: 2) {
                Text(About.publisher).font(.headline)
                Text(About.developer)
                Text(About.copyright).subdued()
            }
            VStack(spacing: 4) {
                ForEach(About.links, id: \.self) { link in
                    Link(link.title, destination: link.url)
                }
            }
            VStack(spacing: 4) {
                Text("License").font(.subheadline.weight(.semibold)).subdued().accessibilityAddTraits(.isHeader)
                Link(About.license, destination: About.licenseFile)
            }
            VStack(spacing: 4) {
                Text("Credits").font(.subheadline.weight(.semibold)).subdued().accessibilityAddTraits(.isHeader)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                    ForEach(About.credits, id: \.self) { credit in
                        GridRow {
                            Link(credit.name, destination: credit.url)
                            Text(credit.license).subdued()
                        }
                    }
                }
                .font(.callout)
            }
        }
        .padding(28)
        .frame(width: 380)
    }
}

/// The App menu's About Daftar opens `AboutView` (the scene `about`),
/// with AppKit's title for it.
struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(CommandTable.mac("app.about").title(on: .mac)) { openWindow(id: "about") }
        }
    }
}
