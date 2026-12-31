import DaftarCore
import SwiftUI

/// Shopping List (`docs/specs/shopping-list.md` in daftar-linux): the note
/// of `shopping.note` as what is to buy and what was bought before.
struct ShoppingListView: View {
    @Bindable var model: WindowModel

    var body: some View {
        ShoppingListPage(model: model, scrolls: true)
    }
}

/// The page itself, with no scroll view around it, so a test draws it off screen.
struct ShoppingListPage: View {
    @Bindable var model: WindowModel
    /// The page is its own scroll view with its header pinned (`PageScaffold`).
    var scrolls = false
    @Environment(VaultStore.self) private var store
    @ViewState private var typed = ""
    /// The items ticked while the page is open: they stay in their place, struck through.
    @ViewState private var ticked: Set<Ticked> = []
    /// The section chosen, or the one offered at the first add; nil until then, and gone with the page.
    @ViewState private var chosen: Chosen?
    /// The item found under another heading, and the section it was meant for.
    @ViewState private var found: Found?
    /// The lines pasted, looked at before anything is written.
    @ViewState private var pasted: PastedItems?
    /// The note's sections and the one offered, read once a change of the vault and not at each key.
    @ViewState private var sectionsMemo = Memo<SectionsKey, (all: [String], offered: String?)>()
    /// What the name being typed for a new section is for.
    @ViewState private var naming: Naming?
    @ViewState private var newName = ""
    @FocusState private var focused: Bool

    private struct Ticked: Hashable {
        var text: String
        var section: String

        init(_ item: ParsedTask) { (text, section) = (item.text, item.section) }
    }

    private struct SectionsKey: Equatable {
        var revision: Int
        var path: String?
    }

    private struct Chosen { var section: String? }

    private struct Found: Equatable {
        var item: ShoppingList.Look.Found
        var section: String
    }

    /// A new section for what is added, or for an item that moves there.
    private enum Naming { case adding, moving(ParsedTask) }

    /// A row's height: a target for a hand, not a pointer.
    private static let row: CGFloat = 56

