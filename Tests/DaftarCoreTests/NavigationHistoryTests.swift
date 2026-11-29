import Foundation
import Testing

@testable import DaftarCore

/// Back and Forward, as a browser keeps them.
@Suite struct NavigationHistoryTests {
    private func history(_ stops: String...) -> NavigationHistory<String> {
        var history = NavigationHistory<String>()
        for stop in stops { history.visit(stop) }
        return history
    }

    @Test func aVisitAddsAStopAndBackAndForwardMoveAmongThem() {
        var history = history("A", "B", "Today")
        #expect(history.current == "Today")
        #expect(history.backList == ["B", "A"] && history.forwardList.isEmpty)
        #expect(history.canGoBack && !history.canGoForward)
        // Back over a page is the note before it, not the one before that.
        #expect(history.back() == "B")
        #expect(history.back() == "A")
        #expect(history.back() == nil && history.current == "A")
        #expect(!history.canGoBack && history.forwardList == ["B", "Today"])
        #expect(history.forward() == "B")
        #expect(history.forward() == "Today")
        #expect(history.forward() == nil && history.current == "Today")
    }

    @Test func anEmptyHistoryHasNowhereToGo() {
        var history = NavigationHistory<String>()
        #expect(history.isEmpty && history.current == nil)
        #expect(!history.canGoBack && !history.canGoForward)
        #expect(history.backList.isEmpty && history.forwardList.isEmpty)
        #expect(history.back() == nil && history.forward() == nil)
        #expect(history.jump(toBack: 0) == nil && history.jump(toForward: 0) == nil)
        history.remove { _ in true }
        history.rename { $0 }
        history.forgetFirst()
        #expect(history.isEmpty)
        history.replace("Home")
        #expect(history.current == "Home" && !history.canGoBack)
        #expect(NavigationHistory("Home") == history)
    }

    @Test func aVisitAfterBackCutsWhatWasAhead() {
        var history = history("A", "B", "C")
        history.back()
        history.back()
        history.visit("D")
        #expect(history.entries == ["A", "D"] && history.current == "D")
        #expect(!history.canGoForward)
    }

    @Test func theStopOnScreenIsNeverVisitedTwiceInARow() {
        var history = history("A", "B")
        history.visit("B")
        #expect(history.entries == ["A", "B"])
        // Not a visit: what is ahead stays.
        history.back()
        history.visit("A")
        #expect(history.forwardList == ["B"])
    }

    /// Equal by name, with a place that is not compared: a note at another heading.
    private struct Stop: Equatable {
        var name: String
        var place = 0
        static func == (a: Stop, b: Stop) -> Bool { a.name == b.name }
    }

    @Test func aVisitOfTheSameStopKeepsItsNewerValue() {
        var history = NavigationHistory(Stop(name: "A"))
        history.visit(Stop(name: "A", place: 7))
        #expect(history.entries.count == 1 && history.current?.place == 7)
    }

    @Test func aJumpGoesStraightToAStopOfTheList() {
        var history = history("A", "B", "C", "D", "E")
        // The list is the nearest first: 0 is Back itself.
        #expect(history.jump(toBack: 2) == "B")
        #expect(history.backList == ["A"] && history.forwardList == ["C", "D", "E"])
        #expect(history.jump(toForward: 1) == "D")
        #expect(history.backList == ["C", "B", "A"] && history.forwardList == ["E"])
        // A place that is not there changes nothing.
        #expect(history.jump(toBack: 3) == nil && history.jump(toBack: -1) == nil)
        #expect(history.jump(toForward: 1) == nil && history.jump(toForward: -1) == nil)
        #expect(history.current == "D")
    }

    @Test func aMovedNoteKeepsItsPlaceUnderItsNewName() {
        var history = history("A", "B", "C")
        history.back()
        history.rename { $0 == "A" ? "Folder/A" : $0 }
        #expect(history.entries == ["Folder/A", "B", "C"] && history.current == "B")
        // Two stops that became the same one are one stop.
        history.rename { $0 == "C" ? "B" : $0 }
        #expect(history.entries == ["Folder/A", "B"] && history.current == "B")
        #expect(!history.canGoForward)
    }

    @Test func aDeletedNoteLeavesTheHistory() {
        var history = history("A", "B", "A", "C")
        history.remove { $0 == "B" }
        // The two visits of A around it are one stop now.
        #expect(history.entries == ["A", "C"] && history.current == "C")
        // The stop on screen went: the one before it is the place.
        history.remove { $0 == "C" }
        #expect(history.entries == ["A"] && history.current == "A")
        // With none before it, the first after.
        var other = self.history("X", "Y", "Z")
        other.jump(toBack: 1)
        other.remove { $0 == "X" }
        #expect(other.entries == ["Y", "Z"] && other.current == "Y")
        other.remove { _ in true }
        #expect(other.isEmpty && other.current == nil && !other.canGoBack && !other.canGoForward)
    }

    @Test func theStopOnScreenCanBeReplaced() {
        var history = history("Home", "A", "B")
        history.back()
        history.replace("Home")
        // Home twice in a row is one stop, and it is still the place.
        #expect(history.entries == ["Home", "B"] && history.current == "Home")
        #expect(history.forwardList == ["B"])
    }

    @Test func onlyTheNewestStopsAreKept() {
        var history = NavigationHistory<Int>()
        for stop in 0..<250 { history.visit(stop) }
        #expect(history.entries.count == NavigationHistory<Int>.limit)
        #expect(history.entries.first == 150 && history.current == 249)
        #expect(history.backList.count == 99 && history.backList.first == 248)
    }

    @Test func aTabMadeOnANoteForgetsTheHomePageItStartedWith() {
        var history = NavigationHistory("Home")
        history.forgetFirst()
        #expect(history.entries == ["Home"])
        history.visit("A")
        history.visit("Today")
        history.forgetFirst()
        #expect(history.entries == ["A", "Today"] && history.current == "Today")
    }

    /// Random walks from a fixed seed: the place is always a stop, and no
    /// two neighbours are equal.
    @Test func itHoldsThroughRandomWalks() {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next(_ below: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(below))
        }
        var history = NavigationHistory<Int>()
        for _ in 0..<20_000 {
            switch next(8) {
            case 0, 1, 2: history.visit(next(6))
            case 3: history.back()
            case 4: history.forward()
            case 5: history.jump(toBack: next(4))
            case 6:
                let gone = next(6)
                history.remove { $0 == gone }
            default:
                let from = next(6)
                let to = next(6)
                history.rename { $0 == from ? to : $0 }
            }
            #expect(history.isEmpty ? history.index == 0 : history.entries.indices.contains(history.index))
            #expect(zip(history.entries, history.entries.dropFirst()).allSatisfy { $0 != $1 })
            #expect(history.backList.count + history.forwardList.count + (history.isEmpty ? 0 : 1) == history.entries.count)
        }
    }
}
