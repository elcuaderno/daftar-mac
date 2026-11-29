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
