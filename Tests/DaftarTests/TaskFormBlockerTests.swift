import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// The task form's Save with a blocker picked in it (`docs/specs/work-items.md`
/// in daftar-linux, 3.3): the blocker gets its ID and the task its `⛔` in one
/// pass after the editors save, so the `⛔` never names an ID no task has.
@MainActor
@Suite(.serialized) struct TaskFormBlockerTests {
    let root: URL
    let store: VaultStore
    static let note = "---\nprefix: hu\n---\n- [ ] A\n- [ ] B\n"

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-blocker-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: root.appending(path: "Tasks"), withIntermediateDirectories: true)
        try Self.note.write(to: root.appending(path: "Tasks/T.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    var file: URL { root.appending(path: "Tasks/T.md") }
    var text: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    func task(_ words: String) throws -> VaultTask { try #require(store.index.tasks.first { $0.task.text == words }) }

    /// B's form with A picked as its blocker, under the ID the form drew.
    func picked(_ drawn: String) throws -> (fields: TaskFields, edit: (path: String, line: Int, before: TaskFields), blockers: [String: VaultTask]) {
        let b = try task("B")
        let before = try #require(TaskLine.fields("- [ ] B"))
        var fields = before
        fields.dependsOn = [drawn]
        return (fields, (b.path, b.task.line, before), [drawn: try task("A")])
    }

    /// An editor is open, so Save waits for it: [flush] is what it saves.
    func editorOpen(_ flush: @escaping () -> Void) -> AnyObject {
        final class Editor {}
        let editor = Editor()
        store.flushers[ObjectIdentifier(editor)] = flush
        return editor
    }

    func waitForWrite(from before: String) async throws {
        for _ in 0..<100 where text == before { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(50))
    }

    @Test func theBlockerAndTheTaskAreWrittenTogether() throws {
        let form = try picked("hu-ab12")
        #expect(store.saveTaskForm(form.fields, blockers: form.blockers, edit: form.edit) == .saved)
        #expect(text == "---\nprefix: hu\n---\n- [ ] A 🆔 hu-ab12\n- [ ] B ⛔ hu-ab12\n")
    }

    @Test func aBlockerThatChangedRefusesTheSave() throws {
        let form = try picked("hu-ab12")
        try "---\nprefix: hu\n---\n- [ ] A, changed\n- [ ] B\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(store.saveTaskForm(form.fields, blockers: form.blockers, edit: form.edit) == .blockerChanged("A"))
        #expect(!text.contains("⛔"))
    }

    @Test func aBlockerThatChangedWhileAnEditorSavedRefusesTheSaveToo() async throws {
        let form = try picked("hu-ab12")
        let changed = "---\nprefix: hu\n---\n- [ ] A, changed\n- [ ] B\n"
        let editor = editorOpen { [file] in try? changed.write(to: file, atomically: true, encoding: .utf8) }
        defer { store.flushers[ObjectIdentifier(editor)] = nil }
        #expect(store.saveTaskForm(form.fields, blockers: form.blockers, edit: form.edit) == .saved)
        for _ in 0..<100 where store.noticeKind != .failure { try await Task.sleep(for: .milliseconds(20)) }
        // B does not wait on an ID no task has, and the refusal is said.
        #expect(text == changed)
        #expect(store.noticeKind == .failure && store.notice?.contains("could not be given an ID") == true)
    }

    @Test func aBlockerThatHasAnIdByThenIsTheOneWaitedOn() async throws {
        let form = try picked("hu-ab12")
        let given = "---\nprefix: hu\n---\n- [ ] A 🆔 hu-zz99\n- [ ] B\n"
        let editor = editorOpen { [file] in try? given.write(to: file, atomically: true, encoding: .utf8) }
        defer { store.flushers[ObjectIdentifier(editor)] = nil }
        #expect(store.saveTaskForm(form.fields, blockers: form.blockers, edit: form.edit) == .saved)
        try await waitForWrite(from: Self.note)
        for _ in 0..<100 where !text.contains("⛔") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(text == "---\nprefix: hu\n---\n- [ ] A 🆔 hu-zz99\n- [ ] B ⛔ hu-zz99\n")
    }
}
