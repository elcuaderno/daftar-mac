import DaftarCore
import SwiftUI

/// A task to edit: the note and the line it is on.
struct TaskRef: Identifiable, Equatable {
    var path: String
    var line: Int
    var id: String { "\(path):\(line)" }
}

/// Where New Task puts a task: a note, and the heading on whose section's
/// end it goes (nil for the end of the note).
struct NewTask: Identifiable, Equatable {
    var path: String
    var headingLine: Int?
    /// The text the form starts with: a selection sent from another app.
    var text = ""
    let id = UUID()
}

/// The Tasks plugin's "edit task", as a sheet: the text, the status, the
/// priority, the dates and the repeat rule, each in its colour. The line is
/// read again before it is written, and the edit is refused when it changed.
/// With a `NewTask` it makes a task instead: the same form, with the note
/// and the section it goes in, and today as its created date. A new task's
/// text is read as it is typed (`QuickAdd`): `tomorrow`, `p2`, `every week`
/// and `@area` fill the form's fields, each with a chip under the text.
struct TaskEditSheet: View {
    var task: TaskRef?
    var new: NewTask?
    @Environment(VaultStore.self) private var store
    /// A new task's note and the line of its section's heading.
    @ViewState private var notePath = ""
    @ViewState private var headingLine: Int?

    /// Opens a note at a line: the subtitle of an edited task is a link to it.
    var onOpen: ((String, Int) -> Void)?

    init(task: TaskRef, onOpen: ((String, Int) -> Void)? = nil) {
        self.task = task
        self.onOpen = onOpen
    }
    init(new: NewTask) { self.new = new }
    @Environment(\.dismiss) private var dismiss
    @ViewState private var before: TaskFields?
    @ViewState private var fields = TaskFields()
    @ViewState private var error: String?
    @FocusState private var focused: Bool

    @FocusState private var reasonFocused: Bool
    /// The Start, Created and Repeat rows are shown: they are seldom set.
    @ViewState private var more = false
    /// The save was refused, as the line changed: the form offers to read it again.
    @ViewState private var refused = false
    /// The line the task is on now: Load Again finds it again when a line
    /// above it came or went. Nil until it is read.
    @ViewState private var line: Int?
    /// The words typed in each date field, by its title, not yet taken as its
    /// date: Return there sets the date and does not save, and a save takes them first.
    @ViewState private var typing: [String: String] = [:]
    /// The field each date row sets, by its title.
    private static let dateFields: [String: WritableKeyPath<TaskFields, String?>] = [
        "Due": \.due, "Scheduled": \.scheduled, "Done": \.done, "Cancelled": \.cancelled, "Start": \.start, "Created": \.created,
    ]
    @FocusState private var waitingFocused: Bool
    /// The blocker picker is open.
    @ViewState private var pickingBlocker = false
    /// The blockers picked here that had no ID, by the ID each is given at
    /// Save, before the task: a form that is cancelled writes nothing.
    @ViewState private var newBlockerIDs: [String: VaultTask] = [:]
    /// What a new task's line has put in the form.
    @ViewState private var quick = QuickAdd.Form()
    /// The text of the task Add Another added last.
    @ViewState private var added: String?