    var body: some View {
        let statuses = store.index.statuses, path = store.settings.shoppingNote
        let tasks = path.flatMap { store.index.notes[$0]?.parsed.tasks } ?? []
        let places = places(path)
        let today = Day.today().description
        let sections = ShoppingList.toBuy(tasks, statuses: statuses) { $0.done == today && ticked.contains(Ticked($0)) }
        let struck = Set(ticked.map { ShoppingList.key($0.text) })
        let open = tasks.count { $0.isOpen(in: statuses) }
        PageScaffold(scrolls: scrolls) {
            PageHeaderView(title: "Shopping List", summary: path == nil ? "" : PageHeader.summary(.shopping(toBuy: open)), help: path) {
                if let path, store.index.files.contains(path) {
                    Button("Open Note") { model.open(path, store: store) }.help(path)
                }
            }
        } content: {
            if path != nil, !store.readOnly {
                VStack(alignment: .leading, spacing: 8) {
                    add(to: places.section)
                    sectionMenu(places)
                    if let found { foundRow(found) }
                }
            }
            if sections.isEmpty {
                EmptyStateView(state: EmptyStates.shopping(named: path != nil)) { model.run($0, store: store) }
            }
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 0) {
                    if !section.title.isEmpty {
                        Text(TaskText.plain(section.title)).font(.headline).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.items, id: \.line) { item in
                        row(item, path: path ?? "", bought: !item.isOpen(in: statuses), sections: places.all)
                        Divider()
                    }
                }
            }
            before(ShoppingList.boughtBefore(tasks, statuses: statuses).filter { !struck.contains(ShoppingList.key($0)) }, section: places.section)
        }
        .onAppear { focused = true }
        .onChange(of: path) { (ticked, chosen, found) = ([], nil, nil) }
        .sheet(item: $pasted, onDismiss: { focused = true }) { pasted in
            ShoppingPasteSheet(pasted: pasted, sections: places.all) { chosen = Chosen(section: $0) }
        }
        .alert("New Section", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) { naming in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Done") { named(naming) }
        } message: { _ in
            Text("A shop, most often. Its heading is written with its first item.")
        }
    }

    // MARK: The section

    /// The note's sections with the one chosen among them, and the one what is added goes to.
    private func places(_ path: String?) -> (all: [String], section: String?) {
        let read = sectionsMemo.value(for: SectionsKey(revision: store.revision, path: path)) {
            guard let path, store.index.files.contains(path), let text = store.text(of: path) else { return ([], nil) }
            return (ShoppingList.sections(text), ShoppingList.offered(text, statuses: store.index.statuses))
        }
        var all = read.all
        let section = chosen.map(\.section) ?? read.offered
        if let section, !all.contains(section) { all.append(section) }
        return (all, section)
    }

    private func sectionMenu(_ places: (all: [String], section: String?)) -> some View {
        Menu {
            ForEach(places.all, id: \.self) { name in
                Toggle(name, isOn: Binding { name == places.section } set: { _ in choose(name) })
            }
            if !places.all.isEmpty { Divider() }
            Button("New Section…") { name(for: .adding) }
        } label: {
            Label(places.section.map { "Add to \($0)" } ?? "Choose a Section", systemImage: "storefront")
        }
        .menuStyle(.button).buttonStyle(.borderless).fixedSize()
        .accessibilityLabel("Section")
        .accessibilityValue(places.section ?? "None")
    }

    private func choose(_ section: String) { (chosen, found) = (Chosen(section: section), nil) }

    private func name(for use: Naming) { (newName, naming) = ("", use) }

    private func named(_ use: Naming) {
        guard let section = ShoppingList.section(typed: newName) else { return }
        switch use {
        case .adding: choose(section)
        case .moving(let item): store.moveInShopping(item, to: section)
        }
    }

    /// An item typed that is to buy under another heading, with what brings it here.
    private func foundRow(_ found: Found) -> some View {
        HStack(spacing: 12) {
            let place = found.item.section.isEmpty ? "above the sections" : "under \(found.item.section)"
            Text("\(TaskRow.plain(found.item.text)) is on the list already, \(place).").font(.callout).subdued()
            Button("Move to \(found.section)") {
                store.addToShopping([found.item.text], section: found.section, move: true) { if $0 == .onList { self.found = nil } }
            }
            .buttonStyle(.borderless)
        }
    }

    // MARK: Adding

    private func add(to section: String?) -> some View {
        // An axis and room for more than one line, so what is pasted keeps its line breaks: with a
        // limit of one line AppKit makes them spaces. Return still adds.
        TextField("Add an item", text: $typed, axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .controlSize(.extraLarge)
            .lineLimit(1...3)
            .focused($focused)
            .onSubmit { add(typed, to: section) { typed = "" } }
            .onChange(of: typed) { review(typed, section: section) }
            .accessibilityHint("Return adds it to the list. Several lines pasted are shown first.")
    }

    /// Several lines in the field are a list from another app: shown first, and not written.
    private func review(_ text: String, section: String?) {
        guard SharedItems.isList(text) else { return }
        let items = SharedItems.of(text)
        typed = ""
        guard !items.isEmpty else { return store.report("Nothing to buy in what was pasted.", .info) }
        pasted = PastedItems(items: items, section: section)
    }

    private func add(_ item: String, to section: String?, written: @escaping () -> Void = {}) {
        guard !item.allSatisfy(\.isWhitespace) else { return }
        if chosen == nil { chosen = Chosen(section: section) }
        store.addToShopping([item], section: section) { answer in
            found = nil
            switch answer {
            case .onList:
                let key = ShoppingList.key(item)
                ticked = ticked.filter { ShoppingList.key($0.text) != key }
                written()
            case .elsewhere(let there):
                if let section { found = Found(item: there, section: section) }
                written()
            case .failed: break
            }
            // The field keeps the keys for the next item.
            focused = true
        }
    }

    private func row(_ item: ParsedTask, path: String, bought: Bool, sections: [String]) -> some View {
        let text = TaskRow.plain(item.text), mark = Ticked(item)
        return Button {
            if bought { ticked.remove(mark) } else { ticked.insert(mark) }
            store.toggleTask(path: path, line: item.line, status: item.status)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: bought ? "checkmark.square.fill" : "square")
                    .font(.title3).foregroundStyle(bought ? Palette.muted : Palette.accent)
                Text(text).font(.title3).strikethrough(bought).foregroundStyle(bought ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: Self.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.readOnly)
        .contextMenu {
            if !bought, !store.readOnly {
                Menu("Move to") {
                    let own = ShoppingList.name(ofHeading: item.section)
                    ForEach(sections.filter { $0 != own }, id: \.self) { name in
                        Button(name) { store.moveInShopping(item, to: name) }
                    }
                    Divider()
                    Button("New Section…") { name(for: .moving(item)) }
                }
            }
        }
        .environment(\.layoutDirection, TextDirection.startsRtl(item.text) ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityValue(bought ? "bought" : "to buy")
        .accessibilityAddTraits([.isButton, .isToggle])
    }

    @ViewBuilder private func before(_ items: [String], section: String?) -> some View {
        if !items.isEmpty, !store.readOnly {
            VStack(alignment: .leading, spacing: 8) {
                Text("Bought before").font(.headline).subdued().accessibilityAddTraits(.isHeader)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(items, id: \.self) { item in
                        Button(TaskRow.plain(item), systemImage: "plus") { add(item, to: section) }
                            .accessibilityLabel("Add \(TaskRow.plain(item))")
                    }
                }
            }
        }
    }
}

