import AppKit
import DaftarCore

/// The link list: notes after `[[`, a note's headings after `#`, its blocks
/// after `^`, and the vault's tags after a word's `#`, drawn as the slash
/// list is. Like it, the list never has the keys: the text view gives it
/// the few it uses (`completionKey`). The rules are `CompletionBar` (core).
final class CompletionList: NSView {
    weak var textView: NoteTextView?
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static let width: CGFloat = 340
    static let rowHeight: CGFloat = 32
    /// At most this many rows show; the rest scroll.
    static let most = 8

    private(set) var bar: CompletionBar
    private let rows = CompletionRows()
    /// How far the rows are scrolled.
    private var scrolled: CGFloat = 0

    init(bar: CompletionBar) {
        self.bar = bar
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -5)
        self.shadow = shadow
        rows.list = self
        rows.wantsLayer = true
        rows.layer?.cornerRadius = 11
        rows.layer?.masksToBounds = true
        addSubview(rows)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(name)
        show(bar, force: true)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func updateLayer() {
        layer?.backgroundColor = NSPalette.background.cgColor
        layer?.borderColor = NSPalette.selection.cgColor
    }

    /// The list as [bar] has it now, the chosen row in view.
    func show(_ bar: CompletionBar, force: Bool = false) {
        let changed = force || bar.rows != self.bar.rows
        self.bar = bar
        if changed {
            scrolled = 0
            setFrameSize(NSSize(width: Self.width, height: CGFloat(min(bar.rows.count, Self.most)) * Self.rowHeight + 8))
            rows.frame = bounds.insetBy(dx: 1, dy: 1)
        }
        reveal(bar.chosen)
        rows.needsDisplay = true
    }

    /// What the list is called.
    var name: String { bar.kind == .tag ? "Tags" : "Links" }

