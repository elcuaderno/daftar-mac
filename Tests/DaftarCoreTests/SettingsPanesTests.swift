import Foundation
import Testing

@testable import DaftarCore

/// The Settings window's table against the settings file: a key of the
/// template has a control, or is named as the file's alone, with why.
@Suite struct SettingsPanesTests {
    @Test func everyKeyOfTheTemplateHasAControlOrIsTheFilesAlone() {
        #expect(SettingsPanes.missing(in: ConfigFile.template) == [])
        // A key a later change adds to the file and to nothing else is found.
        #expect(SettingsPanes.missing(in: ConfigFile.template + "\n[appearance]\nnew_thing = 1\n") == ["appearance.new_thing"])
        // A rule's keys cannot be named ahead, and are listed.
        #expect(SettingsPanes.missing(in: "[notifications.rules.diary]\nnote = \"Diary.md\"\nat = \"21:00\"\n") == [])
        #expect(SettingsPanes.missing(in: "[folders.\"Personal\"]\ndirection = \"rtl\"\n[tasks.statuses.review]\nsymbol = \"r\"\n") == [])
    }

    @Test func theTableNamesOnlyKeysTheFileHas() {
        let keys = Set(ConfigFile(text: ConfigFile.template).keys)
        // A control's key is in the template, but for the redesign's tables, which it shows commented out.
        for row in SettingsPanes.rows where row.kind == .control && !["sidebar.", "today."].contains(where: row.key.hasPrefix) {
            #expect(keys.contains(row.key), "\(row.key) has a control and no line in the template")
        }
        for key in SettingsPanes.fileOnly.keys { #expect(keys.contains(key), "\(key) is not in the template") }
        // Once each, and never both a row and the file's alone.
        #expect(Set(SettingsPanes.rows.map(\.key)).count == SettingsPanes.rows.count)
        #expect(SettingsPanes.rows.allSatisfy { SettingsPanes.fileOnly[$0.key] == nil })
    }

    @Test func theThreeMeasuresHaveAControl() {
        for key in ["appearance.text_width", "appearance.block_width", "appearance.reading_line"] {
            #expect(SettingsPanes.row(of: key)?.page == .appearance)
            #expect(SettingsPanes.row(of: key)?.section == "Text")
            #expect(ResolvedSettings.allowed[key] != nil)
        }
    }

    @Test func everyPageHasItsSectionsUnderAHeader() {
        for page in SettingsPanes.Page.allCases {
            #expect(!SettingsPanes.sections(of: page).isEmpty, "\(page) has no setting")
            #expect(!page.title.isEmpty && !page.symbol.isEmpty)
        }
        #expect(SettingsPanes.sections(of: .general) == ["Window", "Keyboard", "This Mac"])
        #expect(SettingsPanes.sections(of: .reading) == ["Notes", "Export as PDF"])
        #expect(SettingsPanes.sections(of: .editor) == ["Writing", "Modes", "Neovim"])
        #expect(SettingsPanes.sections(of: .tasks) == ["Tasks", "Today", "Areas", "Work", "Digest", "Job search"])
        // Neovim's own rows are under Neovim, with its switch first.
        let neovim = SettingsPanes.rows.filter { $0.section == "Neovim" }.map(\.key)
        #expect(neovim.first == "editor.vim_mode")
        #expect(neovim.contains("editor.animate_cursor") && neovim.contains("editor.nvim_config"))
    }

    @Test func aStepperOverOffOrARange() {
        // The text's width: the whole window, then 20 to 60 em.
        #expect(SettingsPanes.stepped(0, up: true, lowest: 20, highest: 60) == 20)
        #expect(SettingsPanes.stepped(20, up: false, lowest: 20, highest: 60) == 0)
        #expect(SettingsPanes.stepped(0, up: false, lowest: 20, highest: 60) == 0)
        #expect(SettingsPanes.stepped(35, up: true, lowest: 20, highest: 60) == 36)
        #expect(SettingsPanes.stepped(35, up: false, lowest: 20, highest: 60) == 34)
        #expect(SettingsPanes.stepped(60, up: true, lowest: 20, highest: 60) == 60)
        // A value the file gave outside the control's range is never pulled into it by a press the other way.
        #expect(SettingsPanes.stepped(80, up: true, lowest: 20, highest: 60) == 80)
        #expect(SettingsPanes.stepped(80, up: false, lowest: 20, highest: 60) == 79)
        #expect(SettingsPanes.stepped(10, up: true, lowest: 20, highest: 60) == 20)
        #expect(SettingsPanes.stepped(10, up: false, lowest: 20, highest: 60) == 0)
        // By a step: to the next multiple, and to the end.
        #expect(SettingsPanes.stepped(60, up: true, lowest: 40, highest: 120, step: 5) == 65)
        #expect(SettingsPanes.stepped(62, up: true, lowest: 40, highest: 120, step: 5) == 65)
        #expect(SettingsPanes.stepped(62, up: false, lowest: 40, highest: 120, step: 5) == 60)
        #expect(SettingsPanes.stepped(18, up: true, lowest: 6, highest: 100, step: 6) == 24)
        #expect(SettingsPanes.stepped(18, up: false, lowest: 6, highest: 100, step: 6) == 12)
        #expect(SettingsPanes.stepped(96, up: true, lowest: 6, highest: 100, step: 6) == 100)
        #expect(SettingsPanes.stepped(100, up: false, lowest: 6, highest: 100, step: 6) == 96)
        #expect(SettingsPanes.stepped(6, up: false, lowest: 6, highest: 100, step: 6) == 0)
    }
}
