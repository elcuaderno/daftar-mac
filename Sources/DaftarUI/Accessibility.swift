import AppKit
import SwiftUI

/// Reduce Motion: an animation the person asked not to see is none.
@MainActor
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// [animation], or nil with Reduce Motion on.
    static func animation(_ animation: Animation?) -> Animation? { reduced ? nil : animation }
}

/// `withAnimation` that keeps to Reduce Motion.
@MainActor
func withMotion<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.animation(animation), body)
}

/// `.animation(_:value:)` that keeps to Reduce Motion.
private struct MotionAnimation<Value: Equatable>: ViewModifier {
    var animation: Animation?
    var value: Value
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content.animation(reduce ? nil : animation, value: value)
    }
}

/// The faint grey of a hint, the secondary grey with Increase Contrast.
private struct Faint: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.foregroundStyle(contrast == .increased ? Palette.secondaryText : Palette.faintText)
    }
}

/// Secondary text on a page, the text's own colour with Increase Contrast.
private struct Subdued: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.foregroundStyle(contrast == .increased ? Color.primary : Palette.secondaryText)
    }
}

extension View {
    func motionAnimation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(MotionAnimation(animation: animation, value: value))
    }

    /// A hint's grey (`Palette.faintText`), darker with Increase Contrast.
    /// Not for a row of a list that selects: a fixed colour does not turn
    /// white on the selection, so a sidebar row keeps `.secondary`.
    func faint() -> some View { modifier(Faint()) }

    /// Secondary text that reads (`Palette.secondaryText`), in place of
    /// `.foregroundStyle(.secondary)` on pages, cards and Settings; not on a
    /// row of a list that selects, which keeps `.secondary`.
    func subdued() -> some View { modifier(Subdued()) }

    /// A row of an icon-free list that acts as a button: one element with
    /// [label], the button trait, selected when [selected], and [action]
    /// as its press, for a row drawn with `onTapGesture`.
    func accessibilityRow(_ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }
}

/// Says [text] with VoiceOver, for a change no focus move shows: a notice,
/// a copied link, an error in a panel.
@MainActor
func announce(_ text: String) {
    guard !text.isEmpty else { return }
    NSAccessibility.post(
        element: NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp as Any, notification: .announcementRequested,
        userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}
