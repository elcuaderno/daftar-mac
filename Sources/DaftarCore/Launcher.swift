import Foundation

/// The rules of the panel ⌘P and ⇧⌘P open: what its text asks for, where
/// Return opens a note, and what it lists before anything is typed.
public enum Launcher {
    /// What the panel lists.
    public enum Mode: Sendable, Hashable {
        /// Files by name or path, and `Note#Heading`.
        case files
        /// The commands, by name.
        case commands
    }

    /// The panel's text read: a `>` as its first letter asks for the
    /// commands, and the words after it are what to find among them. The
    /// command palette lists the commands whatever is typed, so a `>`
    /// there is a letter like any other.
    public static func read(_ text: String, palette: Bool = false) -> (mode: Mode, query: String) {
        if palette { return (.commands, text) }
        guard text.hasPrefix(">") else { return (.files, text) }
        return (.commands, String(text.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    /// Where Return opens the chosen note.
    public enum Destination: Sendable, Hashable {
        /// The pane that has the focus.
        case here
        /// A new tab of the window.
        case newTab
        /// The other pane, made when the window has one.
        case otherPane
    }

    /// Return opens here, ⌘Return in a new tab, ⌥Return in the other
    /// pane. With both held, ⌘ wins.
    public static func destination(command: Bool, option: Bool) -> Destination {
        command ? .newTab : option ? .otherPane : .here
    }

    /// The notes listed before anything is typed: the ones opened in the
    /// tab, then the ones read last in any tab or run, each once, without
    /// the note on screen and only while it is in the vault.
    public static func recent(opened: [String], read: [String], current: String?, exists: (String) -> Bool, limit: Int = 12) -> [String] {
        Home.recent(opened: opened, read: read, exists: { $0 != current && exists($0) }, limit: limit)
    }

    /// The row [step] rows from [index] in a list of [count]: it stops at both ends.
    public static func moved(_ index: Int, by step: Int, count: Int) -> Int {
        max(0, min(index + step, count - 1))
    }

    /// The keys the panel answers to, for the line under its list.
    public static func keys(_ mode: Mode, hasRows: Bool) -> [(key: String, does: String)] {
        switch mode {
        case .files:
            return (hasRows ? [("↩", "Open"), ("⌘↩", "New Tab"), ("⌥↩", "Other Pane")] : []) + [(">", "Commands"), ("esc", "Close")]
        case .commands:
            return (hasRows ? [("↩", "Run")] : []) + [("esc", "Close")]
        }
    }
}