    /// Each status's look by its type; a status of the vault's own is drawn
    /// as the default of its type, with its name. The board's cards draw their boxes by it.
    static func look(_ type: TaskState) -> (symbol: String, color: Color) {
        switch type {
        case .todo: ("square", Palette.accent)
        case .inProgress: ("square.inset.filled", Palette.purple)
        case .done: ("checkmark.square.fill", Palette.green)
        case .cancelled: ("xmark.square.fill", Palette.red)
        case .nonTask: ("minus.square", Palette.muted)
        case .onHold: ("pause.circle", Palette.yellow)
        }
    }
    private static let priorities: [(String?, String, String, Color)] = [
        (nil, "None", "minus", Palette.muted), ("⏬", "Lowest", "chevron.down.2", Palette.blue), ("🔽", "Low", "chevron.down", Palette.blue),
        ("🔼", "Medium", "chevron.up", Palette.accent), ("⏫", "High", "chevron.up.2", Palette.red), ("🔺", "Highest", "exclamationmark.2", Palette.red),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(new == nil ? "Edit Task" : "New Task").font(.title3.weight(.semibold))
                if let task, let onOpen {
                    // Where the task is, as a link to it.
                    Button {
                        dismiss()
                        onOpen(task.path, line ?? task.line)
                    } label: {
                        Label(subtitle, systemImage: "arrow.up.right").labelStyle(TrailingIcon())
                    }
                    .buttonStyle(.link)
                    .help("Open \(task.path) at the task")
                    .accessibilityLabel("Open \(subtitle)")
                } else {
                    Text(subtitle).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            if before == nil {
                Text(error ?? "Reading the task…").foregroundStyle(error == nil ? Color.secondary : Palette.red)
            } else {
                form
            }
            if let message = error, before != nil {
                HStack {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.red).font(.callout)
                    if refused {
                        Button("Load Again") {
                            error = nil
                            refused = false
                            load()
                        }
                        .help("Read the task from the note again; what was typed here goes")
                    }
                }
            }
            HStack {
                if let added {
                    Label("Added “\(TaskRow.plain(added))”", systemImage: "checkmark")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                if new != nil {
                    Button("Add Another") { save(another: true) }.buttonStyle(.glass)
                        .help("Add this task and type the next one (⇧↩ in the text)")
                        .disabled(!canSave)
                }
                Button(new == nil ? "Save" : "Add Task") {
                    // The default button can take ⇧↩ before the text does.
                    save(another: new != nil && NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
                }
                    // Return in a date field sets the date typed there, and does not save.
                    .keyboardShortcut(typing.isEmpty ? .defaultAction : nil).buttonStyle(.glassProminent).tint(Palette.accent)
                    .disabled(!canSave)
            }
        }
        // ⌘Return saves from any field, the task's own text and a date field too.
        .background {
            Button("Save") { save() }.keyboardShortcut(.return, modifiers: .command)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .padding(24)
        .frame(width: 680)
        .onAppear(perform: load)
        // Another note's headings are not this one's.
        .onChange(of: notePath) { _, path in if path != new?.path { headingLine = nil } }
        .onChange(of: fields) { settle() }
    }

    private var subtitle: String {
        if let task {
            // The note and the task's project, as a card says it.
            let at = line ?? task.line
            let group = store.index.tasks.first { $0.path == task.path && $0.task.line == at }?.task.group ?? ""
            return group.isEmpty ? Vault.title(of: task.path) : "\(Vault.title(of: task.path)) › \(group)"
        }
        return noteExists ? "In \(Vault.title(of: notePath))" : "Pick the note it goes in"
    }

    private var noteExists: Bool { store.index.notes[notePath] != nil }

    private var canSave: Bool {
        guard before != nil, !fields.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard new != nil else { return fields != before }
        return noteExists && quick.task(fields, today: .today(), areas: store.quickAddAreas) != nil
    }

    /// Brings a new task's fields and note in step with its line.
    private func settle() {
        guard new != nil, before != nil else { return }
        quick.settle(&fields, path: &notePath, headingLine: &headingLine, today: .today(), areas: store.quickAddAreas)
    }

    /// The chips of a new task's line. One whose field was set by hand says what is there now.
    private func chips(_ areas: [QuickAdd.Target]) -> [QuickAdd.Piece] {
        quick.read(fields.text, today: .today(), areas: areas).pieces.compactMap { piece in
            guard let key = QuickAdd.Form.field(piece.kind) else { return piece }
            guard let value = fields[keyPath: key] else { return nil }
            var shown = piece
            shown.value = value
            return shown
        }
    }

    /// The headings of a new task's note, for its section.
    private var headings: [Heading] {
        noteExists ? Sections.headings(in: store.text(of: notePath) ?? "") : []
    }

    /// Notes for the note field: those whose path holds what was typed,
    /// the ones with tasks first.
    private var noteSuggestions: [String] {
        let typed = Slugs.fold(notePath.trimmingCharacters(in: .whitespaces))
        guard !typed.isEmpty, !noteExists else { return [] }
        // The shopping list has a page of its own to add to.
        let excluded = store.excluded, shopping = store.settings.shoppingNote
        return store.index.notes.values
            .filter { $0.path != shopping && !excluded.contains($0.path) && Slugs.fold($0.path).contains(typed) }
            .sorted { ($0.parsed.tasks.isEmpty ? 1 : 0, $0.path) < ($1.parsed.tasks.isEmpty ? 1 : 0, $1.path) }
            .prefix(10).map(\.path)
    }

    @ViewBuilder private var place: some View {
        row("Note") {
            HStack {
                TextField("Folder/Note.md", text: $notePath)
                    .textFieldStyle(.roundedBorder)
                    .textInputSuggestions {
                        ForEach(noteSuggestions, id: \.self) { path in
                            Text(path).textInputCompletion(path)
                        }
                    }
                    .accessibilityLabel("Note")
                Image(systemName: noteExists ? "checkmark.circle.fill" : "questionmark.circle")
                    .foregroundStyle(noteExists ? Palette.green : Palette.muted)
                    .help(noteExists ? "The task goes in this note." : "No note at this path yet.")
                    .accessibilityLabel(noteExists ? "The note is there" : "No note at this path")
            }
        }
        row("Section") {
            Menu {
                Button("End of the Note") { headingLine = nil }
                if !headings.isEmpty { Divider() }
                ForEach(headings, id: \.line) { heading in
                    Button(String(repeating: "    ", count: max(0, heading.level - 1)) + heading.text) { headingLine = heading.line }
                }
            } label: {
                Text(headings.first { $0.line == headingLine }?.text ?? "End of the Note")
            }
            .fixedSize()
            .disabled(!noteExists)
            .accessibilityLabel("Section")
        }
    }

    @ViewBuilder private var form: some View {
        TextField(new == nil ? "What to do" : "Call Sara tomorrow p2 every week", text: $fields.text, axis: .vertical)
            .textFieldStyle(.roundedBorder).font(.title3).lineLimit(1...3)
            .focused($focused)
            .onKeyPress(keys: [.return], phases: .down) { press in
                // Return that ends a word still being composed is the input method's.
                guard new != nil, (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
                guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
                save(another: press.modifiers.contains(.shift))
                return .handled
            }
            .accessibilityLabel("Task")
        if new != nil {
            let areas = store.quickAddAreas
            let pieces = chips(areas)
            if !pieces.isEmpty {
                QuickAddChips(pieces: pieces, areas: areas) { piece in
                    quick.keep(piece, in: fields.text)
                    settle()
                }
            }
        }
        // A time at the start of the text puts the task on the timeline; Clear Time takes it away (day-planning.md, 3.7).
        if let time = TaskTime.parse(fields.text), let rest = TaskTime.removed(from: fields.text) {
            HStack(spacing: 8) {
                Label("\(TaskTime.clock(time.start))–\(TaskTime.clock(time.end))", systemImage: "clock")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Button("Clear Time") { fields.text = rest }
                    .buttonStyle(.borderless)
                    .help("Takes the time away from the start of the task's text")
            }
        }
        if new != nil { place }
        // A scroll view has no baseline: the name would fall to its bottom.
        row("Status", alignment: .center) {
            // Every status of the vault, which may be more than a row holds.
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(store.index.statuses.all, id: \.symbol) { status in
                        let look = Self.look(status.type)
                        pill(status.name, look.symbol, look.color, on: fields.status == status.symbol) { choose(status) }
                            .help("[\(String(status.symbol))]")
                    }
                }
            }
            .scrollIndicators(.never)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Status")
            .chooser { step in
                let all = store.index.statuses.all
                guard let at = all.firstIndex(where: { $0.symbol == fields.status }) else { return }
                choose(all[min(max(at + step, 0), all.count - 1)], askingReason: false)
            }
        }
        row("Reason") {
            TextField(store.index.statuses.isClosed(fields.status) ? "Why it was closed" : "Why it is waiting", text: Binding {
                fields.reason ?? ""
            } set: {
                fields.reason = $0.isEmpty ? nil : $0
            })
            .textFieldStyle(.roundedBorder)
            .focused($reasonFocused)
            .accessibilityLabel("Reason")
        }
        row("Waiting") {
            TextField("Who owes the next step", text: optional(\.waiting))
                .textFieldStyle(.roundedBorder)
                .focused($waitingFocused)
                .accessibilityLabel("Waiting for")
        }
        row("Epic") {
            TextField("[[Epic note]]", text: optional(\.epic))
                .textFieldStyle(.roundedBorder)
                .textInputSuggestions {
                    ForEach(epicSuggestions, id: \.self) { path in
                        Text(Vault.title(of: path)).textInputCompletion(store.epicLink(to: path, from: taskPath))
                    }
                }
                .accessibilityLabel("Epic")
        }
        row("ID") { idRow }
        row("Blocked by") { blockedRow }
        row("Priority") {
            HStack(spacing: 6) {
                ForEach(Self.priorities, id: \.1) { emoji, name, symbol, color in
                    pill(name, symbol, color, on: fields.priority == emoji) { fields.priority = emoji }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Priority")
            .chooser { step in
                let at = Self.priorities.firstIndex { $0.0 == fields.priority } ?? 0
                fields.priority = Self.priorities[min(max(at + step, 0), Self.priorities.count - 1)].0
            }
        }
        row("Dates") {
            VStack(alignment: .leading, spacing: 6) {
                date("Due", "calendar", Palette.accent, $fields.due)
                date("Scheduled", "hourglass", Palette.blue, $fields.scheduled)
                // The day it closed, while it stays closed: a status changed here writes its own.
                if let before, closed(before.status) == .done, closed(fields.status) == .done {
                    date("Done", "checkmark.circle", Palette.green, $fields.done, presets: false)
                }
                if let before, closed(before.status) == .cancelled, closed(fields.status) == .cancelled {
                    date("Cancelled", "xmark.circle", Palette.red, $fields.cancelled, presets: false)
                }
            }
        }
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                withMotion(.snappy) { more.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(more ? 90 : 0))
                    Text("More")
                }
                .font(.callout.weight(.semibold)).foregroundStyle(.secondary).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 64, alignment: .trailing)
            .help(more ? "Hide Start, Created and Repeat" : "Show Start, Created and Repeat")
            .accessibilityLabel(more ? "Fewer Fields" : "More Fields")
            if !more, let summary = moreSummary {
                Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        if more {
            row("") {
                VStack(alignment: .leading, spacing: 6) {
                    date("Start", "airplane.departure", Palette.purple, $fields.start)
                    date("Created", "plus.circle", Palette.green, $fields.created)
                }
            }
            row("Repeat") { repeatField }
        }
    }

    /// A date row of the form; Return in its words sets the date and does not save.
    private func date(_ title: String, _ symbol: String, _ color: Color, _ value: Binding<String?>, presets: Bool = true) -> some View {
        DateField(title: title, symbol: symbol, color: color, value: value, presets: presets) { words in
            typing[title] = words.isEmpty ? nil : words
        }
    }

    /// The type of [status] when it closes a task.
    private func closed(_ status: Character) -> TaskState? {
        let type = store.index.statuses.type(status)
        return type == .done || type == .cancelled ? type : nil
    }

    /// What the folded rows hold, said beside More.
    private var moreSummary: String? {
        let parts = [fields.start.map { "Starts \($0)" }, fields.created.map { "Created \($0)" }, fields.recurring.map { "Repeats \($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var repeatField: some View {
        HStack {
            TextField("every week", text: Binding { fields.recurring ?? "" } set: { fields.recurring = $0.isEmpty ? nil : $0 })
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Repeat")
            Menu {
                ForEach(["every day", "every week", "every 2 weeks", "every month", "every jalali month", "every year", "every week when done"], id: \.self) { rule in
                    Button(rule) { fields.recurring = rule }
                }
                Divider()
                Button("Never") { fields.recurring = nil }
            } label: { Image(systemName: "repeat") }
            .fixedSize()
            .help("Common repeat rules")
            .accessibilityLabel("Repeat Rules")
            .tint(Palette.pink)
            if let rule = fields.recurring, Recurrence(rule) == nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.yellow)
                    .help("Daftar repeats only plain intervals, such as every 2 weeks or every jalali month; Obsidian reads the rest.")
                    .accessibilityLabel("Daftar repeats only plain intervals, such as every 2 weeks or every jalali month; Obsidian reads the rest.")
            }
        }
    }

    /// A new status takes the old reason and who it waits for away, unless
    /// they were written here already; cancelling asks for the reason in its
    /// field, and going on hold who it waits for, but not when the arrow keys
    /// pass over them.
    private func choose(_ status: TaskStatus, askingReason: Bool = true) {
        guard status.symbol != fields.status else { return }
        fields.status = status.symbol
        if status.symbol == before?.status, fields.reason == nil {
            fields.reason = before?.reason
        } else if fields.reason == before?.reason {
            fields.reason = nil
        }
        if status.symbol == before?.status, fields.waiting == nil {
            fields.waiting = before?.waiting
        } else if fields.waiting == before?.waiting {
            fields.waiting = nil
        }
        if askingReason, status.type == .cancelled { reasonFocused = true }
        if askingReason, status.type == .onHold { waitingFocused = true }
    }

    /// A text field's binding to an optional field of the task: empty is none.
    private func optional(_ key: WritableKeyPath<TaskFields, String?>) -> Binding<String> {
        Binding { fields[keyPath: key] ?? "" } set: { fields[keyPath: key] = $0.isEmpty ? nil : $0 }
    }

    /// The paths of the epics whose names hold what was typed in the Epic
    /// field (its shown name, after a `|`, once a pick wrote a path).
    private var epicSuggestions: [String] {
        let written = (fields.epic ?? "").split(separator: "|").last.map(String.init) ?? ""
        let typed = Slugs.fold(written.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")))
        guard !typed.isEmpty else { return [] }
        let excluded = store.excluded
        return store.index.notes.values
            .filter { !excluded.contains($0.path) && Epic.isEpic($0.parsed.properties) && Slugs.fold($0.title).contains(typed) }
            .sorted { ($0.title, $0.path) < ($1.title, $1.path) }.prefix(10).map(\.path)
    }

    /// The note the task is in, for the prefix of a new ID.
    private var taskPath: String { task?.path ?? notePath }

    /// The task's ID with Copy, or Add ID: written with the rest at Save.
    @ViewBuilder private var idRow: some View {
        if let written = fields.other.first(where: { $0.emoji == "🆔" })?.value {
            HStack {
                Text(written).font(.callout.monospaced()).textSelection(.enabled)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(written, forType: .string)
                }
                .controlSize(.small)
                if fields.id == nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.yellow)
                        .help("Not an ID: an ID is letters, digits, - and _. Mend it in the note.")
                        .accessibilityLabel("Not an ID")
                }
            }
        } else {
            Button("Add ID") { fields.addID(WorkItems.newID(index: store.index, path: taskPath)) }.controlSize(.small)
        }
    }

