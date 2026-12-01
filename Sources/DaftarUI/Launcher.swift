import AppKit
import DaftarCore
import SwiftUI

extension WindowModel {
    /// Quick Open or the command palette is over the window.
    var launcherOpen: Bool { quickOpen || palette }

    /// Closes the panel and says whether one was open: Escape, ⌘W, a click beside it.
    @discardableResult func closeLauncher() -> Bool {
        guard launcherOpen else { return false }
        if quickOpen { quickOpen = false }
        if palette { palette = false }
        return true
    }

    /// The commands run last, first: the window's, so every tab of it has the same.
    var usedCommands: [String] {
        get { tabs?.recentCommands ?? recentCommands }
        set {
            if let tabs { tabs.recentCommands = newValue } else { recentCommands = newValue }
        }
    }

    /// [command] was run: it is the first of the ones used last.
    func used(_ command: String) {
        var used = usedCommands
        used.removeAll { $0 == command }
        used.insert(command, at: 0)
        usedCommands = Array(used.prefix(20))
    }

    /// Opens [path] where the panel's Return said: here, in a new tab, or in the other pane.
    /// A file that opens outside the app goes there whatever the keys.
    func open(_ path: String, heading: String? = nil, at destination: Launcher.Destination, store: VaultStore) {
        guard Vault.opensInApp(path) else { return open(path, store: store) }
        switch destination {
        case .newTab:
            guard let tabs else { return open(path, heading: heading, store: store) }
            tabs.add { tab in tab.open(path, heading: heading, store: store) }
        case .otherPane:
            openInOtherPane(path, heading: heading, store: store)
        case .here:
            open(path, heading: heading, store: store)
        }
    }
}

/// Quick Open (⌘P) and the command palette (⇧⌘P) over the window: one panel
/// near its top, there at once. Not a sheet: a sheet took about 300 ms to
/// come, and the keys typed meanwhile went to the note. A click beside the
/// panel closes it. It reads the tab itself, so the window's own view does
/// not read what the panel shows.
struct LauncherLayer: View {
    var tabs: WindowTabs

    var body: some View {
        let model = tabs.chrome
        let open = model.launcherOpen
        ZStack(alignment: .top) {
            if open {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeLauncher() }
                    .accessibilityHidden(true)
                LauncherView(model: model)
                    .padding(.top, 80).padding(.horizontal, 20).padding(.bottom, 20)
                    // It comes softly and goes at once: the keys are the note's again with no wait.
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .motionAnimation(.easeOut(duration: 0.12), value: open)
    }
}

/// The panel: a field, the rows it finds, and the keys that act on them.
/// It lists files, or with a `>` typed first (and always for ⇧⌘P) the commands.
struct LauncherView: View {
    @Bindable var model: WindowModel
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @ViewState private var selected = 0
    /// The arrows' last press: a row that scrolls under a resting pointer does not take the selection from them.
    @ViewState private var hoverKeys = HoverKeys()
    /// Worked out once for each keystroke, not in `body`, which SwiftUI may
    /// evaluate many times for one change.
    @ViewState private var files: [SwitcherRow] = []
    /// The rows only hold the query's letters, spread out.
    @ViewState private var loose = false
    /// Nothing is typed: the rows are the notes read last.
    @ViewState private var recent = false
    /// The query and the index revision [files] were worked out for:
    /// Return with the same ones opens a row without ranking every file again.
    @ViewState private var filesFor: (query: String, revision: Int)?

    private typealias Command = (command: PaletteCommand, positions: [Int])

