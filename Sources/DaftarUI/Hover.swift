import SwiftUI

/// How much a thing under the pointer lights: one answer for every row and
/// card, so the pointer tells a control from text the same way everywhere.
enum HoverStyle {
    /// The fill behind a row under the pointer, as a share of the tint.
    static func opacity(hovering: Bool, contrast: Bool) -> Double {
        hovering ? (contrast ? 0.14 : 0.08) : 0
    }

    /// The edge of a card: a card keeps its panel's colour, so its hairline answers the pointer.
    static func border(hovering: Bool, contrast: Bool, rest: Double = 0.06) -> Double {
        hovering ? max(rest, contrast ? 0.34 : 0.18) : rest
    }

    /// The fade, in seconds; none with Reduce Motion.
    static let duration = 0.12
}

/// The keys of a list the arrows move in, as the pointer has to know them: a
/// list that scrolls under a resting pointer sends hover events of its own,
/// and they must not take the selection from the arrow that scrolled it.
@MainActor
final class HoverKeys {
    /// How long after a key the pointer is not heard, in seconds.
    static let grace: TimeInterval = 0.15
    private(set) var last: TimeInterval?

    init() {}

    /// A key moved the selection now.
    func pressed(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) { last = time }

    /// Whether a hover at [time] may move the selection.
    func hears(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard let last else { return true }
        return time - last >= Self.grace
    }
}

private struct HoverHighlight<S: Shape>: ViewModifier {
    var shape: S
    var tint: Color
    var on: Bool
    /// A test's answer in place of the pointer's.
    var forced: Bool?
    @ViewState private var hover = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        let lit = (forced ?? hover) && on && enabled
        content
            .background(tint.opacity(HoverStyle.opacity(hovering: lit, contrast: contrast == .increased)), in: shape)
            .motionAnimation(.easeOut(duration: HoverStyle.duration), value: lit)
            .onHover { hover = $0 }
    }
}

private struct HoverBorder<S: InsettableShape>: ViewModifier {
    var shape: S
    var tint: Color
    var rest: Double
    var forced: Bool?
    @ViewState private var hover = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        let lit = (forced ?? hover) && enabled
        content
            .overlay(shape.strokeBorder(tint.opacity(HoverStyle.border(hovering: lit, contrast: contrast == .increased, rest: rest))))
            .motionAnimation(.easeOut(duration: HoverStyle.duration), value: lit)
            .onHover { hover = $0 }
    }
}

private struct HoverSelects<Value: Equatable>: ViewModifier {
    var value: Value
    @Binding var selected: Value
    var keys: HoverKeys?

    func body(content: Content) -> some View {
        content.onHover { inside in
            guard inside, selected != value, keys?.hears() ?? true else { return }
            selected = value
        }
    }
}

extension View {
    /// A row that acts on a click lights under the pointer: [tint] behind it
    /// in [shape]. The hover flag is the modifier's own, so a row in a lazy
    /// list never redraws its list. [on] false leaves it dark (a row that is
    /// already the chosen one), as a disabled row always is.
    func hoverHighlight<S: Shape>(_ shape: S = RoundedRectangle(cornerRadius: 8, style: .continuous), tint: Color = .primary, on: Bool = true, forced: Bool? = nil) -> some View {
        modifier(HoverHighlight(shape: shape, tint: tint, on: on, forced: forced))
    }

    /// A card that acts on a click: its hairline, [rest] of [tint] at rest,
    /// grows under the pointer, and the card's own colour stays.
    func hoverBorder<S: InsettableShape>(_ shape: S, tint: Color = .primary, rest: Double = 0.06, forced: Bool? = nil) -> some View {
        modifier(HoverBorder(shape: shape, tint: tint, rest: rest, forced: forced))
    }

    /// A row of a list the arrows move in: the pointer over it moves the
    /// same selection, except for a moment after a key ([keys], which the
    /// list's key handlers tell of each press).
    func hoverSelects<Value: Equatable>(_ value: Value, in selected: Binding<Value>, keys: HoverKeys? = nil) -> some View {
        modifier(HoverSelects(value: value, selected: selected, keys: keys))
    }
}
