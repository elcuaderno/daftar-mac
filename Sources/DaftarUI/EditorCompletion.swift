import AppKit
import DaftarCore

/// What the open link list knows beside its rows (`CompletionBar`, core):
/// the blocks offered that have no id yet, by row id. Each gets the id its
/// link names when its row is chosen.
struct CompletionState {
    var blocks: [String: NewBlock] = [:]

    struct NewBlock {
        var path: String
        var line: Int
        var text: String
        var id: String
    }
}

extension VaultStore {
    /// The shortest name that still finds [path] from [source], as Obsidian writes a link.
    func linkName(of path: String, from source: String) -> String {
        let title = Vault.title(of: path)
        if index.resolve(title, from: source) == path { return title }
        return Vault.isNote(path) ? String(path.dropLast(3)) : path
    }

    /// The `[epic:: …]` value that names the epic at [path] from the note
    /// [source]: `[[Name]]` when that finds it, else `[[Folder/Name|Name]]`,
    /// so a note of the same name (a company's folder note) is never the
    /// one a picked epic is written as, which would put the task in no epic.
    func epicLink(to path: String, from source: String) -> String {
        let name = linkName(of: path, from: source), title = Vault.title(of: path)
        return name == title ? "[[\(title)]]" : "[[\(name)|\(title)]]"
    }

    /// Copy Block Link from the file: for the reader, and for Neovim mode,
    /// where Neovim owns the buffer. The block at [line] gets an id when it
    /// has none, written as any edit of the app's own.
    func copyBlockLink(_ path: String, line: Int) {
        guard let text = text(of: path) else { return }
        let name = linkName(of: path, from: path)
        guard let block = BlockRefs.block(atLine: line, in: text) else {
            notice = "Put the cursor in a paragraph or a list item first."
            return
        }
        if block.kind == .heading { return copyLink("[[\(name)#\(LinkCompletion.anchor(block.text))]]") }
        if let id = block.id { return copyLink("[[\(name)#^\(id)]]") }
        let id = BlockRefs.newId(taken: BlockRefs.ids(in: text))
        if addBlockId(id, to: path, line: block.start, text: block.text) { copyLink("[[\(name)#^\(id)]]") }
    }

    /// Where Copy Block Link puts the link; a test gives its own.
    static var linkPasteboard = NSPasteboard.general

    func copyLink(_ link: String) {
        Self.linkPasteboard.clearContents()
        Self.linkPasteboard.setString(link, forType: .string)
        notice = "Copied \(link)"
    }
}

extension WindowModel {
    /// ⌥⌘B: a link to the block at the cursor on the pasteboard, the block
    /// given an id first when it has none.
    func copyBlockLink(store: VaultStore) {
        guard let path, !showsPage, Vault.isNote(path) else { return }
        if editing, NSApp.sendAction(#selector(NoteTextView.copyBlockLink(_:)), to: nil, from: nil) { return }
        guard let line = focused.cursorLine else {
            store.notice = "Click the paragraph to link to first."
            return
        }
        Task {
            await store.flushEditors()
            store.copyBlockLink(path, line: line)
        }
    }
}

extension EditorController {
    /// The rows of the link list [bar] of [view]; the blocks offered with
    /// no id go into the view's `completion`.
    func completionRows(for bar: CompletionBar, in view: NoteTextView) -> [LinkCompletion.Item] {
        let text = view.string as NSString
        guard NSMaxRange(bar.range) <= text.length else { return [] }
        switch bar.kind {
        case .tag:
            view.completion.blocks = [:]
            return LinkCompletion.tags(store.index.tags, matching: text.substring(with: bar.range))
        case .link:
            guard let query = LinkCompletion.query(in: text, at: NSMaxRange(bar.range))?.query else { return [] }
            let (items, blocks) = linkItems(query, body: view.string, newIds: true)
            view.completion.blocks = blocks
            return items
        }
    }

    /// The rows for a link typed after `[[`, the plain editor's and
    /// Neovim's alike; [body] is this note as it is typed. A block with no
    /// id gets one when it is chosen, and a name no note has gets a row
    /// that links it: only the plain editor's list, [newIds], offers them.
    func linkItems(_ query: LinkCompletion.Query, body: String, newIds: Bool) -> ([LinkCompletion.Item], [String: CompletionState.NewBlock]) {
        let source = path ?? ""
        var items: [LinkCompletion.Item] = []
        var blocks: [String: CompletionState.NewBlock] = [:]
        switch query {
        case .note(let typed):
            let notes = store.quickOpen(typed, recent: [], limit: 30).map { path in
                LinkCompletion.Note(
                    name: store.linkName(of: path, from: source), aliases: store.index.notes[path]?.parsed.aliases ?? [],
                    folder: newIds ? (path as NSString).deletingLastPathComponent : nil)
            }
            let name = typed.trimmingCharacters(in: .whitespaces)
            items = LinkCompletion.notes(notes, matching: typed, offerNew: newIds && !name.isEmpty && store.index.resolve(name, from: source) == nil)
        case .heading(let note, let typed):
            guard let target = target(of: note) else { break }
            // This note as it is typed, not as it was last saved.
            let headings = target == source ? NoteParser.parse(body).headings : store.index.notes[target]?.parsed.headings ?? []
            items = LinkCompletion.headings(headings, matching: typed, note: note)
        case .block(let note, let typed):
            guard let target = target(of: note), Vault.isNote(target) else { break }
            let text = target == source ? body : store.text(of: target) ?? ""
            var taken = BlockRefs.ids(in: text)
            for block in LinkCompletion.blocks(BlockRefs.blocks(in: text), matching: typed) where newIds || block.id != nil {
                let id = block.id ?? BlockRefs.newId(taken: taken)
                taken.insert(id)
                let item = LinkCompletion.item(for: block, id: id, note: note)
                guard !items.contains(where: { $0.id == item.id }) else { continue }
                items.append(item)
                if block.id == nil { blocks[item.id] = CompletionState.NewBlock(path: target, line: block.start, text: block.text, id: id) }
            }
        }
        return (items, blocks)
    }