    var body: some View {
        let asked = Launcher.read(model.switcherQuery, palette: model.palette)
        let commands: [Command] = asked.mode == .commands
            ? PaletteCommands.filter(
                PaletteCommands.all(model: model, store: store, openWindow: openWindow, openSettings: openSettings),
                asked.query, recent: model.usedCommands)
            : []
        let count = asked.mode == .commands ? commands.count : files.count
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: asked.mode == .commands ? "command" : "magnifyingglass")
                    .font(.title3.weight(.medium)).foregroundStyle(.secondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                LauncherField(
                    text: $model.switcherQuery,
                    prompt: model.palette ? "Run a command" : "Open a file by name or path, Note#Heading, or > for a command",
                    label: asked.mode == .commands ? "Command Palette" : "Quick Open",
                    hint: hint(asked.mode, count: count),
                    requests: model.quickOpenRequests,
                    onMove: {
                        hoverKeys.pressed()
                        selected = Launcher.moved(selected, by: $0, count: count)
                    },
                    onSubmit: { submit($0, commands: commands) },
                    onCancel: { model.closeLauncher() },
                    onFocus: { model.switcherFieldFocused = true },
                    inFront: { [weak model] in model.map { model in model.tabs.map { $0.current === model } ?? true } ?? false })
                    .frame(height: 26)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            if count == 0 {
                EmptyHint(emptyText(asked))
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if asked.mode == .files, recent {
                    caption("Recent")
                } else if asked.mode == .files, loose {
                    caption("No close match. These only hold the letters you typed.")
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            // A row is its place in the list, as `.id(index)` below says: with a
                            // second identity, the result, macOS 27 left old rows on screen.
                            if asked.mode == .commands {
                                ForEach(Array(commands.enumerated()), id: \.offset) { index, result in
                                    let command = result.command
                                    // A toggle says whether it is on; its title stays.
                                    let state = command.on.map { $0 ? "On" : "Off" }
                                    LauncherRow(
                                        symbol: command.symbol, title: command.title, marks: Set(result.positions),
                                        detail: [command.group, state].compactMap { $0 }.joined(separator: " · "), shortcut: command.shortcut,
                                        chosen: index == selected)
                                        .onTapGesture { selected = index; submit(.here, commands: commands) }
                                        .accessibilityRow([command.title, state, command.shortcut.isEmpty ? nil : command.shortcut].compactMap { $0 }.joined(separator: ", "),
                                                          selected: index == selected) {
                                            selected = index
                                            submit(.here, commands: commands)
                                        }
                                        .hoverSelects(index, in: $selected, keys: hoverKeys)
                                        .id(index)
                                }
                            } else {
                                ForEach(Array(files.enumerated()), id: \.offset) { index, row in
                                    let (title, folder, marks) = labels(row)
                                    let deprecated = store.isDeprecated(row.path)
                                    LauncherRow(
                                        symbol: row.heading == nil ? Self.symbol(row.path) : "number", title: title, marks: marks.title,
                                        detail: folder, detailMarks: marks.folder, chosen: index == selected,
                                        // A deprecated concept is dimmed; it comes after the others of its rank.
                                        dimmed: deprecated)
                                        .onTapGesture { selected = index; submit(clicked, commands: commands) }
                                        .accessibilityRow((folder.isEmpty ? title : "\(title), \(folder)") + (deprecated ? ", deprecated" : ""), selected: index == selected) {
                                            selected = index
                                            submit(.here, commands: commands)
                                        }
                                        .hoverSelects(index, in: $selected, keys: hoverKeys)
                                        .id(index)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: selected) { _, index in proxy.scrollTo(index) }
                }
            }
            Divider()
            LauncherKeys(keys: Launcher.keys(asked.mode, hasRows: count > 0))
        }
        .frame(maxWidth: 620, maxHeight: 440)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
        // A click in the panel is the panel's, not the layer's under it that closes it.
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {}
        // At once on each change, not in a task that runs later: Return
        // pressed before a task ran opened a result for the old text.
        .onAppear {
            find()
            held(commands)
        }
        .onChange(of: model.switcherQuery) {
            find()
            selected = 0
        }
        .onChange(of: model.palette) { selected = 0 }
        .onChange(of: store.revision) {
            find()
            selected = min(selected, max(files.count - 1, 0))
        }
        // Return typed before the field had the keys.
        .onChange(of: model.switcherSubmit) { held(commands) }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 2)
    }

