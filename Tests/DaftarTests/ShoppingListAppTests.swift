import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// The shopping list as the app writes and shows it (`docs/specs/shopping-list.md`
/// in daftar-linux, the rules of 2026-12-31), on a made-up vault in a
/// temporary folder. The rules of the text itself are tested in the core.
@MainActor
@Suite(.serialized) struct ShoppingListAppTests {
    private let today = Day.today()
    private static let note = "## Food\n\n- [ ] Bread ➕ 2026-12-20\n- [x] Milk ✅ 2026-12-01\n\n## House\n\n- [ ] Lamp\n"
    private static let named = "[shopping]\nnote = \"Tasks/Shopping.md\"\n"

    private func vault(_ files: [String: String], config: String = named) throws -> (URL, VaultStore) {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-shopping-\(UUID().uuidString)")
        for (path, text) in files.merging([".daftar.toml": config], uniquingKeysWith: { $1 }) {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        return (root, store)
    }

    // MARK: The task lists

    @Test func theListsLeaveItOut() async throws {
        let ahead = today.adding(days: 1)
        let items = "- [ ] Lamp ⏳ \(today.adding(days: -26))\n- [ ] Rope 📅 \(today)\n- [/] Paint\n- [ ] Soap ⏳ \(today.adding(days: 2)) 🆔 soap1\n- [ ] Tea [waiting:: Sara]\n"
            + "- [ ] A ⏳ \(ahead)\n- [ ] B ⏳ \(ahead)\n"
        let files = ["Tasks/Shopping.md": items, "Tasks/Home.md": "- [ ] Call Sara ⏳ \(today)\n- [ ] Wash ⛔ soap1\n"]
        let (root, store) = try vault(files)
        let (other, whole) = try vault(files, config: "")
        defer { for root in [root, other] { try? FileManager.default.removeItem(at: root) } }

        let groups = store.taskGroups(today: today)
        #expect(groups.doTodayTasks(today: today).map(\.task.text) == ["Call Sara"])
        #expect(groups.slipped.isEmpty && groups.overdue.isEmpty && groups.waitingByWho.isEmpty && groups.inProgress.isEmpty)
        #expect(store.upcoming(today: today).isEmpty)
        #expect(store.lateTasks(today: today).isEmpty)
        let work = store.work
        #expect(work.ready(today: today).flatMap(\.tasks).map { work.tasks[$0].task.text } == ["Call Sara"])
        #expect(work.waiting().isEmpty && work.nextStart(today: today) == nil)
        #expect(LateReview(store: store, focus: nil).lightestDay(store) == ahead)
        let counts = await SidebarFacts.counts(store, day: today, updated: 0)
        #expect(counts.places.today == 1 && counts.places.overdue == 0 && counts.places.tasks == 1 && counts.places.waiting == 0)

        // What asks for a task by its name or its ID still finds it.
        #expect(work.withID("soap1").count == 1)
        #expect(work.tasks.indices.first { work.tasks[$0].task.text == "Wash" }.map(work.isBlocked) == true)
        #expect(store.index.tasks.contains { $0.task.text == "Rope" })
        #expect(DaftarTaskIntents.open(store).contains { $0.task.text == "Rope" })

        // With no setting every one is listed.
        #expect(whole.taskGroups(today: today).slipped.map(\.task.text) == ["Lamp"])
        #expect(Set(whole.taskGroups(today: today).doTodayTasks(today: today).map(\.task.text)) == ["Rope", "Paint", "Call Sara"])
        #expect(LateReview(store: whole, focus: nil).lightestDay(whole) != ahead)
        // The setting taken away while the app runs is followed at once.
        store.settings.follow(vault: "", root: root)
        #expect(store.taskGroups(today: today).slipped.map(\.task.text) == ["Lamp"])
        #expect(!store.upcoming(today: today).isEmpty && !store.work.waiting().isEmpty)
    }

    @Test func anEpicStillCountsIt() throws {
        let (root, store) = try vault([
            "Tasks/Shopping.md": "- [ ] Paint [epic:: [[Shed]]]\n- [x] Rope [epic:: [[Shed]]] ✅ 2026-12-01\n", "Shed.md": "---\ntype: epic\n---\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(store.work.progress("Shed.md").total == 2)
    }

    // MARK: Writing

    @Test func severalAreOneWriteWithOneUndo() throws {
        let (root, store) = try vault(["Tasks/Shopping.md": Self.note])
        defer { try? FileManager.default.removeItem(at: root) }
        store.addToShopping(["Eggs", "bread", "Soap"], section: "House")
        #expect(store.text(of: "Tasks/Shopping.md") == Self.note + "- [ ] Eggs ➕ \(today)\n- [ ] Soap ➕ \(today)\n")
        #expect(store.notice == "Added 2 items to House." && store.undoable.count == 1)
        #expect(store.undoLastEdit())
        #expect(store.text(of: "Tasks/Shopping.md") == Self.note)

        store.addToShopping(["Bread", "Eggs"], section: "House", move: true)
        let moved = Self.note.replacingOccurrences(of: "- [ ] Bread ➕ 2026-12-20\n", with: "")
        #expect(store.text(of: "Tasks/Shopping.md") == moved + "- [ ] Bread ➕ 2026-12-20\n- [ ] Eggs ➕ \(today)\n")
        #expect(store.undoLastEdit())
        #expect(store.text(of: "Tasks/Shopping.md") == Self.note)
    }

    @Test func oneUnderAnotherHeadingIsSaidAndNotWritten() throws {
        let (root, store) = try vault(["Tasks/Shopping.md": Self.note])
        defer { try? FileManager.default.removeItem(at: root) }
        var answer: VaultStore.ShoppingAnswer?
        store.addToShopping(["bread"], section: "House") { answer = $0 }
        #expect(answer == .elsewhere(.init(item: "bread", text: "Bread", section: "Food")))
        #expect(store.text(of: "Tasks/Shopping.md") == Self.note && store.undoable.isEmpty)
        store.addToShopping(["bread"]) { answer = $0 }
        #expect(answer == .onList && store.notice == "Bread is on the list already, under Food.")
        store.addToShopping(["Lamp", "Bread"])
        #expect(store.notice == "Every item is on the list already.")
    }

    @Test func anItemMovesAndComesBack() throws {
        let (root, store) = try vault(["Tasks/Shopping.md": Self.note])
        defer { try? FileManager.default.removeItem(at: root) }
        let bread = try #require(store.index.notes["Tasks/Shopping.md"]?.parsed.tasks.first)
        store.moveInShopping(bread, to: "Corner shop")
        #expect(store.text(of: "Tasks/Shopping.md")?.hasSuffix("- [ ] Lamp\n\n## Corner shop\n\n- [ ] Bread ➕ 2026-12-20\n") == true)
        #expect(store.notice == "Moved Bread to Corner shop.")
        #expect(store.undoLastEdit())
        #expect(store.text(of: "Tasks/Shopping.md") == Self.note)

        // Bought in another app meanwhile.
        let bought = Self.note.replacingOccurrences(of: "[ ] Bread", with: "[x] Bread")
        try bought.write(to: root.appending(path: "Tasks/Shopping.md"), atomically: true, encoding: .utf8)
        store.moveInShopping(bread, to: "House")
        #expect(store.noticeKind == .failure && store.text(of: "Tasks/Shopping.md") == bought)
    }

    @Test func aNoteThatIsNotThereIsMadeWithItsSection() throws {
        let (root, store) = try vault(["A.md": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        store.addToShopping(["Eggs", "Milk"], section: "Market")
        #expect(store.text(of: "Tasks/Shopping.md") == "## Market\n\n- [ ] Eggs ➕ \(today)\n- [ ] Milk ➕ \(today)\n")
    }

    // MARK: The page

    /// What is pasted goes through the field's own paste, from a pasteboard of the test's:
    /// a list opens the sheet and writes nothing, one line stays in the field.
    @Test func aPastedListIsShownFirst() async throws {
        let (root, store) = try vault(["Tasks/Shopping.md": Self.note])
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 800, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ShoppingListPage(model: WindowModel()).environment(store).frame(width: 800, height: 700))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        func spin() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        func eventually(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<100 where !condition() {
                if !window.isKeyWindow, window.attachedSheet == nil { window.makeKeyAndOrderFront(nil) }
                spin()
                try? await Task.sleep(for: .milliseconds(30))
            }
            return condition()
        }
        #expect(await eventually { window.firstResponder is NSTextView })
        let pasteboard = NSPasteboard(name: .init("daftar-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        func paste(_ text: String) throws {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            #expect(try #require(window.firstResponder as? NSTextView).readSelection(from: pasteboard, type: .string))
        }
        try paste("Eggs")
        spin()
        #expect(window.attachedSheet == nil && (window.firstResponder as? NSTextView)?.string == "Eggs")
        (window.firstResponder as? NSTextView)?.selectAll(nil)
        try paste("[11:58, 30/12/2026] Sara Example: Eggs\nSoap (jabón)")
        #expect(await eventually { window.attachedSheet != nil })
        #expect(store.text(of: "Tasks/Shopping.md") == Self.note)
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
    }

    @Test func theSheetsLinesAreItsItems() {
        #expect(ShoppingPasteSheet.items("Eggs\r\n\n  \nMilk: 2 bottles\n") == ["Eggs", "Milk: 2 bottles"])
        #expect(ShoppingPasteSheet.names([.init(item: "bread", text: "**Bread**", section: "Food"), .init(item: "tea", text: "Tea", section: "")]) == "Bread (Food), Tea")
    }

    /// `DAFTAR_VIEWS_PICTURE=/tmp/views` writes them as pictures.
    @Test func thePageAndTheSheetDraw() async throws {
        let (root, store) = try vault(["Tasks/Shopping.md": Self.note])
        defer { try? FileManager.default.removeItem(at: root) }
        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            let page = ShoppingListPage(model: WindowModel()).padding(32).background(Color(nsColor: .windowBackgroundColor)).environment(store)
            #expect(try await OffScreen.draw(page, size: CGSize(width: 800, height: 600), dark: dark, wait: 300, named: "shopping-sections" + suffix).pixelsWide > 0)
            let sheet = ShoppingPasteSheet(pasted: PastedItems(items: ["Eggs", "bread", "Lamp"], section: "House"), sections: ["Food", "House"]) { _ in }
                .background(Color(nsColor: .windowBackgroundColor)).environment(store)
            #expect(try await OffScreen.draw(sheet, size: CGSize(width: 520, height: 560), dark: dark, wait: 300, named: "shopping-paste" + suffix).pixelsWide > 0)
        }
    }
}
