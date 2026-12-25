import AppKit
import SwiftTerm
import SwiftUI

/// One shell for one window, started in the vault's folder the first time
/// the pane opens. It lives in the window's model, so hiding the pane does
/// not end the shell.
@MainActor
final class TerminalSession: NSObject, LocalProcessTerminalViewDelegate {
    private(set) var view: LocalProcessTerminalView?
    private(set) var title = "Terminal"
    /// The palette the view was painted in.
    private var painted: String?
    /// The view keeps its delegate weakly, so the session holds it.
    private var gate: TerminalGate?
    /// Hears that a program in the pane wrote the clipboard.
    var copied: (() -> Void)?

    func view(in folder: URL?, dark: Bool) -> LocalProcessTerminalView {
        if let view {
            if painted != Self.palette(dark: dark) { paint(view, dark: dark) }
            return view
        }
        let view = LocalProcessTerminalView(frame: .zero)
        view.font = Fonts.code(size: CGFloat(AppSettings.shared.terminalFontSize))
        view.processDelegate = self
        let gate = TerminalGate(view: view) { [weak self] in self?.copied?() }
        view.terminalDelegate = gate
        self.gate = gate
        paint(view, dark: dark)
        start(view, in: folder)
        self.view = view
        return view
    }

    /// The person's own login shell, as Terminal.app starts it.
    private func start(_ view: LocalProcessTerminalView, in folder: URL?) {
        let configured = AppSettings.shared.shell
        let shell = configured.isEmpty ? ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh" : configured
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Daftar"
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        let name = "-" + (shell.split(separator: "/").last.map(String.init) ?? "zsh")
        view.startProcess(
            executable: shell, args: [], environment: environment.map { "\($0.key)=\($0.value)" },
            execName: name, currentDirectory: folder?.path ?? NSHomeDirectory())
    }

    private static func palette(dark: Bool) -> String {
        dark ? AppSettings.shared.darkPalette.rawValue : AppSettings.shared.lightPalette.rawValue
    }

    /// The dark or the light palette, as everywhere else in the app; naz soft is naz here.
    private func paint(_ view: LocalProcessTerminalView, dark: Bool) {
        painted = Self.palette(dark: dark)
        let theme = NSPalette.theme(light: AppSettings.shared.lightPalette, dark: AppSettings.shared.darkPalette, isDark: dark)
        func themed(_ value: UInt32) -> UInt32 { theme?.color(value) ?? value }
        let palette: [UInt32] = dark
            ? [0x3A3A35, 0xFF5070, 0xA0FF40, 0xF0E890, 0x40D0FF, 0xF0A0F0, 0x80E5FF, 0xD0D0D0,
               0x707080, 0xFF7088, 0x20FFA0, 0xFFE040, 0x60D8FF, 0xFF69B4, 0xB8FFD0, 0xF5F5F0]
            : [0x2A2A28, 0xC01030, 0x5A7A00, 0x8A6A00, 0x0070A0, 0x8040A0, 0x00707A, 0x6A6A62,
               0x4A4A46, 0xC01030, 0x0A7A48, 0xA85200, 0x0070A0, 0xB02A70, 0x00707A, 0x2A2A28]
        view.installColors(palette.map { Self.terminalColor(themed($0)) })
        view.nativeBackgroundColor = Self.color(themed(dark ? 0x282826 : 0xEFEDE6))
        view.nativeForegroundColor = Self.color(themed(dark ? 0xF5F5F0 : 0x2A2A28))
        view.caretColor = Self.color(themed(dark ? 0xFFB040 : 0xA85200))
        view.selectedTextBackgroundColor = Self.color(themed(dark ? 0x4A4A4A : 0xD8D5CC))
    }

    // A function of its own, with its types said: inside the map, the compiler of CI gave up on it.
    private static func terminalColor(_ value: UInt32) -> SwiftTerm.Color {
        let red = UInt16((value >> 16) & 0xFF)
        let green = UInt16((value >> 8) & 0xFF)
        let blue = UInt16(value & 0xFF)
        return SwiftTerm.Color(red8: red, green8: green, blue8: blue)
    }