    /// ⌘ or ⌥ held at a click open the row as they do with Return.
    private var clicked: Launcher.Destination {
        let flags = NSEvent.modifierFlags
        return Launcher.destination(command: flags.contains(.command), option: flags.contains(.option))
    }

    private func hint(_ mode: Launcher.Mode, count: Int) -> String {
        switch mode {
        case .commands:
            return count == 0 ? "No command matches." : Spoken.count(count, "command") + ". Up and Down Arrow choose, Return runs, Escape closes."
        case .files:
            guard count > 0 else { return emptyText((mode, model.switcherQuery)) }
            return Spoken.count(count, "result")
                + ". Up and Down Arrow choose, Return opens, Command Return opens in a new tab, Option Return in the other pane. Type a greater-than sign for the commands."
        }
    }

    private func held(_ commands: [Command]) {
        guard model.switcherSubmit else { return }
        model.switcherSubmit = false
        submit(.here, commands: commands)
    }

    /// The file rows for the text in the field now.
    private func find() {
        let query = model.switcherQuery
        filesFor = (query, store.revision)
        guard Launcher.read(query, palette: model.palette).mode == .files else {
            (files, loose, recent) = ([], false, false)
            return
        }
        let current = model.showsPage ? nil : model.path
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            // A new tab has opened nothing yet: the notes read last, in any tab, are still listed.
            let paths = Launcher.recent(
                opened: model.recent, read: store.places.recentlyRead(40), current: current,
                exists: { store.index.files.contains($0) && !store.excluded.contains($0) })
            (files, loose, recent) = (paths.map { SwitcherRow(path: $0, heading: nil) }, false, true)
        } else {
            let found = store.switcherRows(query, recent: model.recent, current: current)
            (files, loose, recent) = (found.rows, found.loose, false)
        }
    }

    private func emptyText(_ asked: (mode: Launcher.Mode, query: String)) -> String {
        if asked.mode == .commands { return "No command matches “\(asked.query)”." }
        let query = model.switcherQuery.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return "Type a name, a path such as “Folder/Name”, or “Note#Heading”.\nType > for a command." }
        if let (file, _) = QuickSwitcher.heading(in: query) {
            return file.isEmpty && (model.showsPage || model.path == nil) ? "Open a note first, or type its name before the #." : "No heading matches “\(query)”."
        }
        return "No file matches “\(query)”."
    }

    /// A row's title and the place under it, and the letters to mark in them.
    /// A heading shows its text, then its note's name and folder.
    private func labels(_ row: SwitcherRow) -> (String, String, (title: Set<Int>, folder: Set<Int>)) {
        let query = model.switcherQuery
        if let heading = row.heading {
            let part = QuickSwitcher.heading(in: query)?.heading ?? ""
            let marks = Set(Fuzzy.match(part, in: heading.text)?.positions ?? [])
            let place = Vault.title(of: row.path) + (QuickSwitcher.folder(of: row.path).isEmpty ? "" : " — " + QuickSwitcher.folder(of: row.path))
            return (String(repeating: "#", count: heading.level) + " " + heading.text, place, (Set(marks.map { $0 + heading.level + 1 }), []))
        }
        let title = Vault.title(of: row.path), folder = QuickSwitcher.folder(of: row.path)
        if recent { return (title, folder, ([], [])) }
        return (title, folder, QuickSwitcher.highlights(query, title: title, folder: folder))
    }

    static func symbol(_ path: String) -> String {
        if Base.isBase(path) { return "tablecells" }
        if Canvas.isCanvas(path) { return "rectangle.on.rectangle" }
        if Vault.isNote(path) { return "doc.text" }
        if Vault.isImage(path) { return "photo" }
        switch (path as NSString).pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "mp3", "m4a", "wav", "ogg", "flac": return "waveform"
        case "mp4", "mov", "webm", "mkv": return "film"
        default: return "doc"
        }
    }

    private func submit(_ destination: Launcher.Destination, commands: [Command]) {
        if Launcher.read(model.switcherQuery, palette: model.palette).mode == .commands {
            run(commands)
        } else {
            choose(destination)
        }
    }

    private func choose(_ destination: Launcher.Destination) {
        // The results for the text in the field now, whatever the list shows:
        // the list's own when they were worked out for this text and this index.
        let current = filesFor.map { $0.query == model.switcherQuery && $0.revision == store.revision } ?? false
        let shown = files
        if !current { find() }
        if files != shown { selected = 0 }
        guard files.indices.contains(selected) else { return }
        let row = files[selected]
        model.closeLauncher()
        model.open(row.path, heading: row.heading?.text, at: destination, store: store)
    }

    private func run(_ commands: [Command]) {
        guard commands.indices.contains(selected) else { return }
        let command = commands[selected].command
        model.used(command.id)
        model.closeLauncher()
        // After the panel is gone and the keys are back where they were, so a
        // command that opens a sheet, or the panel again, starts from there.
        DispatchQueue.main.async { command.run() }
    }
}

