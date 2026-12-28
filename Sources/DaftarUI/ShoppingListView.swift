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
    /// The items ticked while the page is open (`ShoppingList.key`): they stay in their place, struck through.
    @ViewState private var ticked: Set<String> = []
    @FocusState private var focused: Bool

    /// A row's height: a target for a hand, not a pointer.
    private static let row: CGFloat = 56

    var body: some View {
        let statuses = store.index.statuses, path = store.settings.shoppingNote
        let tasks = path.flatMap { store.index.notes[$0]?.parsed.tasks } ?? []
        let today = Day.today().description
        let sections = ShoppingList.toBuy(tasks, statuses: statuses) { $0.done == today && ticked.contains(ShoppingList.key($0.text)) }
        let open = tasks.count { $0.isOpen(in: statuses) }
        PageScaffold(scrolls: scrolls) {
            PageHeaderView(title: "Shopping List", summary: path == nil ? "" : PageHeader.summary(.shopping(toBuy: open)), help: path) {
                if let path, store.index.files.contains(path) {
                    Button("Open Note") { model.open(path, store: store) }.help(path)
                }
            }
        } content: {
            if path != nil, !store.readOnly { add }
            if sections.isEmpty {
                EmptyStateView(state: EmptyStates.shopping(named: path != nil)) { model.run($0, store: store) }
            }
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 0) {
                    if !section.title.isEmpty {
                        Text(TaskText.plain(section.title)).font(.headline).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.items, id: \.line) { item in
                        row(item, path: path ?? "", bought: !item.isOpen(in: statuses))
                        Divider()
                    }
                }
            }
            before(ShoppingList.boughtBefore(tasks, statuses: statuses).filter { !ticked.contains(ShoppingList.key($0)) })
        }
        .onAppear { focused = true }
        .onChange(of: path) { ticked = [] }
    }

    private var add: some View {
        TextField("Add an item", text: $typed)
            .textFieldStyle(.roundedBorder)
            .controlSize(.extraLarge)
            .focused($focused)
            .onSubmit { add(typed) { typed = "" } }
            .accessibilityHint("Return adds it to the list")
    }

    private func add(_ item: String, written: @escaping () -> Void = {}) {
        guard !item.allSatisfy(\.isWhitespace) else { return }
        store.addToShopping(item) { added in
            if added {
                ticked.remove(ShoppingList.key(item))
                written()
            }
            // The field keeps the keys for the next item.
            focused = true
        }
    }

    private func row(_ item: ParsedTask, path: String, bought: Bool) -> some View {
        let text = TaskRow.plain(item.text), key = ShoppingList.key(item.text)
        return Button {
            if bought { ticked.remove(key) } else { ticked.insert(key) }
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
        .environment(\.layoutDirection, TextDirection.startsRtl(item.text) ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityValue(bought ? "bought" : "to buy")
        .accessibilityAddTraits([.isButton, .isToggle])
    }

    @ViewBuilder private func before(_ items: [String]) -> some View {
        if !items.isEmpty, !store.readOnly {
            VStack(alignment: .leading, spacing: 8) {
                Text("Bought before").font(.headline).subdued().accessibilityAddTraits(.isHeader)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(items, id: \.self) { item in
                        Button(TaskRow.plain(item), systemImage: "plus") { add(item) }
                            .accessibilityLabel("Add \(TaskRow.plain(item))")
                    }
                }
            }
        }
    }
}
