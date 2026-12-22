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

    /// A card or a tile that opens something: [action] on a click, and on
    /// Return when Tab reached it. VoiceOver's press is the view's own.
    func cardPress(_ action: @escaping () -> Void) -> some View { modifier(CardPress(action: action)) }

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

private struct CardPress: ViewModifier {
    var action: () -> Void
    @Environment(\.cardFocus) private var focus

    func body(content: Content) -> some View {
        content
            .onTapGesture(perform: action)
            .focusable(interactions: focus)
            .onKeyPress(.return) {
                action()
                return .handled
            }
    }
}

/// How a card takes the keys: as a button does, so Tab reaches it with the
/// system's Keyboard Navigation on. A test, which cannot turn that on, has `.automatic`.
private struct CardFocusKey: EnvironmentKey {
    static let defaultValue = FocusInteractions.activate
}

extension EnvironmentValues {
    var cardFocus: FocusInteractions {
        get { self[CardFocusKey.self] }
        set { self[CardFocusKey.self] = newValue }
    }
}

/// Says what a list over the editor shows: the keys stay in the text, so no
/// focus moves to the list and VoiceOver would say nothing of it. The list
/// is said with its rows when it opens, and its chosen row when that
/// changes, a moment later, so a run of keys says only where it stopped.
@MainActor
final class ListSpeaker {
    /// How the words are said; a test keeps them.
    var say: @MainActor (String) -> Void = announce
    static let pause = Duration.milliseconds(200)

    private var opened = false
    private var chosen: String?
    private var waiting: Task<Void, Never>?

    /// The list [name] shows [rows] rows, with the one at [index], [words],
    /// chosen; nil while none is.
    func shows(_ name: String, rows: Int, chosen words: String?, at index: Int) {
        guard !opened || words != chosen else { return }
        var parts: [String] = []
        if !opened { parts.append("\(name), \(rows) \(rows == 1 ? "row" : "rows")") }
        if let words { parts.append("\(words), \(index + 1) of \(rows)") }
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            // Said, not only shown: a choice made before that is said with the opening.
            opened = true
            chosen = words
            if !parts.isEmpty { say(parts.joined(separator: ". ")) }
        }
    }

    /// The list closed: nothing more is said of it.
    func closes() {
        waiting?.cancel()
        waiting = nil
        opened = false
        chosen = nil
    }
}

/// One row of a list the editor draws by hand, made only when an assistive
/// app asks for the list's rows. Its press is a click on the row.
final class DrawnRow: NSAccessibilityElement {
    private let press: (() -> Void)?

    /// The row at [frame] of [list], which says [label].
    @MainActor
    init(_ label: String, in list: NSView, frame: NSRect, selected: Bool, press: (() -> Void)? = nil) {
        self.press = press
        super.init()
        setAccessibilityRole(press == nil ? .staticText : .button)
        setAccessibilityLabel(label)
        setAccessibilityParent(list)
        setAccessibilitySelected(selected)
        // A row scrolled out of the list has no place on the screen.
        let seen = frame.intersection(list.bounds)
        setAccessibilityFrame(seen.isNull ? .zero : NSAccessibility.screenRect(fromView: list, rect: seen))
    }

    override func accessibilityPerformPress() -> Bool {
        press?()
        return press != nil
    }
}