/// One row of the panel, a file or a command: a quiet icon, the name with
/// the letters the query matched in the accent colour, and at the end its
/// folder or its group and shortcut. The chosen row is the system's
/// selection, as in a list.
struct LauncherRow: View {
    var symbol: String
    var title: String
    var marks: Set<Int> = []
    var detail = ""
    var detailMarks: Set<Int> = []
    var shortcut = ""
    var chosen: Bool
    var dimmed = false

    var body: some View {
        let onSelection = Color(nsColor: .alternateSelectedControlTextColor)
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(chosen ? AnyShapeStyle(onSelection) : AnyShapeStyle(.secondary))
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(Self.marked(title, marks, chosen: chosen)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 12)
            if !detail.isEmpty {
                Text(Self.marked(detail, detailMarks, chosen: chosen))
                    .font(.callout).lineLimit(1).truncationMode(.head)
                    .foregroundStyle(chosen ? AnyShapeStyle(onSelection.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            if !shortcut.isEmpty {
                Text(shortcut)
                    .font(.callout)
                    .foregroundStyle(chosen ? AnyShapeStyle(onSelection) : AnyShapeStyle(.secondary))
                    .frame(minWidth: 44, alignment: .trailing)
            }
        }
        .foregroundStyle(chosen ? AnyShapeStyle(onSelection) : AnyShapeStyle(.primary))
        .opacity(!chosen && dimmed ? 0.5 : 1)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(chosen ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
    }

    /// [text] with the letters at [marks] bold, and in the accent colour where the row is not chosen.
    static func marked(_ text: String, _ marks: Set<Int>, chosen: Bool) -> AttributedString {
        guard !marks.isEmpty else { return AttributedString(text) }
        var out = AttributedString()
        for (offset, character) in text.enumerated() {
            var piece = AttributedString(String(character))
            if marks.contains(offset) {
                piece.inlinePresentationIntent = .stronglyEmphasized
                if !chosen { piece.foregroundColor = Palette.accent }
            }
            out += piece
        }
        return out
    }
}

/// The line under the rows: which keys do what, in small print.
struct LauncherKeys: View {
    var keys: [(key: String, does: String)]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    Text(item.key)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Text(item.does).font(.caption)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16).padding(.vertical, 7)
        // The field's hint says the same to VoiceOver.
        .accessibilityHidden(true)
    }
}

/// The panel's field: AppKit's own, which takes the keys the moment it is
/// in the window, with no wait for SwiftUI's focus, and gives them back to
/// what had them when the panel goes. The arrows, Return with its modifier
/// keys and Escape are the panel's; every other key is the field's.
struct LauncherField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    var label: String
    var hint: String
    /// Grows with each ⌘P: one while the panel is open puts the keys back in the field.
    var requests: Int
    var onMove: (Int) -> Void
    var onSubmit: (Launcher.Destination) -> Void
    var onCancel: () -> Void
    var onFocus: () -> Void
    /// The panel's tab is still the one in front: ⌘Return's new tab, or a tab
    /// chosen while the panel was open, is not given the keys of the tab left.
    var inFront: () -> Bool = { true }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Field: NSTextField {
        var hint = ""
        var onFocus: () -> Void = {}
        var inFront: () -> Bool = { true }
        /// What had the keys before the panel, to have them again after it.
        private weak var before: NSResponder?
        private weak var host: NSWindow?

        override func accessibilityHelp() -> String? { hint }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                host = window
                before = Self.holder(in: window)
                take()
            } else if let host {
                self.host = nil
                giveBack(in: host)
            }
        }

        /// The view that has the keys in [window]: a field for its editor, nothing for the window itself.
        private static func holder(in window: NSWindow) -> NSResponder? {
            guard let responder = window.firstResponder, responder !== window else { return nil }
            if let editor = responder as? NSTextView, editor.isFieldEditor { return editor.delegate as? NSView }
            return responder
        }

        /// The keys, with the cursor after what is typed already.
        func take() {
            guard let window else { return }
            if currentEditor() == nil { window.makeFirstResponder(self) }
            currentEditor()?.selectedRange = NSRange(location: (stringValue as NSString).length, length: 0)
            if currentEditor() != nil { onFocus() }
        }

        /// The panel went: the keys go back to what had them, when it is still
        /// there and nothing took them meanwhile (a note that opened takes them itself).
        private func giveBack(in window: NSWindow) {
            guard window.firstResponder == nil || window.firstResponder === window else { return }
            // The views of a tab left stay in the window, unseen: they must not have the keys.
            guard inFront() else { return }
            guard let view = before as? NSView, view.window === window, !view.isHiddenOrHasHiddenAncestor else { return }
            window.makeFirstResponder(view)
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 19)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.stringValue = text
        context.coordinator.requests = requests
        apply(to: field)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        apply(to: field)
        if field.stringValue != text {
            // Letters typed before the field had the keys: the cursor goes after them.
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        if context.coordinator.requests != requests {
            context.coordinator.requests = requests
            field.take()
        }
    }

    private func apply(to field: Field) {
        field.hint = hint
        field.onFocus = onFocus
        field.inFront = inFront
        if field.placeholderString != prompt { field.placeholderString = prompt }
        if field.accessibilityLabel() != label { field.setAccessibilityLabel(label) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LauncherField
        var requests = 0

        init(_ parent: LauncherField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, parent.text != field.stringValue else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // An input method still composing has the keys.
            guard !textView.hasMarkedText() else { return false }
            let event = NSApp.currentEvent.flatMap { $0.type == .keyDown ? $0 : nil }
            let flags = event?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
            return take(selector, command: flags.contains(.command), option: flags.contains(.option), isReturn: event?.keyCode == 36 || event?.keyCode == 76)
        }

        /// [selector] as a key of the panel; false when it is the field's own.
        /// ⌘Return has no command of its own: AppKit sends `noop:` for it, as
        /// for any key with ⌘ that nothing is bound to, so the key says which it is.
        func take(_ selector: Selector, command: Bool = false, option: Bool = false, isReturn: Bool = false) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)):
                parent.onMove(1)
            case #selector(NSResponder.moveUp(_:)):
                parent.onMove(-1)
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit(Launcher.destination(command: command, option: option))
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)):
                // ⌥Return and ⌃Return, which would put a line break in the field.
                parent.onSubmit(Launcher.destination(command: command, option: option || selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))))
            case NSSelectorFromString("noop:") where command && isReturn:
                parent.onSubmit(.newTab)
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
            default:
                return false
            }
            return true
        }
    }
}