    /// The tasks this one waits on, each with its text and a remove
    /// button, and Add…, which picks an open task.
    private var blockedRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            let work = store.work
            ForEach(fields.dependsOn, id: \.self) { id in
                HStack(spacing: 6) {
                    Text(id).font(.callout.monospaced())
                    Text((newBlockerIDs[id] ?? work.withID(id).first.map { work.tasks[$0] }).map { TaskRow.plain($0.task.text) } ?? "No task has this ID")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Button { fields.dependsOn.removeAll { $0 == id } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Remove this blocker")
                        .accessibilityLabel("Remove the blocker \(id)")
                }
            }
            Button("Add…") { pickingBlocker = true }
                .controlSize(.small)
                .popover(isPresented: $pickingBlocker, arrowEdge: .bottom) {
                    BlockerList(excluding: task.map { "\($0.path):\($0.line)" }) { blocker in
                        addBlocker(blocker)
                        pickingBlocker = false
                    }
                    .padding(12).frame(width: 420)
                }
        }
    }

    /// [blocker]'s ID in the `⛔` list. A blocker with no ID is given one,
    /// written into its own line at Save (`docs/specs/work-items.md`, 3.3).
    private func addBlocker(_ blocker: VaultTask) {
        let id: String
        if let known = blocker.task.id {
            id = known
        } else if let pending = newBlockerIDs.first(where: { $0.value.id == blocker.id })?.key {
            id = pending
        } else {
            let taken = Set(newBlockerIDs.keys)
            var drawn = WorkItems.newID(index: store.index, path: blocker.path)
            while taken.contains(drawn) { drawn = WorkItems.newID(index: store.index, path: blocker.path) }
            id = drawn
            newBlockerIDs[id] = blocker
        }
        if !fields.dependsOn.contains(id) { fields.dependsOn.append(id) }
    }

    /// A row of the form: its name, then [content]. A row whose content has
    /// no text baseline (a scroll view of pills) puts the name at its middle.
    private func row<Content: View>(_ title: String, alignment: VerticalAlignment = .firstTextBaseline, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: alignment, spacing: 12) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                .accessibilityHidden(true)
            content()
        }
    }

    private func pill(_ name: String, _ symbol: String, _ color: Color, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: symbol)
                .font(.callout.weight(on ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(on ? Palette.onFill : color)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(on ? color : color.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        // The filled pill is the choice: VoiceOver hears it as selected.
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() {
        if let new {
            notePath = new.path
            headingLine = new.headingLine
            var empty = TaskFields.new(today: .today(), scheduled: store.settings.defaultScheduled)
            before = empty
            empty.text = new.text
            fields = empty
            quick = QuickAdd.Form(fields: empty, path: new.path, headingLine: new.headingLine)
            settle()
            focused = true
            return
        }
        guard let task else { return }
        guard let text = store.text(of: task.path) else {
            error = "The note could not be read."
            return
        }
        let lines = text.components(separatedBy: "\n")
        // Read again after a refused save: the task the form showed, wherever a
        // line added or taken away above it moved it, never what is on its old line now.
        var at = line ?? task.line
        if let shown = before {
            guard let moved = VaultEdits.taskLine(of: shown, in: text, near: at) else {
                before = nil
                error = "That task is no longer in the note, or the note has two of it there. Open the note to edit it."
                return
            }
            at = moved
        }
        guard lines.indices.contains(at), let found = TaskLine.fields(lines[at].trimmingCharacters(in: CharacterSet(charactersIn: "\r"))) else {
            error = "That line is no longer a task. The note changed; open it again."
            return
        }
        line = at
        before = found
        fields = found
        more = found.start != nil || found.created != nil || found.recurring != nil
        focused = true
    }

    /// Writes the task and closes the form; with [another], clears it for the next task.
    private func save(another: Bool = false) {
        // Words still in a date field (⌘Return saves from it) are its date, or the save waits.
        if !typing.isEmpty {
            var taken = fields
            for (title, words) in typing.sorted(by: { $0.key < $1.key }) {
                guard let field = Self.dateFields[title] else { continue }
                guard let day = DayPhrase.parse(words, today: .today()) else {
                    error = "\"\(words)\" in \(title) is not a day. Nothing was written."
                    refused = false
                    return
                }
                taken[keyPath: field] = day.description
            }
            fields = taken
            typing = [:]
        }
        settle()
        guard let before, canSave else { return }
        // The blockers picked here get their IDs in the same pass as the task's write.
        let blockers = newBlockerIDs
        if new != nil {
            // A heading that went from the note while the form was open: the end of the note.
            let line = headings.contains { $0.line == headingLine } ? headingLine : nil
            let today = Day.today(), areas = store.quickAddAreas
            guard let task = quick.task(fields, today: today, areas: areas) else { return }
            switch store.saveTaskForm(task, blockers: blockers, add: (notePath, line)) {
            case .saved:
                store.notice = "Added the task to \(Vault.title(of: notePath))."
                guard another else { return dismiss() }
                quick.next(&fields, path: &notePath, headingLine: &headingLine, today: today, areas: areas)
                newBlockerIDs = [:]
                added = task.text
                error = nil
                focused = true
                announce("Added \(TaskRow.plain(task.text))")
            case .blockerChanged(let name): refuseBlocker(name)
            case .refused: error = "The task could not be added to that note."
            }
            return
        }
        guard let task else { return }
        switch store.saveTaskForm(fields, blockers: blockers, edit: (task.path, line ?? task.line, before)) {
        case .saved: dismiss()
        case .blockerChanged(let name): refuseBlocker(name)
        case .refused:
            error = "The note changed before the save. Nothing was written."
            refused = true
        }
    }

    private func refuseBlocker(_ name: String) {
        error = "\(name) changed in its note, so it could not be given an ID, and the task was not saved."
        refused = false
    }
}

/// A date that can be there or not. Unset, it offers the near days as
/// chips and takes a day in words ("tomorrow", "fri", "+3d", `DayPhrase`);
/// set, it says the day in words beside the date, with a picker and a
/// cross that clears it. What is written is always `YYYY-MM-DD`.
struct DateField: View {
    var title: String
    var symbol: String
    var color: Color
    @Binding var value: String?
    /// Offers Today, Tomorrow, Monday and a week on while unset, and can be cleared once set.
    /// A done or cancelled date can only be corrected: a closed task keeps the day it closed.
    var presets = true
    /// The words typed in the field, not yet taken as its date; empty when there are none.
    var onTyping: (String) -> Void = { _ in }
    @ViewState private var words = ""

    var body: some View {
        let today = Day.today()
        HStack(spacing: 8) {
            Label(title, systemImage: symbol).foregroundStyle(value == nil ? Color.secondary : color).frame(width: 100, alignment: .leading)
                .accessibilityHidden(true)
            if let current = value {
                if let day = Day(current) {
                    // One text, so it is read as one: the day in words, then the date.
                    Text("\(Text(RelativeDay.label(day, today: today)).fontWeight(.medium).foregroundStyle(color))  \(Text(current).font(.callout.monospacedDigit()).foregroundStyle(.secondary))")
                    .accessibilityLabel("\(title) date")
                    .accessibilityValue("\(RelativeDay.label(day, today: today)), \(current)")
                    DayPickerButton(selected: day, name: title) { value = $0.description }
                } else {
                    // Not a day: written so in the note, and shown as it is.
                    Text(current).foregroundStyle(Palette.red).help("Not a day: pick one, or clear it")
                        .accessibilityLabel("\(title) date")
                        .accessibilityValue("\(current), not a day")
                    DayPickerButton(selected: nil, name: title) { value = $0.description }
                }
                if presets {
                    Button { value = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help("Clear the \(title.lowercased()) date")
                        .accessibilityLabel("Clear \(title)")
                }
            } else {
                if presets {
                    ForEach(Self.presets(today: today), id: \.name) { preset in
                        Button(preset.name) { value = preset.day.description }
                            .buttonStyle(.plain)
                            .font(.callout)
                            .lineLimit(1).fixedSize()
                            .foregroundStyle(color)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(color.opacity(0.12), in: Capsule())
                            .help(preset.day.description)
                            .accessibilityLabel("\(title) \(preset.spoken)")
                    }
                }
                TextField("tomorrow, fri, +3d…", text: $words)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 128)
                    .onSubmit(take)
                    .accessibilityLabel("\(title) date")
                if !words.isEmpty {
                    let day = DayPhrase.parse(words, today: today)
                    Text(day.map { "\(RelativeDay.label($0, today: today)) · \($0.description)" } ?? "not a day")
                        .font(.caption).foregroundStyle(day == nil ? Palette.red : color)
                        .lineLimit(1)
                }
                DayPickerButton(selected: nil, name: title) { value = $0.description }
            }
        }
        // On the row, not the field: a chip or the picker sets the date and the field goes with the words still in it.
        .onChange(of: words) { onTyping(words) }
        .onChange(of: value) { if value != nil { words = "" } }
        .onDisappear { if !words.isEmpty { onTyping("") } }
    }

    /// The day typed, when it names one.
    private func take() {
        guard let day = DayPhrase.parse(words, today: .today()) else { return }
        value = day.description
        words = ""
    }

    /// The days a date is most often set to.
    static func presets(today: Day) -> [(name: String, spoken: String, day: Day)] {
        [("Today", "Today", today), ("Tomorrow", "Tomorrow", today.adding(days: 1)), ("Mon", "Next Monday", DayPhrase.next(0, after: today)),
         ("+1 Week", "In a Week", today.adding(days: 7))]
    }

    static func relative(_ day: Day) -> String {
        let days = Day.today().days(to: day)
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case 2...: return "in \(days) days"
        default: return "\(-days) days ago"
        }
    }
}

/// A label whose icon is after its title: a link that leaves the sheet.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.font(.caption.weight(.semibold))
        }
    }
}

