import AppKit
import Combine
import DaftarCore
import SwiftUI

/// What a window shows with no vault open: the first run, and a start whose
/// vault is not there (a disk that is not connected). It says what a vault
/// is, lists the vaults this Mac knows, and takes a folder dropped on it.
struct WelcomeView: View {
    @Environment(VaultStore.self) private var store
    /// A folder is held over the page.
    @ViewState private var targeted = false
    /// Counts the times the folders were looked at again: a disk connected,
    /// or the app back in front, can bring a missing vault back.
    @ViewState private var looked = 0

    /// The vault the settings name whose folder is not there now: its name
    /// and its folder as a person writes it. Nil with no vault named, or
    /// with one that is there.
    nonisolated static func gone(_ path: String?, exists: (String) -> Bool = folderExists) -> (name: String, folder: String)? {
        guard let path, !path.isEmpty, !exists(path) else { return nil }
        return ((path as NSString).lastPathComponent, (path as NSString).abbreviatingWithTildeInPath)
    }

    nonisolated static func folderExists(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The folder among what was dropped: the first that is a folder on
    /// this Mac. A note, a picture or a web address opens no vault.
    nonisolated static func folder(in dropped: [URL]) -> URL? {
        dropped.first { $0.isFileURL && folderExists($0.path) }
    }

    /// When a missing folder may have come back.
    static let folderNews: AnyPublisher<Notification, Never> = {
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
            .eraseToAnyPublisher()
    }()

    var body: some View {
        // Read so the folders are looked at again on the news of `folderNews`.
        let _ = looked
        let vaults = store.listedVaults
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            Text("Daftar").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            if let gone = Self.gone(store.settings.vaultPath) {
                Label("Your vault \(gone.name) is not at \(gone.folder) now. Connect its disk or choose another.", systemImage: "externaldrive.badge.questionmark")
                    .font(.callout)
                    .foregroundStyle(Palette.red)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 420)
            } else {
                Text("Open the folder of your notes. The app reads it where it is, and changes only what you change.")
                    .multilineTextAlignment(.center).frame(maxWidth: 380).foregroundStyle(.secondary)
            }
            Button("Open Vault…") { chooseVault(store) }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
            if !vaults.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recent vaults")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(vaults) { vault in
                        WelcomeVaultRow(vault: vault) { store.open(URL(filePath: vault.path)) }
                    }
                }
                .frame(maxWidth: 420)
                .padding(.top, 8)
            }
            Text("Any folder of Markdown notes works. With Git, Daftar also syncs it. You can drop a folder here.")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if targeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(16)
                    .accessibilityHidden(true)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let folder = Self.folder(in: urls) else { return false }
            store.open(folder)
            return true
        } isTargeted: {
            targeted = $0
        }
        .onReceive(Self.folderNews) { _ in looked += 1 }
    }
}

/// A vault this Mac knows, on the welcome page: its name and its folder, a
/// press opening it. One whose folder is not there says so and is off.
struct WelcomeVaultRow: View {
    var vault: VaultStore.ListedVault
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: vault.missing ? "questionmark.folder" : "folder")
                    .foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(vault.name)
                    Text(vault.missing ? "\(vault.folder) · missing" : vault.folder)
                        .font(.caption).foregroundStyle(vault.missing ? Palette.red : .secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .hoverHighlight(on: !vault.missing)
        }
        .buttonStyle(.plain)
        .disabled(vault.missing)
        .help(vault.missing ? "The folder is not there now; it may be on a disk that is not connected" : "Open this vault")
        .accessibilityLabel(vault.missing ? "\(vault.name), missing" : "\(vault.name), \(vault.folder)")
    }
}
