import AppKit
import SwiftTerm
import Testing

@testable import DaftarUI

/// The terminal pane and the clipboard: a program may write it, which is
/// said, and never read it.
@MainActor
@Suite(.serialized) struct TerminalGateTests {
    /// The program asks for the clipboard, then for the cursor's place, whose
    /// answer ends in `R`: what it heard up to there is all it was told.
    @Test func aProgramWritesTheClipboardAndNeverReadsIt() async throws {
        let heard = FileManager.default.temporaryDirectory.appending(path: "daftar-terminal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: heard) }
        // The person's own clipboard is put back.
        let board = NSPasteboard.general
        let before = board.string(forType: .string)
        defer {
            board.clearContents()
            if let before { board.setString(before, forType: .string) }
        }
        board.clearContents()
        board.setString("s3cret", forType: .string)

        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        var copies = 0
        let gate = TerminalGate(view: view) { copies += 1 }
        view.terminalDelegate = gate
        let copied = Data("copied".utf8).base64EncodedString()
        view.startProcess(executable: "/bin/bash", args: ["-c", """
            stty raw -echo; printf '\\033]52;c;?\\007'; sleep 0.3; printf '\\033]52;c;\(copied)\\007\\033[6n'
            IFS= read -r -d R answer; printf '%s' "$answer" > '\(heard.path).part'; mv '\(heard.path).part' '\(heard.path)'
            """])
        for _ in 0..<400 where !FileManager.default.fileExists(atPath: heard.path) || copies == 0 { try await Task.sleep(for: .milliseconds(25)) }
        let answer = try String(contentsOf: heard, encoding: .utf8)
        #expect(answer.hasPrefix("\u{1b}[") && !answer.contains("52;"), "\(answer.debugDescription)")
        #expect(board.string(forType: .string) == "copied")
        #expect(copies == 1)
        withExtendedLifetime(gate) {}
    }
}
