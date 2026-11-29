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

    /// The reader's and the editor's measure, which the window had no control for.
    @Test func theThreeMeasuresAreWrittenAndClamped() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "daftar-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "config.toml")
        let settings = AppSettings(url: url)
        #expect(settings.textWidth == 35 && settings.blockWidth == 60 && settings.readingLine == 18)
        #expect(ReadingSettings.textWidthTitle(settings.textWidth) == "Text width: 35 em")
        // The window's steppers: off, then a range.
        settings.textWidth = SettingsPanes.stepped(20, up: false, lowest: 20, highest: 60)
        settings.blockWidth = SettingsPanes.stepped(settings.blockWidth, up: true, lowest: 40, highest: 120, step: 5)
        settings.readingLine = SettingsPanes.stepped(settings.readingLine, up: true, lowest: 6, highest: 100, step: 6)
        var text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("\ntext_width = 0\n"))
        #expect(text.contains("\nblock_width = 65\n"))
        #expect(text.contains("\nreading_line = 24\n"))
        #expect(ReadingSettings.textWidthTitle(settings.textWidth) == "Text width: the whole window")
        #expect(ReadingSettings.blockWidthTitle(0) == "Wide blocks: as wide as the text")
        #expect(ReadingSettings.readingLineTitle(0) == "Reading line: off")
        // Each on its own line: the comments above them are the person's still.
        #expect(text.contains("# of the text size: 35 is about 70 letters in SF Pro. 0 is the whole window."))
        // A value written by hand out of range is read as the nearest the app takes.
        text = text.replacingOccurrences(of: "reading_line = 24", with: "reading_line = 400")
            .replacingOccurrences(of: "text_width = 0", with: "text_width = -5")
            .replacingOccurrences(of: "block_width = 65", with: "block_width = -1")
        try Data(text.utf8).write(to: url, options: .atomic)
        let again = AppSettings(url: url)
        #expect(again.readingLine == 100)
        #expect(again.textWidth == 0)
        #expect(again.blockWidth == 0)
        // Reading wrote nothing: the file is the person's.
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
    }

    /// WakaTime's program, which had a line in the file and no control: this Mac's alone.
    @Test func wakatimesProgramIsWrittenToThisMac() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "daftar-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "config.toml")
        let settings = AppSettings(url: url)
        settings.wakatimeCLI = "/opt/homebrew/bin/wakatime-cli"
        #expect(ConfigFile(text: try String(contentsOf: url, encoding: .utf8)).string("wakatime.cli") == "/opt/homebrew/bin/wakatime-cli")
        #expect(!ResolvedSettings.mayBeInVault("wakatime.cli"))
    }
}
