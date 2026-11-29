import AppKit
import SwiftUI
import Testing

@testable import DaftarUI

/// What answers the pointer: a row's fill, a card's edge, and a list's
/// selection that follows the pointer except right after a key.
@MainActor
@Suite(.serialized) struct HoverTests {
    @Test func aRowLightsOnlyUnderThePointerAndMoreWithIncreaseContrast() {
        #expect(HoverStyle.opacity(hovering: false, contrast: false) == 0)
        #expect(HoverStyle.opacity(hovering: false, contrast: true) == 0)
        #expect(HoverStyle.opacity(hovering: true, contrast: false) == 0.08)
        #expect(HoverStyle.opacity(hovering: true, contrast: true) > HoverStyle.opacity(hovering: true, contrast: false))
        // A card's edge is there at rest and never fainter under the pointer.
        #expect(HoverStyle.border(hovering: false, contrast: false) == 0.06)
        #expect(HoverStyle.border(hovering: true, contrast: false) == 0.18)
        #expect(HoverStyle.border(hovering: true, contrast: true) > 0.18)
        #expect(HoverStyle.border(hovering: false, contrast: false, rest: 0.25) == 0.25)
        #expect(HoverStyle.border(hovering: true, contrast: false, rest: 0.25) == 0.25)
        #expect(HoverStyle.border(hovering: true, contrast: true, rest: 0.25) > 0.25)
    }

    @Test func thePointerIsNotHeardRightAfterAKey() {
        let keys = HoverKeys()
        #expect(keys.hears(at: 10))
        keys.pressed(at: 10)
        #expect(!keys.hears(at: 10))
        #expect(!keys.hears(at: 10.1))
        #expect(keys.hears(at: 10 + HoverKeys.grace))
        keys.pressed(at: 11)
        #expect(!keys.hears(at: 11.05))
        #expect(keys.hears(at: 12))
    }

    func row(forced: Bool, on: Bool = true, enabled: Bool = true) -> some View {
        Text("Scratchpad").padding(.horizontal, 8).padding(.vertical, 5)
            .frame(width: 160, alignment: .leading)
            .hoverHighlight(on: on, forced: forced)
            .disabled(!enabled)
    }

    func card(forced: Bool) -> some View {
        Text("Acme").padding(10).frame(width: 160, alignment: .leading)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .hoverBorder(RoundedRectangle(cornerRadius: 11, style: .continuous), forced: forced)
    }

    @Test func aRowUnderThePointerIsDrawnDarkerAndOneThatIsOffIsNot() async throws {
        let size = CGSize(width: 200, height: 60)
        let rest = try await OffScreen.draw(row(forced: false), size: size, wait: 400, named: "hover-row-rest")
        let lit = try await OffScreen.draw(row(forced: true), size: size, wait: 400, named: "hover-row-lit")
        let off = try await OffScreen.draw(row(forced: true, on: false), size: size, wait: 400)
        let disabled = try await OffScreen.draw(row(forced: true, enabled: false), size: size, wait: 400)
        // Inside the row, away from its letters.
        func fill(_ bitmap: NSBitmapImageRep) throws -> CGFloat {
            try #require(OffScreen.color(bitmap, x: 170, y: 30, of: size)).alphaComponent
        }
        #expect(try fill(rest) < 0.01)
        #expect(try fill(lit) > 0.04)
        #expect(try fill(off) < 0.01)
        #expect(try fill(disabled) < 0.01)
        // Outside the row nothing is drawn.
        #expect(try #require(OffScreen.color(lit, x: 10, y: 30, of: size)).alphaComponent < 0.01)
    }

    @Test func aCardUnderThePointerKeepsItsColourAndGetsAStrongerEdge() async throws {
        let size = CGSize(width: 200, height: 80)
        let rest = try await OffScreen.draw(card(forced: false), size: size, wait: 400, named: "hover-card-rest")
        let lit = try await OffScreen.draw(card(forced: true), size: size, wait: 400, named: "hover-card-lit")
        // The panel's own colour, in the card's middle, is the same.
        let inside = try #require(OffScreen.color(rest, x: 150, y: 40, of: size))
        let insideLit = try #require(OffScreen.color(lit, x: 150, y: 40, of: size))
        #expect(abs(inside.redComponent - insideLit.redComponent) < 0.01 && abs(inside.blueComponent - insideLit.blueComponent) < 0.01)
        // The edge, at the middle of the card's left side, is not.
        var differs = false
        for x in stride(from: CGFloat(19), through: 22, by: 0.5) {
            let a = try #require(OffScreen.color(rest, x: x, y: 40, of: size)), b = try #require(OffScreen.color(lit, x: x, y: 40, of: size))
            if abs(a.redComponent - b.redComponent) > 0.03 || abs(a.alphaComponent - b.alphaComponent) > 0.03 { differs = true }
        }
        #expect(differs)
    }
}
