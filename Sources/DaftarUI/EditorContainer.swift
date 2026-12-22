import AppKit
import DaftarCore

/// The editor and a bar under it: the words of the note or of the
/// selection, and in Neovim mode the mode and the command line, as
/// Neovim's own status and command lines are. Outside Neovim mode the bar
/// is quiet: on the page's own colour, 20 points high, its numbers faint.
final class EditorContainer: NSView {
    let scroll: NSScrollView
    let bar = StatusBar()
    private let mode = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    let counts = NSTextField(labelWithString: "")
    private(set) var barHeight: NSLayoutConstraint!

    /// The bar's heights: Neovim's mode chip and message need the band.
    static let quietHeight: CGFloat = 20
    static let neovimHeight: CGFloat = 24

    /// The last counts given, drawn again when the bar's state changes.
    private var shown: (words: Int, characters: Int, selectedWords: Int?, selectedCharacters: Int?)?
    /// The bar shows Neovim's mode: its band and its coloured numbers.
    private(set) var neovim = false
    /// Focus mode: the counts hide while typing and come back under the pointer.
    var hidesCountsWhileTyping = false {
        didSet { if !hidesCountsWhileTyping { countsHidden = false } }
    }
    private(set) var countsHidden = false {
        didSet { if countsHidden != oldValue { counts.alphaValue = countsHidden ? 0 : 1 } }
    }
    /// The pointer is over the bar: the characters show too.
    private(set) var pointerOver = false {
        didSet { if pointerOver != oldValue { redrawCounts() } }
    }
    var onLayout: (() -> Void)?

