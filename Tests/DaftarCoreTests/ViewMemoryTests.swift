import Foundation
import Testing

@testable import DaftarCore

/// How the views were left, as the state file has it.
@Suite struct ViewMemoryTests {
    @Test func whatIsKeptComesBackTheSame() {
        var memory = ViewMemory()
        memory.inspector = false
        memory.jobClosed = true
        memory.sidebarTagsOpen = true
        memory.sidebarUpdatedOpen = false
        memory.problems = .errors
        #expect(ViewMemory(data: memory.data) == memory)
        // Written twice, the file is the same bytes.
        #expect(ViewMemory(data: memory.data).data == memory.data)
        #expect(ViewMemory(data: ViewMemory().data) == ViewMemory())
    }

    @Test func theDefaultsAreTheViewsOfANewVault() {
        let memory = ViewMemory()
        #expect(memory.inspector && !memory.jobClosed && !memory.sidebarTagsOpen && memory.sidebarUpdatedOpen)
        #expect(memory.problems == .all)
    }

    @Test func aFileThatCannotBeReadIsTheDefaults() {
        for text in ["", "{", "[]", "null", "\"inspector\"", "{\"inspector\": }", "\u{0}\u{1}"] {
            #expect(ViewMemory(data: Data(text.utf8)) == ViewMemory(), "\(text)")
        }
        #expect(ViewMemory(data: Data([0xff, 0xfe, 0x00])) == ViewMemory())
    }

    @Test func anUnknownKeyIsLeftOutAndAWrongValueIsItsDefault() {
        let text = #"{"inspector": false, "board_grouping": "project", "later": {"a": [1]}, "job_closed": "yes", "sidebar_tags_open": 1, "problems_filter": "loud"}"#
        let memory = ViewMemory(data: Data(text.utf8))
        #expect(!memory.inspector)
        // "yes" and 1 are no answer to open or shut.
        #expect(!memory.jobClosed)
        #expect(!memory.sidebarTagsOpen)
        #expect(memory.sidebarUpdatedOpen)
        #expect(memory.problems == .all)
        #expect(!String(decoding: memory.data, as: UTF8.self).contains("board_grouping"))
    }

    @Test func aFilterNameNoFilterHasIsAll() {
        var memory = ViewMemory()
        memory.problemsFilter = "loud"
        #expect(memory.problems == .all)
        #expect(ViewMemory(data: memory.data).problemsFilter == "all")
        let kept = ViewMemory(data: Data(#"{"problems_filter": "warnings"}"#.utf8))
        #expect(kept.problems == .warnings)
    }
}
