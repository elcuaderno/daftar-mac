import Foundation
import Testing

@testable import DaftarCore

/// What a clone may have without a question, and what the person's answer
/// covers (`docs/specs/git-trust.md` in daftar-linux).
@Suite struct GitTrustTests {
    /// The keys asked about, of a config written as `key = value` lines.
    func asked(_ lines: String...) -> [String] {
        let config = lines.map { $0.replacing(" = ", with: "\n", maxReplacements: 1) + "\0" }.joined()
        return GitTrust.asked(config: config).map(\.text)
    }

    @Test func aPlainCloneAsksNothing() {
        #expect(asked(
            "core.repositoryformatversion = 0", "core.filemode = true", "core.bare = false", "core.ignorecase = true",
            "core.fsmonitor = true", "remote.origin.url = git@github.com:you/notes.git", "remote.origin.fetch = +refs/heads/*:refs/remotes/origin/*",
            "remote.mirror.url = https://example.com/notes.git", "remote.mirror.pushurl = ssh://git@example.com/notes.git",
            "branch.main.remote = origin", "branch.main.merge = refs/heads/main", "branch.wip/a.b.remote = .", "remote.pushdefault = mirror",
            "user.email = a@example.com", "daftar.readonly = true", "commit.gpgsign"
        ).isEmpty)
    }

    @Test func whatCouldRunAProgramIsAsked() {
        for line in [
            "core.fsmonitor = touch x", "core.sshcommand = ssh -i k", "core.hookspath = .githooks", "core.askpass = x", "core.gitproxy = x",
            "core.editor = x", "core.pager = x", "core.worktree = /", "sequence.editor = x", "gpg.program = x", "gpg.ssh.program = x",
            "gpg.ssh.defaultkeycommand = x", "credential.helper = !x", "credential.https://example.com.helper = x", "filter.x.clean = x",
            "diff.x.command = x", "diff.external = x", "merge.x.driver = x", "remote.origin.uploadpack = x", "remote.origin.vcs = x",
            "url.x.insteadof = y", "include.path = x", "includeif.gitdir:~/.path = x", "branch.main.mergeoptions = -s x",
            "protocol.ext.allow = always", "alias.status = !x", "submodule.x.update = !x", "extensions.worktreeconfig = true", "daftarx.y = 1",
        ] {
            #expect(asked(line) == [line], "\(line)")
        }
        #expect(asked("http.https://example.com/.extraheader = AUTHORIZATION: token") == ["http.https://example.com/.extraheader = (hidden)"])
    }

    /// A push to a folder runs that folder's hooks here, and a remote with
    /// no address is a folder of its name.
    @Test func aRemoteThatIsAFolderOrACommandIsAsked() {
        for address in ["/tmp/x.git", "../x.git", "file:///tmp/x.git", "ext::sh -c x", "-x:y", "x", "./a:b"] {
            #expect(asked("remote.origin.url = \(address)") == ["remote.origin.url = \(address)"], "\(address)")
        }
        #expect(asked("branch.main.remote = evil") == ["branch.main.remote = evil"])
        #expect(asked("remote.pushdefault = evil", "remote.evil.fetch = x") == ["remote.pushdefault = evil"])
    }

    @Test func theCloneIsReadWithNothingRun() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "daftar-trust-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appending(path: "vault"), marker = base.appending(path: "ran")
        try FileManager.default.createDirectory(at: root.appending(path: "Folder/Inner"), withIntermediateDirectories: true)
        let git = Git(root: root)
        try await git.run(["init", "-q", "-b", "main"])
        #expect(await GitTrust.read(git) == [])
        try await Git(root: root.appending(path: "Folder/Inner")).run(["init", "-q"])
        try await git.run(["config", "core.fsmonitor", "touch '\(marker.path)'"])
        let hook = root.appending(path: ".git/hooks/pre-commit")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: hook)
        #expect(await GitTrust.read(git)?.map(\.key) == ["core.fsmonitor", "repository"])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        #expect(await GitTrust.read(git)?.map(\.text) == [
            "core.fsmonitor = touch '\(marker.path)'", "Hook: pre-commit", "Another repository inside: Folder/Inner",
        ])
        // Another text under the hook's name is another hook; what a file the config includes says is read too.
        let before = await GitTrust.read(git)
        try Data("#!/bin/sh\nother\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        #expect(await GitTrust.read(git) != before)
        try Data("[core]\n\tpager = x\n".utf8).write(to: root.appending(path: ".git/more"))
        try await git.run(["config", "include.path", "more"])
        #expect(await GitTrust.read(git)?.map(\.key).filter { $0 != "core.fsmonitor" } == ["include.path", "core.pager", "hook", "repository"])
        // A work tree's own config is read as the clone's is.
        try await git.run(["config", "extensions.worktreeConfig", "true"])
        try await git.run(["config", "--worktree", "core.editor", "x"])
        #expect(await GitTrust.read(git)?.map(\.text).contains("core.editor = x") == true)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(await GitTrust.read(Git(root: base.appending(path: "none"))) == nil)
    }

    @Test func anAnswerCoversWhatWasShown() {
        let a = GitTrust.Item(key: "core.fsmonitor", value: "x"), b = GitTrust.Item(key: "hook", value: "pre-commit")
        var book = GitTrust.Book()
        #expect(book.answer(for: [], of: "/v") == .trusted)
        #expect(book.answer(for: [a], of: "/v") == .ask)
        book.accept([a], of: "/v")
        #expect(book.answer(for: [a], of: "/v") == .trusted)
        // Something new asks again; something that went does not.
        #expect(book.answer(for: [a, b], of: "/v") == .ask)
        #expect(book.answer(for: [GitTrust.Item(key: "core.fsmonitor", value: "y")], of: "/v") == .ask)
        #expect(book.answer(for: [], of: "/v") == .trusted)
        #expect(book.answer(for: [a], of: "/other") == .ask)
        // A no is kept, until there is something new or a yes.
        book.refuse([a, b], of: "/v")
        #expect(book.answer(for: [a, b], of: "/v") == .refused)
        book.accept([a, b], of: "/v")
        #expect(book.answer(for: [a, b], of: "/v") == .trusted)
    }

    @Test func theVaultsKnownBeforeTheQuestionAreTrustedAsTheyAre() throws {
        let state = FileManager.default.temporaryDirectory.appending(path: "daftar-trust-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: state) }
        let a = GitTrust.Item(key: "core.hookspath", value: ".githooks"), secret = GitTrust.Item(key: "http.extraheader", value: "s3cret")
        var book = GitTrust.Book.read(in: state, known: ["/old"])
        #expect(book.answer(for: [a, secret], of: "/old") == .trusted)
        #expect(book.answer(for: [a], of: "/new") == .ask)
        book.write(in: state)
        // With the file there, a vault put on the list later is not known.
        var again = GitTrust.Book.read(in: state, known: ["/old", "/new"])
        #expect(again == book)
        #expect(again.answer(for: [a, GitTrust.Item(key: "core.editor", value: "x")], of: "/old") == .ask)
        #expect(again.answer(for: [a], of: "/new") == .ask)
        #expect(try !String(contentsOf: GitTrust.Book.file(in: state), encoding: .utf8).contains("s3cret"))
        // A file that cannot be read trusts none.
        try Data("{".utf8).write(to: GitTrust.Book.file(in: state))
        var broken = GitTrust.Book.read(in: state, known: ["/old"])
        #expect(broken.answer(for: [a], of: "/old") == .ask)
    }
}
