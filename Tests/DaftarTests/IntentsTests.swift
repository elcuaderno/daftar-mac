import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// The actions of Shortcuts and Spotlight (`Intents.swift`).
@MainActor
struct IntentsTests {
    /// Every place an action opens is a link the Mac answers, and built:
    /// never the "not built yet" notice that sends to Today.
    @Test func everyPlaceIsALinkTheMacHasBuilt() throws {
        for place in DaftarPlace.allCases {
            let destination = try #require(Destination(id: place.rawValue), "\(place.rawValue)")
            #expect(destination.isBuilt(on: .mac, CommandTable.shipped) == true, "\(place.rawValue)")
            #expect(DaftarPlace.caseDisplayRepresentations[place] != nil, "\(place.rawValue)")
        }
    }

    /// Add Task reads its words as Today's quick add does.
    @Test func aTaskIsReadAsQuickAddReadsIt() throws {
        let fields = try #require(TaskLists.quickTask("Call the bank", today: Day(year: 2026, month: 12, day: 2)))
        let line = try #require(TaskLine.written(fields))
        #expect(line.hasPrefix("- [ ] Call the bank"))
    }

    /// An inbox line from words is a list item; nothing is no line.
    @Test func anInboxLineIsAListItem() {
        #expect(SendToDaftar.scratchpadLine(text: "Buy bread", url: nil) == "- Buy bread")
        #expect(SendToDaftar.scratchpadLine(text: "  ", url: nil) == nil)
    }
}