extension View {
    /// A row of pills that is one stop of the Tab key: ← and → choose the one before or after.
    func chooser(_ step: @escaping (Int) -> Void) -> some View {
        focusable()
            .onKeyPress(.leftArrow) {
                step(-1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                step(1)
                return .handled
            }
    }
}

/// "Postpone": the Tasks plugin's menu, for an open task with a date.
struct PostponeMenu: View {
    var task: VaultTask
    @Environment(VaultStore.self) private var store

    var body: some View {
        if task.task.isOpen, task.task.due ?? task.task.scheduled ?? task.task.start != nil {
            Menu("Postpone") {
                ForEach(TaskLine.Postpone.allCases, id: \.self) { amount in
                    Button("By \(amount.title)") { withMotion(.snappy) { _ = store.moveTask(task, to: .postpone(amount)) } }
                }
            }
        }
    }
}

/// "Status": every status of the vault's Tasks plugin by its name and
/// symbol. A cancelled one asks for the reason first, and one on hold who
/// the task waits for.
struct StatusMenu: View {
    var task: VaultTask
    /// Nil where there is no window to ask a reason or who in: the cancelled and on-hold statuses are left out.
    var model: WindowModel?
    @Environment(VaultStore.self) private var store

    var body: some View {
        Menu("Status") {
            ForEach(store.index.statuses.all.filter { model != nil || ($0.type != .cancelled && $0.type != .onHold) }, id: \.symbol) { status in
                Toggle(isOn: Binding { task.task.status == status.symbol } set: { _ in choose(status) }) {
                    Text("\(status.name)  [\(String(status.symbol))]")
                }
            }
        }
    }