/// The items read in what was pasted, and the section they were pasted for.
struct PastedItems: Identifiable {
    let id = UUID()
    var items: [String]
    var section: String?
}

/// What was pasted into the shopping list, one item a line, to change before
/// any of it is written: the section it goes to, and what is on the list already.
struct ShoppingPasteSheet: View {
    var pasted: PastedItems
    var sections: [String]
    /// Hears the section the items went to.
    var onAdd: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var text = ""
    @ViewState private var section = ""
    @ViewState private var move = false
    /// The list's note, read once a change of the vault and not at each key.
    @ViewState private var noteMemo = Memo<Int, String>()

    private var items: [String] { Self.items(text) }

    /// The items of the sheet's [text], a line each, as they were left.
    static func items(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.allSatisfy(\.isWhitespace) }
    }

    var body: some View {
        let shop = ShoppingList.section(typed: section)
        let note = noteMemo.value(for: store.revision) { store.settings.shoppingNote.flatMap { store.text(of: $0) } ?? "" }
        let look = ShoppingList.look(items, in: note, section: shop, statuses: store.index.statuses)
        let count = look.new.count + (move ? look.elsewhere.count : 0)
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(symbol: "cart", colors: [Palette.accent], title: "Add Items", subtitle: "One item a line. Nothing is written before Add.")
            TextEditor(text: $text)
                .font(.title3)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 240)
                .insetPanel()
                .accessibilityLabel("Items, one a line")
            HStack {
                TextField("Section", text: $section, prompt: Text("No section"))
                    .textFieldStyle(.roundedBorder)
                Menu("Sections") {
                    ForEach(sections, id: \.self) { name in Button(name) { section = name } }
                }
                .fixedSize().disabled(sections.isEmpty)
            }
            if !look.here.isEmpty { Text("On the list already: \(Self.names(look.here))").font(.callout).subdued() }
            if !look.elsewhere.isEmpty {
                Text("To buy in another section: \(Self.names(look.elsewhere))").font(.callout).subdued()
                Toggle("Move them here", isOn: $move)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Button(count == 0 ? "Add" : "Add \(Spoken.count(count, "Item"))") { add(to: shop) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .tint(Palette.accent)
                    .disabled(count == 0)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { (text, section) = (pasted.items.joined(separator: "\n"), pasted.section ?? "") }
    }

    /// `Bread (Food), Lamp`.
    static func names(_ found: [ShoppingList.Look.Found]) -> String {
        found.map { TaskRow.plain($0.text) + ($0.section.isEmpty ? "" : " (\($0.section))") }.joined(separator: ", ")
    }

    private func add(to shop: String?) {
        store.addToShopping(items, section: shop, move: move) { answer in
            guard answer != .failed else { return }
            onAdd(shop)
            dismiss()
        }
    }
}
