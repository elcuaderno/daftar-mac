import Foundation
import Testing

@testable import DaftarCore

/// Tabs on notes of the same name say which folder each is in.
@Suite struct TabTitlesTests {
    @Test func aTitleNoOtherTabHasStaysAsItIs() {
        let paths = ["Tasks/Personal.md", "Learning/Go/Go.md", "Scratchpad.md"]
        #expect(TabTitles.folders(paths) == [nil, nil, nil])
        #expect(TabTitles.disambiguated(paths) == ["Personal", "Go", "Scratchpad"])
        #expect(TabTitles.disambiguated([]) == [])
    }

    @Test func twoNotesOfOneNameSayTheirFolders() {
        let paths = ["Companies/Baly/CLAUDE.md", "Learning/CLAUDE.md", "Tasks/Work.md"]
        #expect(TabTitles.folders(paths) == ["Baly", "Learning", nil])
        #expect(TabTitles.disambiguated(paths) == ["CLAUDE — Baly", "CLAUDE — Learning", "Work"])
    }

    @Test func theNearestFolderThatDiffersIsSaid() {
        // Each company has a `Tools/Tools.md`: the folder right above is the same for all.
        let paths = ["Companies/Baly/Tools/Tools.md", "Companies/Snapp/Tools/Tools.md", "Tools/Tools.md"]
        #expect(TabTitles.disambiguated(paths) == ["Tools — Baly", "Tools — Snapp", "Tools — Tools"])
        // Three at different depths, two under folders of one name.
        let deep = ["A/X/Note.md", "B/X/Note.md", "A/Y/Note.md"]
        #expect(TabTitles.folders(deep) == ["A", "B", "Y"])
    }

    @Test func aNoteAtTheTopHasNoFolderToSay() {
        let paths = ["CLAUDE.md", "Learning/CLAUDE.md"]
        #expect(TabTitles.disambiguated(paths) == ["CLAUDE", "CLAUDE — Learning"])
    }

    @Test func aPageAndTheHomePageHaveNoNote() {
        // A page or the home page is nil: it shares no title, and none is made for it.
        let paths: [String?] = [nil, "Baly/Tools.md", nil, "Snapp/Tools.md"]
        #expect(TabTitles.folders(paths) == [nil, "Baly", nil, "Snapp"])
        #expect(TabTitles.disambiguated(paths) == ["", "Tools — Baly", "", "Tools — Snapp"])
    }

    @Test func twoTabsOnTheSameNoteAreNotToldApart() {
        let paths = ["Baly/Tools.md", "Baly/Tools.md"]
        #expect(TabTitles.folders(paths) == [nil, nil])
        // With a third elsewhere, both say the same folder: they are the same note.
        #expect(TabTitles.disambiguated(paths + ["Snapp/Tools.md"]) == ["Tools — Baly", "Tools — Baly", "Tools — Snapp"])
    }

    @Test func aTitleIsComparedAsItIsShown() {
        // A note and a picture of one name are told apart by title, as a tab shows them.
        let paths = ["Notes/Plan.md", "Work/Plan.md", "Work/Plan.canvas"]
        let titles = paths.map(Vault.title(of:))
        let folders = TabTitles.folders(paths)
        for (place, title) in titles.enumerated() where titles.filter({ $0 == title }).count > 1 {
            #expect(folders[place] != nil)
        }
    }
}
