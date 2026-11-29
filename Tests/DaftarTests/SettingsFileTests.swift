import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// The settings file is the person's too: an edit made outside the app is
/// never written over by the next change made in it.
@MainActor
@Suite struct SettingsFileTests {
    @Test func aChangeGoesOntoAnEditSavedInPlace() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "daftar-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "config.toml")
        let settings = AppSettings(url: url)
        let before = try String(contentsOf: url, encoding: .utf8)
        // Saved in place, as `>>` or nano does: the same file, longer.
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n# mine\n".utf8))
        try handle.close()
        settings.textSize = settings.textSize + 1
        let after = try String(contentsOf: url, encoding: .utf8)
        #expect(after.contains("# mine"))
        #expect(after != before)
        #expect(ConfigFile(text: after).int("appearance.text_size") == settings.textSize)
    }

    /// `window.restore_tabs`: in the template with its comment, on by
    /// default, read from the file, and a setting only the Mac has, so a
    /// vault holds it in `[macos.window]` and a change in the app goes there.
    @Test func restoreTabsIsASettingOnlyTheMacHas() throws {
        #expect(ConfigFile.template.contains("\n[window]\n"))
        #expect(ConfigFile(text: ConfigFile.template).bool("window.restore_tabs") == true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "daftar-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "config.toml")
        let settings = AppSettings(url: url)
        #expect(settings.restoreTabs)
        settings.restoreTabs = false
        #expect(ConfigFile(text: try String(contentsOf: url, encoding: .utf8)).bool("window.restore_tabs") == false)
        #expect(!AppSettings(url: url).restoreTabs)
        // A file from before the setting has no line for it: on.
        let older = folder.appending(path: "older/config.toml")
        try FileManager.default.createDirectory(at: older.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "[appearance]\ntext_size = 15\n".write(to: older, atomically: true, encoding: .utf8)
        #expect(AppSettings(url: older).restoreTabs)

        // A vault's value: taken from the Mac's own table, refused in the shared section.
        let own = ResolvedSettings.resolved(vault: "[macos.window]\nrestore_tabs = false\n", computer: "")
        #expect(own.bool("window.restore_tabs") == false && own.refused.isEmpty)
        let shared = ResolvedSettings.resolved(vault: "[window]\nrestore_tabs = false\n", computer: "")
        #expect(shared.bool("window.restore_tabs") == true && shared.refused == ["window.restore_tabs"])
        #expect(own.destination(of: "window.restore_tabs", value: .bool(true), writable: true) == .platform)
    }
}