    init(scroll: NSScrollView) {
        self.scroll = scroll
        super.init(frame: .zero)
        for view in [scroll, bar, mode, message, counts] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroll)
        addSubview(bar)
        bar.addSubview(mode)
        bar.addSubview(message)
        bar.addSubview(counts)
        counts.alignment = .right
        counts.setContentCompressionResistancePriority(.required, for: .horizontal)
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSPalette.background.cgColor
        bar.onPointer = { [weak self] over in
            guard let self else { return }
            self.pointerOver = over
            if over { self.countsHidden = false }
        }
        mode.font = Fonts.code(size: 11)
        mode.textColor = NSPalette.background
        mode.wantsLayer = true
        mode.layer?.cornerRadius = 4
        mode.alignment = .center
        message.font = Fonts.code(size: 12)
        message.textColor = NSPalette.text
        message.lineBreakMode = .byTruncatingTail
        // The message is cut at the counts, and never asks for more width:
        // `:w`'s line ("Note.md" 151L, 17485B [w]) made the editor wider
        // than its pane, the note wrapped again, and the view was at another
        // part of it. Below `fittingSizeCompression`, so SwiftUI does not
        // count it in the editor's size.
        message.setContentCompressionResistancePriority(.init(NSLayoutConstraint.Priority.fittingSizeCompression.rawValue - 1), for: .horizontal)
        barHeight = bar.heightAnchor.constraint(equalToConstant: Self.quietHeight)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor),
            barHeight,
            mode.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            mode.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            mode.widthAnchor.constraint(greaterThanOrEqualToConstant: 64),
            message.leadingAnchor.constraint(equalTo: mode.trailingAnchor, constant: 10),
            message.trailingAnchor.constraint(lessThanOrEqualTo: counts.leadingAnchor, constant: -12),
            message.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            counts.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            counts.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        mode.isHidden = true
    }

    /// The note's counts: "1,204 words", with "12 of" over a selection and
    /// the characters while there is a selection or the pointer is on the
    /// bar; under the pointer, words, characters and the reading time.
    func setCounts(words: Int, characters: Int, selectedWords: Int?, selectedCharacters: Int?) {
        shown = (words, characters, selectedWords, selectedCharacters)
        redrawCounts()
    }

    /// Minutes to read [words], at 230 a minute, never under one.
    static func readingMinutes(_ words: Int) -> Int { max(1, Int((Double(words) / 230).rounded())) }

    private func redrawCounts() {
        guard let shown else { return }
        let (words, characters, selectedWords, selectedCharacters) = shown
        let minutes = Self.readingMinutes(words)
        counts.toolTip = "\(words.formatted()) word\(words == 1 ? "" : "s"), \(characters.formatted()) character\(characters == 1 ? "" : "s"), about \(minutes) minute\(minutes == 1 ? "" : "s") to read"
        if neovim {
            return colouredCounts(words: words, characters: characters, selectedWords: selectedWords, selectedCharacters: selectedCharacters)
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let out = NSMutableAttributedString()
        func add(_ text: String, _ color: NSColor) {
            out.append(NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: font]))
        }
        func part(_ selected: Int?, _ total: Int, _ unit: String) {
            // Only the selected number stands out, a step brighter than the rest.
            if let selected { add(selected.formatted(), NSPalette.text); add(" of ", NSPalette.secondaryText) }
            add(total.formatted() + " " + unit + (total == 1 ? "" : "s"), NSPalette.secondaryText)
        }
        part(selectedWords, words, "word")
        if selectedCharacters != nil || pointerOver {
            add("  ·  ", NSPalette.faint)
            part(selectedCharacters, characters, "character")
        }
        counts.attributedStringValue = out
    }

    /// Neovim mode's counts, on its band: the numbers in the accent colours.
    private func colouredCounts(words: Int, characters: Int, selectedWords: Int?, selectedCharacters: Int?) {
        let number = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let label = NSFont.systemFont(ofSize: 11)
        let out = NSMutableAttributedString()
        func add(_ text: String, _ color: NSColor, _ font: NSFont) {
            out.append(NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: font]))
        }
        func part(_ selected: Int?, _ total: Int, _ unit: String, _ color: NSColor) {
            if let selected {
                add(selected.formatted(), color, number)
                add(" of ", NSPalette.muted, label)
            }
            add(total.formatted(), selected == nil ? color : NSPalette.muted, number)
            add(" " + unit + (total == 1 ? "" : "s"), NSPalette.muted, label)
        }
        part(selectedWords, words, "word", NSPalette.accent)
        add("  ·  ", NSPalette.faint, label)
        part(selectedCharacters, characters, "character", NSPalette.link)
        counts.attributedStringValue = out
    }

    required init?(coder: NSCoder) { nil }

    /// Neovim's command line, floating near the top of the editor while it
    /// is open, as Neovide setups show it; nil hides it.
    func setCommandLine(_ line: NeovimSession.CommandLine?, blurred: Bool = true) {
        guard let line else {
            commandPanel?.removeFromSuperview()
            commandPanel = nil
            return
        }
        let fresh = commandPanel == nil
        let panel = commandPanel ?? {
            let panel = CommandLinePanel()
            panel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(panel, positioned: .above, relativeTo: scroll)
            let wide = panel.widthAnchor.constraint(equalTo: scroll.widthAnchor, multiplier: 0.8)
            wide.priority = .defaultHigh
            NSLayoutConstraint.activate([
                panel.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 28),
                panel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
                wide,
                panel.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
                panel.heightAnchor.constraint(equalToConstant: 38),
            ])
            commandPanel = panel
            return panel
        }()
        // The keys stay in the text: the line's opening and a new prompt are said, not each letter.
        if fresh || panel.line.prefix != line.prefix { say(CommandLinePanel.spoken(line)) }
        panel.blurred = blurred
        panel.line = line
    }

    /// How the command line and Neovim's messages are said; a test keeps the words.
    var say: @MainActor (String) -> Void = announce

    private(set) var commandPanel: CommandLinePanel?

    /// Nil hides the mode: the editor is not in Neovim mode.
    func setStatus(_ text: String?, mode name: String?) {
        setNeovim(name != nil)
        guard let name else {
            mode.isHidden = true
            message.stringValue = ""
            return
        }
        mode.isHidden = false
        mode.stringValue = " \(name) "
        let color: NSColor = switch name {
        case "INSERT": NSPalette.link
        case "VISUAL", "V-LINE", "V-BLOCK": NSPalette.purple
        case "REPLACE": NSPalette.red
        default: NSPalette.accent
        }
        mode.layer?.backgroundColor = color.cgColor
        let text = text ?? ""
        if !text.isEmpty, text != message.stringValue { say(text) }
        message.stringValue = text
    }

    /// Neovim mode's band, or the quiet bar.
    private func setNeovim(_ on: Bool) {
        guard on != neovim else { return }
        neovim = on
        barHeight.constant = on ? Self.neovimHeight : Self.quietHeight
        effectiveAppearance.performAsCurrentDrawingAppearance { bar.layer?.backgroundColor = barColour.cgColor }
        if on { countsHidden = false }
        redrawCounts()
    }

    private var barColour: NSColor { neovim ? NSPalette.panel : NSPalette.background }

    /// A key was typed: in focus mode the counts go until the pointer comes to the bar.
    func noteTyping() {
        if hidesCountsWhileTyping, !neovim, !pointerOver { countsHidden = true }
    }

    override func layout() {
        super.layout()
        if let view = scroll.documentView as? NoteTextView, let offset = view.extras.pendingCenter, scroll.contentView.bounds.height >= 1,
            view.selectedRange().length == 0, view.selectedRange().location == offset
        {
            // The scroll view and the text are laid out after this view: lay
            // them out now, or they would clamp the scroll back to the top.
            scroll.layoutSubtreeIfNeeded()
            view.center(offset)
        }
        if let view = scroll.documentView as? NoteTextView, view.extras.pendingScroll, scroll.contentView.bounds.height >= 1 {
            scroll.layoutSubtreeIfNeeded()
            view.scrollAfterLayout()
        }
        onLayout?()
    }

    /// A layer's colour is fixed when it is set: the bar takes the theme again.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            bar.layer?.backgroundColor = barColour.cgColor
        }
        redrawCounts()
    }
}

/// The bar under the editor, which says when the pointer comes and goes.
final class StatusBar: NSView {
    var onPointer: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { onPointer?(true) }
    override func mouseExited(with event: NSEvent) { onPointer?(false) }
}