    /// Neovim's `[[` and `#` completion: what is typed from `[[`, or from
    /// the `#` of a tag, to the cursor, and the rows as label and text to
    /// write. A block offered has an id already: giving one writes a file.
    func neovimCompletions(link typed: String?, tag: String?, body: String) -> [LinkCompletion.Item] {
        if let tag { return LinkCompletion.tags(store.index.tags, matching: tag) }
        guard let typed, let query = LinkCompletion.query(in: typed as NSString, at: (typed as NSString).length)?.query else { return [] }
        return linkItems(query, body: body, newIds: false).0
    }

    /// The note a link's note part names: this one when it is empty.
    private func target(of note: String) -> String? {
        note.trimmingCharacters(in: .whitespaces).isEmpty ? path : store.index.resolve(note, from: path ?? "")
    }

    /// A block chosen in the list that had no id gets the one its link
    /// names: in this editor when it is this note, else in its file, read
    /// again first.
    func giveId(_ block: CompletionState.NewBlock, in view: NoteTextView) {
        if block.path == path, session == nil {
            let text = view.string
            guard let found = BlockRefs.blocks(in: text).first(where: { $0.start == block.line && $0.text == block.text && $0.id == nil }),
                let insertion = BlockRefs.insertion(block.id, for: found, in: text)
            else {
                store.notice = "The block changed, so it got no id."
                return
            }
            view.insertKeepingSelection(insertion.text, at: insertion.offset)
            return
        }
        Task {
            await store.flushEditors()
            store.addBlockId(block.id, to: block.path, line: block.line, text: block.text)
        }
    }

    /// ⌥⌘B in the editor: the block at the cursor gets an id, as one step
    /// to undo, and its link goes on the pasteboard.
    func copyBlockLink() {
        guard let view, let path else { return }
        let text = view.string
        let line = text.utf16.prefix(view.selectedRange().location).count { $0 == 0x0A }
        if session != nil {
            Task {
                await flush()
                store.copyBlockLink(path, line: line)
            }
            return
        }
        let name = store.linkName(of: path, from: path)
        guard let block = BlockRefs.block(atLine: line, in: text) else {
            store.notice = "Put the cursor in a paragraph or a list item first."
            return
        }
        if block.kind == .heading { return store.copyLink("[[\(name)#\(LinkCompletion.anchor(block.text))]]") }
        if let id = block.id { return store.copyLink("[[\(name)#^\(id)]]") }
        let id = BlockRefs.newId(taken: BlockRefs.ids(in: text))
        guard let insertion = BlockRefs.insertion(id, for: block, in: text) else { return }
        view.insertKeepingSelection(insertion.text, at: insertion.offset)
        store.copyLink("[[\(name)#^\(id)]]")
    }
}

extension NoteTextView {
    @objc func copyBlockLink(_ sender: Any?) { controller?.copyBlockLink() }

    /// After a key: `#` or `^` in a link opens the note's headings or
    /// blocks, and a `#` at the start of a word the vault's tags -- at the
    /// start of a line once a letter follows it, since `# ` is a heading.
    func completeAfterTyping(_ typed: String) {
        guard extras.linkBar == nil else { return }
        let text = string as NSString
        let at = selectedRange().location
        if let link = LinkCompletion.query(in: text, at: at) {
            guard typed == "#" || typed == "^" else { return }
            if case .note = link.query { return }
            DispatchQueue.main.async { [weak self] in self?.complete(nil) }
            return
        }
        // The cheap test first: the rest reads the lines above for fences.
        let line = text.lineRange(for: NSRange(location: at, length: 0))
        let lead = text.substring(with: NSRange(location: line.location, length: at - line.location)).drop { $0 == " " || $0 == "\t" }
        guard typed == "#" || (typed.count == 1 && lead == "#" + typed) else { return }
        guard let tag = LinkCompletion.tagQuery(in: text, at: at), typed != "#" || tag.length == 0 else { return }
        DispatchQueue.main.async { [weak self] in self?.complete(nil) }
    }

    /// Puts [item] in place of what [bar] holds typed, as one step to undo:
    /// in a link the cursor then steps over the `]]` that `[[` put there,
    /// and a block chosen with no id gets one.
    func insertCompletion(_ item: LinkCompletion.Item, from bar: CompletionBar) {
        let block = completion.blocks[item.id]
        closeCompletion()
        let text = string as NSString
        guard NSMaxRange(bar.range) <= text.length else { return }
        var after = bar.range.location + (item.insert as NSString).length
        if bar.kind == .link, NSMaxRange(bar.range) + 2 <= text.length, text.substring(with: NSRange(location: NSMaxRange(bar.range), length: 2)) == "]]" {
            after += 2
        }
        breakUndoCoalescing()
        replace(bar.range, with: item.insert, select: NSRange(location: after, length: 0))
        breakUndoCoalescing()
        if let block { controller?.giveId(block, in: self) }
    }

    /// Puts [text] at [offset] as a step to undo; the selection stays on the
    /// same characters.
    func insertKeepingSelection(_ text: String, at offset: Int) {
        let range = NSRange(location: offset, length: 0)
        guard shouldChangeText(in: range, replacementString: text) else { return }
        var selection = selectedRange()
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        if selection.location >= offset { selection.location += (text as NSString).length }
        setSelectedRange(selection)
    }
}