    private static func color(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    // The shell is gone: the next time the pane opens, a new one starts.
    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        MainActor.assumeIsolated {
            view?.removeFromSuperview()
            view = nil
            gate = nil
        }
    }

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}

/// Stands between the terminal and its view, which would give the clipboard
/// to any program that asks (OSC 52), one on a host reached with `ssh` or
/// the text of a file shown with `cat` too. A read is never answered. A
/// write is made, since Neovim and tmux copy so, and it is said, so the next
/// paste is no surprise. Everything else goes on to the view, as SwiftTerm
/// asks of a delegate that takes its place: read `TerminalViewDelegate`
/// again when SwiftTerm is updated.
@MainActor
final class TerminalGate: TerminalViewDelegate {
    private weak var view: LocalProcessTerminalView?
    private let copied: () -> Void

    init(view: LocalProcessTerminalView, copied: @escaping () -> Void) {
        self.view = view
        self.copied = copied
    }

    func clipboardRead(source: TerminalView) -> Data? { nil }

    func clipboardCopy(source: TerminalView, content: Data) {
        guard let view, !content.isEmpty else { return }
        view.clipboardCopy(source: source, content: content)
        copied()
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        view?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }
    func setTerminalTitle(source: TerminalView, title: String) { view?.setTerminalTitle(source: source, title: title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        view?.hostCurrentDirectoryUpdate(source: source, directory: directory)
    }
    func send(source: TerminalView, data: ArraySlice<UInt8>) { view?.send(source: source, data: data) }
    func scrolled(source: TerminalView, position: Double) { view?.scrolled(source: source, position: position) }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) { view?.rangeChanged(source: source, startY: startY, endY: endY) }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) { view?.requestOpenLink(source: source, request: request) }
    func bell(source: TerminalView, style: BellStyle) { view?.bell(source: source, style: style) }
    func progressReport(source: TerminalView, report: Terminal.ProgressReport) { view?.progressReport(source: source, report: report) }
    func notification(source: TerminalView, title: String, body: String) { view?.notification(source: source, title: title, body: body) }
    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
        view?.programStatusChanged(source: source, records: records)
    }
    func selectionFinished(source: TerminalView) { view?.selectionFinished(source: source) }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) { view?.iTermContent(source: source, content: content) }

    // Kitty's own clipboard protocol, which the view refuses: `processDelegate` offers nothing.
    func kittyClipboardCapabilities(source: TerminalView) -> KittyClipboardCapabilities {
        view?.kittyClipboardCapabilities(source: source) ?? []
    }
    func kittyClipboardAvailableMimeTypes(source: TerminalView, location: KittyClipboardLocation) -> [String]? {
        view?.kittyClipboardAvailableMimeTypes(source: source, location: location)
    }
    func kittyClipboardRead(source: TerminalView, location: KittyClipboardLocation, mimeType: String) -> KittyClipboardReadResult? {
        view?.kittyClipboardRead(source: source, location: location, mimeType: mimeType)
    }
    func kittyClipboardWrite(source: TerminalView, location: KittyClipboardLocation, content: KittyClipboardWriteContent) -> KittyClipboardWriteResult {
        view?.kittyClipboardWrite(source: source, location: location, content: content) ?? .unsupported
    }
    func kittyClipboardRequestPermission(source: TerminalView, request: KittyClipboardPermissionRequest) -> KittyClipboardPermissionResult {
        view?.kittyClipboardRequestPermission(source: source, request: request) ?? .deny
    }
}

struct TerminalPane: NSViewRepresentable {
    var session: TerminalSession
    var folder: URL?
    @Environment(\.colorScheme) private var scheme
    @Environment(VaultStore.self) private var store

    func makeNSView(context: Context) -> NSView {
        let holder = NSView()
        attach(to: holder)
        return holder
    }

    func updateNSView(_ holder: NSView, context: Context) {
        attach(to: holder)
    }

    private func attach(to holder: NSView) {
        let store = store
        session.copied = { [weak store] in store?.report("A program in the terminal copied to the clipboard", .info) }
        let view = session.view(in: folder, dark: scheme == .dark)
        guard view.superview !== holder else { return }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 6),
            view.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            view.topAnchor.constraint(equalTo: holder.topAnchor, constant: 4),
            view.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
        ])
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    }
}
