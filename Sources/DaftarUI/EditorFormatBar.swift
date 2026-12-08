import AppKit
import DaftarCore

/// The format bar: bold, italic, highlight, code, strike and a link to a
/// note, over the selected text (`editor.format_bar`, docs/specs/look.md in
/// daftar-linux). Its buttons run the editor's own commands, the ones ⌘B and
/// the others run, so a click is one undo step as a key is. It never takes
/// the keys from the text.
final class FormatBar: NSView {
    weak var textView: NoteTextView?
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A button's symbol, what it says under the pointer (the Format menu's
    /// name and key, `FormatCommand.help`), and the marker it wraps the
    /// selection in; nil is `[[ ]]`.
    static let items: [(symbol: String, help: String, marker: String?)] = [
        ("bold", "bold", "**"), ("italic", "italic", "*"), ("highlighter", "highlight", "=="), ("chevron.left.forwardslash.chevron.right", "code", "`"),
        ("strikethrough", "strikethrough", "~~"), ("link", "link", nil),
    ].map { ($0.0, FormatCommand.named($0.1)?.help ?? $0.1, $0.2) }

    /// The highlight's colours, as the slash bar writes them: the circle after `==`, none for the default.
    static let colours: [(title: String, circle: String?)] = [
        ("Default (Key Point)", nil), ("Red (Trap)", "🔴"), ("Orange (Perishable)", "🟠"), ("Green (Guarantee)", "🟢"), ("Blue (Misconception)", "🔵"), ("Purple (Contested)", "🟣"),
    ]

    private(set) var buttons: [FormatBarButton] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 9
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        self.shadow = shadow
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        for (index, item) in Self.items.enumerated() {
            let button = FormatBarButton(symbol: item.symbol, help: item.help) { [weak self] in self?.press(index) }
            if item.marker == "==" {
                button.menu = colourMenu()
                button.holdsMenu = true
                button.setAccessibilityCustomActions(Self.colours.map { colour in
                    NSAccessibilityCustomAction(name: "Highlight \(colour.title)") { [weak self] in
                        self?.textView?.highlight(circle: colour.circle)
                        return true
                    }
                })
            }
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
        addSubview(stack)
        setFrameSize(stack.fittingSize)
        stack.frame = bounds
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("Format")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The palette's colours, as the window's appearance has them now.
    override func updateLayer() {
        layer?.backgroundColor = NSPalette.panel.cgColor
        layer?.borderColor = NSPalette.selection.cgColor
    }

    /// The highlighter's menu: a click and hold, or a right click, picks the colour.
    private func colourMenu() -> NSMenu {
        let menu = NSMenu(title: "Highlight")
        for (index, colour) in Self.colours.enumerated() {
            let item = NSMenuItem(title: colour.title, action: #selector(pickColour(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        return menu
    }

    @objc func pickColour(_ sender: NSMenuItem) {
        guard Self.colours.indices.contains(sender.tag) else { return }
        textView?.highlight(circle: Self.colours[sender.tag].circle)
    }

    func press(_ index: Int) {
        guard let textView, Self.items.indices.contains(index) else { return }
        if let marker = Self.items[index].marker { textView.wrap(marker) } else { textView.insertLink() }
    }

    /// Each button pressed in when the key would take its marks off the selection (`InlineFormat.isWrapped`).
    func showActive(in text: NSString, selection: NSRange) {
        for (button, item) in zip(buttons, Self.items) {
            button.active = item.marker.map { InlineFormat.isWrapped(marker: $0, in: text, selection: selection) } ?? false
        }
    }
}

/// A button of the format bar: an SF Symbol in a 28 by 26 point place, a
/// rounded fill under the pointer and the accent's when it is pressed in.
/// It never takes the focus from the text.
final class FormatBarButton: NSView {
    private let symbol: String
    private let action: () -> Void
    /// A click and hold opens the menu, as Safari's back button does.
    var holdsMenu = false
    var active = false {
        didSet {
            guard active != oldValue else { return }
            needsDisplay = true
            setAccessibilityValue(active ? "on" : "off")
        }
    }
    private(set) var hovered = false {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    static let size = NSSize(width: 28, height: 26)

    init(symbol: String, help: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.action = action
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        toolTip = help
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(help)
        widthAnchor.constraint(equalToConstant: Self.size.width).isActive = true
        heightAnchor.constraint(equalToConstant: Self.size.height).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var intrinsicContentSize: NSSize { Self.size }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {
        if holdsMenu, let menu, let window {
            // Held for 0.45 s with no mouse up: the menu.
            let up = window.nextEvent(matching: [.leftMouseUp], until: Date(timeIntervalSinceNow: 0.45), inMode: .eventTracking, dequeue: true)
            if up == nil { return popUp(menu) }
        }
        action()
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu { popUp(menu) } else { super.rightMouseDown(with: event) }
    }

    private func popUp(_ menu: NSMenu) {
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 4), in: self)
    }

    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 1, dy: 1)
        if active {
            NSPalette.accent.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        } else if hovered {
            NSPalette.selection.setFill()
            NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        }
        let colour = active ? NSPalette.accent : NSPalette.text
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(paletteColors: [colour]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        let size = image.size
        image.draw(
            in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height), from: .zero,
            operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

extension NoteTextView {
    /// Whether the selection is one the bar formats: some text of one
    /// paragraph, in the plain editor (Neovim owns its own text), with one cursor.
    var formatsSelection: Bool {
        let range = selectedRange()
        guard range.length > 0, !vimActive, !hasManyCursors, controller?.store.settings.formatBar != false else { return false }
        return !(string as NSString).substring(with: range).contains("\n")
    }

    /// The bar over the start of the selection, or under its end when there
    /// is no room above; gone with the selection.
    func showFormatBar() {
        guard formatsSelection, let start = letterCaret(at: selectedRange().location) else {
            extras.formatBar?.isHidden = true
            return
        }
        let bar = extras.formatBar ?? {
            let bar = FormatBar()
            bar.textView = self
            addSubview(bar)
            extras.formatBar = bar
            return bar
        }()
        bar.showActive(in: string as NSString, selection: selectedRange())
        let visible = visibleRect
        var origin = NSPoint(x: start.minX, y: start.minY - bar.frame.height - 6)
        if origin.y < visible.minY + 2, let end = letterCaret(at: NSMaxRange(selectedRange())) { origin.y = end.maxY + 6 }
        origin.x = max(visible.minX + 4, min(origin.x, visible.maxX - bar.frame.width - 4))
        bar.setFrameOrigin(origin)
        bar.isHidden = false
    }
}
