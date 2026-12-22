import DaftarCore
import Foundation
import Testing

@testable import DaftarUI

/// A folder opened as a vault runs no command of its `.git` before the
/// person says so, on made-up vaults (`docs/specs/git-trust.md` in daftar-linux).
@MainActor
@Suite(.serialized) struct GitTrustStoreTests {
    let base: URL
    let vault: URL
    let marker: URL
    let config: URL

    init() async throws {
        base = FileManager.default.temporaryDirectory.appending(path: "daftar-git-trust-\(UUID().uuidString)").standardizedFileURL
        vault = base.appending(path: "Vault")
        marker = base.appending(path: "ran")
        config = base.appending(path: "config/config.toml")
        for folder in [vault, base.appending(path: "config")] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "# Alpha\n".write(to: vault.appending(path: "Alpha.md"), atomically: true, encoding: .utf8)
        let git = Git(root: vault)
        try await git.run(["init", "-q", "-b", "main"])
        try await git.run(["config", "core.fsmonitor", "touch '\(marker.path)'; false"])
    }

    var ran: Bool { FileManager.default.fileExists(atPath: marker.path) }

    func store(known: Bool = false) throws -> VaultStore {
        try ((known ? "vaults = [\"\(vault.path)\"]\n" : "") + "[git]\npull_on_launch = true\n").write(to: config, atomically: true, encoding: .utf8)
        return VaultStore(settings: AppSettings(url: config), openVault: false)
    }

    func waits(_ until: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if until() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    @Test func aFolderFromElsewhereRunsNothingUntilTheAnswer() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = try store()
        store.open(vault)
        #expect(await waits { store.gitAsked && !store.loading })
        #expect(store.gitWaits.map(\.key) == ["core.fsmonitor"])
        #expect(!store.isRepository && store.index.files == ["Alpha.md"])
        await store.sync()
        await store.refreshStatus()
        #expect(!ran)
        #expect(DaftarCLI.withoutGit.withLock { $0.contains(vault.path) })
        // No: git stays off, now and at the next start, with no second question.
        await store.answerGit(false)
        #expect(!store.gitAsked && !store.isRepository && !ran)
        let next = VaultStore(settings: AppSettings(url: config), openVault: false)
        next.open(vault)
        #expect(await waits { !next.gitWaits.isEmpty })
        #expect(!next.gitAsked && !next.isRepository && !ran)
        // Yes, from Settings: git runs, and the vault opens so from now on.
        await next.answerGit(true)
        #expect(next.isRepository && next.gitWaits.isEmpty && ran)
        #expect(!DaftarCLI.withoutGit.withLock { $0.contains(vault.path) })
        // A key the app writes for the person is not asked about; one from elsewhere is, before the sync.
        #expect(await next.setCloneConfig("core.sshCommand", "ssh -i /keys/x -o IdentitiesOnly=yes") == nil)
        await next.sync()
        #expect(next.isRepository && !next.gitAsked)
        try await Git(root: vault).run(["config", "core.hooksPath", ".githooks"])
        await next.sync()
        #expect(next.gitAsked && !next.isRepository)
        #expect(next.gitWaits.contains { $0.key == "core.hookspath" })
    }

    @Test func aVaultTheAppKnewIsTrusted() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let store = try store(known: true)
        store.open(vault)
        #expect(await waits { store.isRepository })
        #expect(!store.gitAsked && store.gitWaits.isEmpty)
    }
}