    /// A row as VoiceOver says it: its title and its folder or count.
    static func spoken(_ item: LinkCompletion.Item) -> String {
        let title = item.kind == .newNote ? "New note \(item.title)" : item.title
        return [title, item.detail ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func accessibilityChildren() -> [Any]? {
        bar.rows.enumerated().map { index, item in
            DrawnRow(Self.spoken(item), in: self, frame: frame(of: index).offsetBy(dx: 1, dy: 1 - scrolled), selected: index == bar.chosen) { [weak self] in
                self?.write(index)
            }
        }
    }

    private var contentHeight: CGFloat { CGFloat(bar.rows.count) * Self.rowHeight }

    /// Where row [index] is, from the top of the list's content.
    func frame(of index: Int) -> NSRect {
        NSRect(x: 0, y: 4 + CGFloat(index) * Self.rowHeight, width: rows.bounds.width, height: Self.rowHeight)
    }

    private func reveal(_ chosen: Int) {
        guard bar.rows.indices.contains(chosen) else { return }
        let frame = frame(of: chosen)
        let visible = rows.bounds.height
        if frame.minY - 4 < scrolled { scrolled = frame.minY - 4 }
        if frame.maxY + 4 > scrolled + visible { scrolled = frame.maxY + 4 - visible }
        scrolled = max(0, min(scrolled, contentHeight + 8 - visible))
    }

    override func scrollWheel(with event: NSEvent) {
        let most = max(0, contentHeight + 8 - rows.bounds.height)
        scrolled = max(0, min(most, scrolled - event.scrollingDeltaY))
        rows.needsDisplay = true
    }

    /// The row at [point] of the list.
    func row(at point: NSPoint) -> Int? {
        let inRows = rows.convert(point, from: self)
        let index = Int(floor((inRows.y + scrolled - 4) / Self.rowHeight))
        return bar.rows.indices.contains(index) && inRows.y >= 0 ? index : nil
    }

    /// A click on a row writes it. The keys stay in the text.
    override func mouseDown(with event: NSEvent) {
        guard let index = row(at: convert(event.locationInWindow, from: nil)) else { return }
        write(index)
    }

    private func write(_ index: Int) {
        var bar = bar
        bar.choose(index)
        textView?.insertChosenCompletion(bar)
    }

    /// Each kind of row's picture.
    static func symbol(_ kind: LinkCompletion.Item.Kind) -> (name: String, color: NSColor) {
        switch kind {
        case .note: ("doc.text", NSPalette.link)
        case .alias: ("arrow.turn.down.right", NSPalette.link)
        case .newNote: ("plus.circle", NSPalette.green)
        case .heading: ("number", NSPalette.heading3)
        case .block: ("paragraphsign", NSPalette.purple)
        case .tag: ("tag", NSPalette.accent)
        }
    }

    fileprivate func drawRows(in dirty: NSRect) {
        let em: CGFloat = 14
        let titleFont = NSFont.systemFont(ofSize: em)
        let small = NSFont.systemFont(ofSize: em * 0.82)
        for (index, item) in bar.rows.enumerated() {
            let frame = frame(of: index).offsetBy(dx: 0, dy: -scrolled)
            guard frame.intersects(dirty) else { continue }
            if index == bar.chosen {
                NSPalette.accent.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: frame.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
            }
            let symbol = Self.symbol(item.kind)
            let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [symbol.color]))
            if let icon = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = icon.size, scale = min(16 / max(size.width, 1), 16 / max(size.height, 1), 1.4)
                let box = NSSize(width: size.width * scale, height: size.height * scale)
                icon.draw(in: NSRect(x: 12 + (16 - box.width) / 2, y: frame.midY - box.height / 2, width: box.width, height: box.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let truncating = NSMutableParagraphStyle()
            truncating.lineBreakMode = .byTruncatingHead
            var detailWidth: CGFloat = 0
            if let detail = item.detail, !detail.isEmpty {
                let text = NSAttributedString(string: detail, attributes: [.font: small, .foregroundColor: index == bar.chosen ? NSPalette.text : NSPalette.secondaryText, .paragraphStyle: truncating])
                let size = text.size()
                // A long folder gives way to the title: at most 40% of the row, cut at its start.
                detailWidth = min(size.width, (frame.width - 50) * 0.4)
                text.draw(in: NSRect(x: frame.maxX - 12 - detailWidth, y: frame.midY - size.height / 2, width: detailWidth, height: size.height))
            }
            let tail = NSMutableParagraphStyle()
            tail.lineBreakMode = .byTruncatingTail
            let title = NSAttributedString(string: item.title, attributes: [.font: titleFont, .foregroundColor: item.kind == .newNote ? NSPalette.muted : NSPalette.text, .paragraphStyle: tail])
            let height = title.size().height
            let right = frame.maxX - 12 - (detailWidth > 0 ? detailWidth + 10 : 0)
            title.draw(in: NSRect(x: 38, y: frame.midY - height / 2, width: max(0, right - 38), height: height))
        }
    }
}

/// The rows of the link list, cut to the list's corners.
private final class CompletionRows: NSView {
    weak var list: CompletionList?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { list?.drawRows(in: dirtyRect) }
}

extension NoteTextView {
    /// `[[`, ⌘K, a `#` or `^` in a link, a tag's `#`, and ⌥Escape or F5: the
    /// link list opens where the caret is in a link or a tag, in the plain
    /// editor with one cursor. Anywhere else nothing opens: the system's
    /// list of words (which Escape would show) is not this editor's.
    override func complete(_ sender: Any?) {
        guard controller != nil, !vimActive, !hasManyCursors, isEditable, selectedRange().length == 0 else { return }
        guard let bar = CompletionBar(string as NSString, caret: selectedRange().location) else { return closeCompletion() }
        extras.linkBar = bar
        refreshCompletion()
    }

    func closeCompletion() {
        guard extras.linkBar != nil || extras.linkList != nil else { return }
        extras.linkBar = nil
        extras.linkList?.removeFromSuperview()
        extras.linkList = nil
        extras.speaker.closes()
        completion = CompletionState()
    }

    /// The text or the caret changed: the list asks for its rows again, or
    /// closes when the caret left the link or the tag.
    func followCompletion() {
        guard let bar = extras.linkBar else { return }
        let selection = selectedRange()
        guard selection.length == 0, !hasManyCursors, let next = bar.following(string as NSString, caret: selection.location) else { return closeCompletion() }
        guard next.range != bar.range else { return }
        extras.linkBar = next
        refreshCompletion()
    }

    /// The rows for what is typed now, and the list under the typed text.
    private func refreshCompletion() {
        guard let bar = extras.linkBar, let controller else { return }
        let next = bar.showing(controller.completionRows(for: bar, in: self))
        extras.linkBar = next
        showCompletionList()
    }

    /// The list 4 px under the typed text, its start edge where the typed
    /// text starts; over it when there is no room below; inside the editor
    /// by 8 px. With no row it hides, and the list still listens.
    private func showCompletionList() {
        guard let bar = extras.linkBar, !bar.rows.isEmpty, let start = letterCaret(at: bar.start) else {
            extras.linkList?.isHidden = true
            extras.speaker.closes()
            return
        }
        let list = extras.linkList ?? {
            let list = CompletionList(bar: bar)
            list.textView = self
            addSubview(list)
            extras.linkList = list
            return list
        }()
        list.show(bar)
        let visible = visibleRect
        var origin = NSPoint(x: start.minX, y: start.maxY + 4)
        if origin.y + list.frame.height > visible.maxY - 8, start.minY - 4 - list.frame.height >= visible.minY + 8 { origin.y = start.minY - 4 - list.frame.height }
        origin.x = max(visible.minX + 8, min(origin.x, visible.maxX - list.frame.width - 8))
        list.setFrameOrigin(origin)
        list.isHidden = false
        speak(list)
    }

    private func speak(_ list: CompletionList) {
        let bar = list.bar
        extras.speaker.shows(list.name, rows: bar.rows.count, chosen: bar.choice.map(CompletionList.spoken), at: bar.chosen)
    }

    /// The keys the list uses while it shows rows: Down and Up (⌃N and ⌃P
    /// are the same commands) choose, Return and Tab write the chosen row,
    /// Escape closes it and leaves the text. True when the key was the list's.
    func completionKey(_ selector: Selector) -> Bool {
        guard var bar = extras.linkBar else { return false }
        switch selector {
        case #selector(cancelOperation(_:)):
            closeCompletion()
            return true
        case #selector(moveDown(_:)), #selector(moveUp(_:)):
            guard !bar.rows.isEmpty else { return false }
            bar.move(by: selector == #selector(moveDown(_:)) ? 1 : -1)
            extras.linkBar = bar
            extras.linkList?.show(bar)
            if let list = extras.linkList { speak(list) }
            return true
        case #selector(insertNewline(_:)), #selector(insertTab(_:)):
            guard bar.choice != nil else { return false }
            insertChosenCompletion(bar)
            return true
        default:
            return false
        }
    }

    /// Writes [bar]'s chosen row, as one step to undo.
    func insertChosenCompletion(_ bar: CompletionBar) {
        guard let item = bar.choice else { return }
        insertCompletion(item, from: bar)
    }
}
