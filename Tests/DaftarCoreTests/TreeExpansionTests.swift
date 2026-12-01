import Foundation
import Testing

@testable import DaftarCore

@Suite struct TreeExpansionTests {
    @Test func aPathsFoldersTheOutermostFirst() {
        #expect(TreeExpansion.ancestors(of: "A/B/Note.md") == ["A", "A/B"])
        #expect(TreeExpansion.ancestors(of: "Note.md").isEmpty)
        #expect(TreeExpansion.ancestors(of: "").isEmpty)
        #expect(TreeExpansion.ancestors(of: "Avee Health/Plan.md") == ["Avee Health"])
        // A folder is in its parents, not in itself.
        #expect(TreeExpansion.ancestors(of: "A/B") == ["A"])
    }

    @Test func revealingOpensEveryFolderAboveAndChangesNothingTwice() {
        let tree = TreeExpansion(open: ["Other"])
        let shown = tree.revealing("A/B/Note.md")
        #expect(shown.open == ["Other", "A", "A/B"])
        // The same value, so nothing that watches it is drawn again.
        #expect(shown.revealing("A/B/Note.md") == shown)
        #expect(shown.revealing("A/Other.md") == shown)
        #expect(tree.revealing("Top.md") == tree)
    }

    @Test func aFolderTogglesAndIsSet() {
        var tree = TreeExpansion()
        #expect(!tree.isOpen("A"))
        tree = tree.toggled("A")
        #expect(tree.isOpen("A"))
        tree = tree.toggled("A")
        #expect(!tree.isOpen("A"))
        #expect(tree.setting("A", open: true).setting("A", open: true).open == ["A"])
        #expect(tree.setting("A", open: false) == tree)
    }

    @Test func aRenamedFolderStaysOpenUnderItsNewName() {
        let tree = TreeExpansion(open: ["Old", "Old/Sub", "Keep"])
        let moves = ["Old/Plan.md": "New/Plan.md", "Old/Sub/Deep.md": "New/Sub/Deep.md"]
        let after = tree.following(moves)
        #expect(after.open.isSuperset(of: ["New", "New/Sub", "Keep"]))
        // The folder that is gone leaves with the prune.
        #expect(after.pruned(to: ["New", "New/Sub", "Keep"]).open == ["New", "New/Sub", "Keep"])
    }

    @Test func aFolderMovedIntoAnotherStaysOpenThere() {
        let tree = TreeExpansion(open: ["A", "A/C"])
        let after = tree.following(["A/C/Note.md": "B/C/Note.md"]).pruned(to: ["A", "B", "B/C"])
        #expect(after.open == ["A", "B", "B/C"])
    }

    @Test func aRenamedNoteMovesNoFolder() {
        let tree = TreeExpansion(open: ["A"])
        #expect(tree.following(["A/Old.md": "A/New.md"]) == tree)
        #expect(tree.following([:]) == tree)
        // A shut folder stays shut wherever it goes.
        #expect(TreeExpansion().following(["A/Note.md": "B/Note.md"]) == TreeExpansion())
    }

    @Test func aFolderThatIsGoneIsForgotten() {
        let tree = TreeExpansion(open: ["A", "A/B", "Gone", "Gone/Deep"])
        #expect(tree.pruned(to: ["A", "A/B", "C"]).open == ["A", "A/B"])
        #expect(tree.pruned(to: ["A", "A/B", "Gone", "Gone/Deep"]) == tree)
        #expect(tree.pruned(to: []).open.isEmpty)
    }

    @Test func theFoldersOfATree() {
        let tree = [
            TreeNode(path: "A", name: "A", children: [
                TreeNode(path: "A/B", name: "B", children: []),
                TreeNode(path: "A/Note.md", name: "Note", children: nil),
            ]),
            TreeNode(path: "Top.md", name: "Top", children: nil),
        ]
        #expect(TreeExpansion.folders(in: tree) == ["A", "A/B"])
    }

    @Test func itComesBackFromItsFile() {
        let tree = TreeExpansion(open: ["Notes", "Notes/Work", "پوشه"], tags: true, areas: false)
        #expect(TreeExpansion(data: tree.data) == tree)
        // The folders are written in order, so the file changes only when the tree does.
        #expect(String(decoding: tree.data, as: UTF8.self).contains("\"Notes\",\n    \"Notes\\/Work\""))
        // A file that cannot be read, or an older one, gives the defaults.
        #expect(TreeExpansion(data: Data("not json".utf8)) == TreeExpansion())
        #expect(TreeExpansion(data: Data(#"{"open": ["A"]}"#.utf8)) == TreeExpansion(open: ["A"], tags: nil, areas: true))
    }

    /// `sidebar.tags_folded` is how Tags starts: until the person opens or
    /// shuts it, when their choice is kept, whatever the setting says.
    @Test func tagsStartAsTheVaultSaysAndStayAsLeft() {
        let fresh = TreeExpansion(data: Data(#"{"open": []}"#.utf8))
        #expect(!fresh.tagsOpen(folded: true) && fresh.tagsOpen(folded: false))
        // Not written while not chosen, so a later setting still applies.
        #expect(!String(decoding: fresh.data, as: UTF8.self).contains("tags"))
        var shut = fresh
        shut.tags = false
        let read = TreeExpansion(data: shut.data)
        #expect(!read.tagsOpen(folded: false) && !read.tagsOpen(folded: true))
    }

    @Test func aFolderNoteIsItsFoldersRow() {
        #expect(TreeExpansion.row(of: "Work/Clients/Clients.md") == "Work/Clients")
        #expect(TreeExpansion.row(of: "Work/Work.md") == "Work")
        #expect(TreeExpansion.row(of: "Work/Clients/Acme.md") == "Work/Clients/Acme.md")
        #expect(TreeExpansion.row(of: "Work.md") == "Work.md")
        #expect(TreeExpansion.row(of: "Work/Clients.md") == "Work/Clients.md")
    }
}