    private func choose(_ status: TaskStatus) {
        guard status.symbol != task.task.status else { return }
        if status.type == .cancelled {
            model?.taskCancel = TaskCancel(task: task, status: status.symbol)
        } else if status.type == .onHold {
            model?.taskWaiting = TaskWaiting(task: task, status: status.symbol, chosen: true)
        } else {
            withMotion(.snappy) { _ = store.setTaskStatus(task, to: status.symbol) }
        }
    }
}

/// A task to cancel, and the cancelled status it takes.
struct TaskCancel: Identifiable {
    var task: VaultTask
    var status: Character = "-"
    var id: String { task.id }
}

/// Asks why a task is cancelled before it is: one field, Return cancels the
/// task (without a reason when it is empty), Escape leaves it as it was.
struct CancelTaskSheet: View {
    var request: TaskCancel
    /// What cancels the task, given the reason; nil for the status menu's own write.
    var cancel: ((String) -> Void)?
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var reason = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cancel Task").font(.title3.weight(.semibold))
            Text(TaskRow.plain(request.task.task.text)).foregroundStyle(.secondary).lineLimit(2)
            TextField("Why? (optional)", text: $reason)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .accessibilityLabel("Reason")
            HStack {
                Spacer()
                Button("Don't Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Button("Cancel Task") {
                    withMotion(.snappy) {
                        if let cancel { cancel(reason) } else { store.setTaskStatus(request.task, to: request.status, reason: reason) }
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent).tint(Palette.red)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            reason = request.task.task.reason ?? ""
            focused = true
        }
    }
}

/// A status that is not one of the four defaults, by its name: "In Review".
struct TaskStatusBadge: View {
    var status: Character
    @Environment(VaultStore.self) private var store

    var body: some View {
        let found = store.index.statuses.status(status)
        if !found.isDefault {
            Text(found.name)
                .font(.caption2.weight(.semibold)).foregroundStyle(Palette.purple)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Palette.purple.opacity(0.14), in: Capsule())
                .lineLimit(1).fixedSize()
        }
    }
}

/// A task's reason under its text, muted, after a speech balloon.
struct TaskReasonLabel: View {
    var reason: String

    var body: some View {
        Label {
            Text(TaskRow.plain(reason))
        } icon: {
            Image(systemName: "text.bubble").accessibilityHidden(true)
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        .accessibilityLabel("Reason: \(TaskRow.plain(reason))")
    }
}
