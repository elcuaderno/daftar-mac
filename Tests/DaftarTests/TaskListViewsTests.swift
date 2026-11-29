import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// Where `TaskListViewsTests.picture` writes Today and the board, when asked:
/// `DAFTAR_TASKS_PICTURE=/tmp/tasks swift test --filter TaskListViewsTests/picture`
/// writes `/tmp/tasks-today.png` and `/tmp/tasks-empty.png` (a vault with
/// no task), drawn by the view itself with no window on screen: the page
/// with no scroll view around it, which an off-screen snapshot leaves
/// blank. The board is not drawn this way: its columns are glass in a
/// scroll view.
private let tasksPicture = ProcessInfo.processInfo.environment["DAFTAR_TASKS_PICTURE"]

/// The lists of tasks as the views draw them, on a made-up vault: projects
/// that fold, sub-tasks under their parents, a plan that slipped apart
/// from a deadline that was missed.
@MainActor
@Suite(.serialized) struct TaskListViewsTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-tasklists-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Tasks"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "Learning"), withIntermediateDirectories: true)
        let today = Day.today()
        func day(_ offset: Int) -> String { today.adding(days: offset).description }
        try """
            [tasks]
            folders = ["Tasks"]

            [tasks.statuses.in_review]
            symbol = "r"
            name = "In Review"
            type = "IN_PROGRESS"
            """.write(to: root.appending(path: ".daftar.toml"), atomically: true, encoding: .utf8)
        var work = "## Kit\n"
        work += "- [ ] Order the **shelf** brackets — see [[Shelf Plan]] ⏳ \(day(-40))\n"
        work += "    - [x] Measure the wall ✅ \(day(-41))\n"
        work += "    - [ ] Pick the `M6` anchors ⏳ \(day(-39))\n"
        work += "    - [ ] Book the drill ⏳ \(day(-38))\n"
        work += "- [/] Paint the frame ⏳ \(day(-3))\n"
        work += "- [r] Review the wiring diagram [reason:: Sara reads it] ⏳ \(day(2))\n"
        work += "- [ ] Wait for the glass [reason:: blocked on the supplier] ⏳ \(day(-12))\n"
        work += "## Trip\n"
        work += "- [ ] Renew the passport 🔺 📅 \(day(-5))\n"
        work += "- [ ] Book the train ⏫ 📅 \(day(0)) 🔁 every month\n"
        work += "- [ ] File the tax form ⏳ \(day(-2)) 📅 \(day(6))\n"
        work += "- [ ] Call the hotel about the late arrival, the parking place for two nights, the breakfast hours on Sunday and whether the room has a desk that two people can work at ⏳ \(day(0))\n"
        for index in 0..<9 { work += "- [ ] Pack item \(index) ⏳ \(day(-20 + index))\n" }
        work += "## Garden\n"
        for index in 0..<8 { work += "- [ ] Plant row \(index) ⏳ \(day(-30 + index))\n" }
        work += "- [ ] Buy seeds 📅 \(day(4))\n- [x] Dig ✅ \(day(-1))\n"
        try work.write(to: root.appending(path: "Tasks/Home.md"), atomically: true, encoding: .utf8)
        try "## Reading\n- [ ] Chapter one\n- [/] Chapter two\n".write(to: root.appending(path: "Learning/Go.md"), atomically: true, encoding: .utf8)
        try "# Shelf Plan\n".write(to: root.appending(path: "Shelf Plan.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    @Test func theGroupsOfTheVaultAreTheCoresWithTheVaultsTaskFolders() {
        let groups = store.taskGroups()
        #expect(store.settings.taskFolders == ["Tasks"])
        #expect(groups.overdue.map(\.task.text) == ["Renew the passport"])
        #expect(groups.today.count == 2 && groups.slipped.count == 21)
        #expect(groups.waiting.map(\.task.text) == ["Wait for the glass"])
        // The box under way in a learning note is that note's checklist, not a task of the day.
        #expect(groups.inProgress.map(\.task.text) == ["Paint the frame", "Review the wiring diagram"])
        #expect(groups.doneThisWeek == 1)
        let sections = store.taskSections(groups.slipped)
        #expect(sections.map(\.project) == ["Kit", "Garden", "Trip"])
        #expect(sections[0].rows[0].children.count == 2)
        #expect(sections[0].rows[0].progress.map { [$0.done, $0.total] } == [1, 3])
    }

    @Test func theBoardLeavesChecklistItemsOutUntilAsked() {
        let all = BoardView.shown(store.index.tasks, excluded: store.excluded, file: nil, query: "")
        let tasks = BoardView.shown(store.index.tasks, excluded: store.excluded, file: nil, query: "", folders: store.settings.taskFolders)
        #expect(all.count == tasks.count + 2)
        #expect(!tasks.contains { $0.path.hasPrefix("Learning/") })
        let columns = TaskBoard.columns(tasks, by: .status, today: .today(), statuses: store.index.statuses)
        #expect(columns.map(\.title) == ["To Do", "In Progress", "In Review", "Done", "Cancelled"])
    }

    private func line(_ words: String) throws -> String {
        let text = try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8)
        return try #require(text.components(separatedBy: "\n").first { $0.contains(words) })
    }

    private func task(_ words: String) throws -> VaultTask {
        try #require(store.index.tasks.first { $0.task.text.contains(words) })
    }

    @Test func doTodayMovesTheDayTheTaskIsFiledByAndAddsNoOther() throws {
        let today = Day.today()
        // A plan that slipped stays a plan: its scheduled day moves, and it gets no due day.
        store.setDay(of: try task("Order the"), to: today)
        #expect(try line("Order the") == "- [ ] Order the **shelf** brackets — see [[Shelf Plan]] ⏳ \(today)")
        // A deadline stays a deadline.
        store.setDay(of: try task("Renew the passport"), to: today.adding(days: 1))
        #expect(try line("Renew the passport") == "- [ ] Renew the passport 🔺 📅 \(today.adding(days: 1))")
        // With both, the due day is the one the task is filed by; the plan is left as written.
        store.setDay(of: try task("File the tax form"), to: today)
        #expect(try line("File the tax form") == "- [ ] File the tax form ⏳ \(today.adding(days: -2)) 📅 \(today)")
    }

    @Test func aRowsButtonsLeaveOutTheDayItAlreadyHas() throws {
        let model = WindowModel()
        let late = TaskRow.Actions(try task("Renew the passport"), model: model, store: store)
        #expect(late.today != nil && late.tomorrow != nil && late.edit != nil)
        let now = TaskRow.Actions(try task("Book the train"), model: model, store: store)
        #expect(now.today == nil && now.tomorrow != nil)
        late.edit?()
        #expect(model.taskEdit?.path == "Tasks/Home.md")
    }

    @Test func aFoldOutlivesItsViewAndIsWrittenToTheStateFolderOnly() throws {
        let slipped = store.taskGroups().slipped
        let sections = store.taskSections(slipped)
        let trip = try #require(sections.first { $0.project == "Trip" })
        func open() -> Bool {
            store.todayFolds.folds.isOpen(card: TodayCards.slipped.title, section: trip.id, count: slipped.count, sections: sections.count)
        }
        try FileManager.default.createDirectory(at: root.appending(path: "config"), withIntermediateDirectories: true)
        let before = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        // Twenty-one slipped tasks: the projects start folded.
        #expect(slipped.count > TodayFolds.shut && !open())
        store.todayFolds.flip(TodayFolds.id(card: TodayCards.slipped.title, section: trip.id))
        store.todayFolds.flip(TodayFolds.id(card: TodayCards.slipped.title, section: "Tasks/Gone.md\u{1}Old"))
        // A card made new, as when Today comes back from a note, asks the store and finds it open.
        #expect(open())
        store.todayFolds.flipWhole(slipped[0].id)
        store.todayFolds.write()
        let file = TodayFoldBook.file(root: root, directory: store.settings.stateDirectory)
        #expect(file.path.hasPrefix(root.appending(path: "config/state").path))
        // The project that is gone is not written, and nothing went into the vault.
        let kept = TodayFolds(data: try Data(contentsOf: file))
        #expect(kept.flipped == [TodayFolds.id(card: TodayCards.slipped.title, section: trip.id)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == before)
        // Another start of the app on the same vault reads it; the whole sentences are not kept.
        let again = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        again.openSynchronously(root)
        #expect(again.todayFolds.folds.flipped == kept.flipped && again.todayFolds.folds.whole.isEmpty)
    }

    @Test func theKeysGoThroughThePageAndSpaceTicksTheSelectedRow() throws {
        let model = WindowModel()
        let keys = TodayKeys(model: model, store: store)
        // The page's order: Overdue, Due today, In progress, then Slipped's three folded projects.
        let places = keys.cursor.places
        #expect(places.prefix(6).map { $0.task?.task.text ?? "-" } == [
            "Renew the passport", "Book the train", String(places[2].task?.task.text ?? ""), "Paint the frame", "Review the wiring diagram", "-",
        ])
        // Escape, Space and Return with no row are the window's keys.
        #expect(!keys.perform(.clear) && !keys.perform(.tick) && !keys.perform(.open))
        #expect(keys.perform(.move(1)) && model.todaySelected == places[0].id)
        #expect(keys.perform(.move(1)) && keys.perform(.move(1)) && keys.perform(.move(-1)))
        #expect(model.todaySelected == places[1].id)
        // Space ticks it in the file, and the row that moves up has the selection.
        #expect(keys.perform(.tick))
        // (It repeats, so the file has its next one too.)
        #expect(try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8).contains("- [x] Book the train"))
        #expect(model.todaySelected == places[2].id)
        // E is the form of the selected task; T moves the late one to today and leaves the selection on the page.
        #expect(keys.perform(.edit) && model.taskEdit?.line == places[2].task?.task.line)
        model.todaySelected = TaskLists.Cursor.id(card: "Overdue", task: places[0].task!.id)
        #expect(keys.perform(.today))
        #expect(try line("Renew the passport") == "- [ ] Renew the passport 🔺 📅 \(Day.today())")
        #expect(model.todaySelected != nil && keys.cursor.place(model.todaySelected) != nil)
        // P is Postpone by a day, from the day the task has.
        model.todaySelected = keys.cursor.places.first { $0.task?.task.text == "Paint the frame" }?.id
        #expect(keys.perform(.postpone))
        #expect(try line("Paint the frame") == "- [/] Paint the frame ⏳ \(Day.today().adding(days: 1))")
        // Return opens the note at the task.
        model.todaySelected = keys.cursor.places.first { $0.task?.task.text == "Wait for the glass" }?.id
        #expect(keys.perform(.open) && model.path == "Tasks/Home.md")
        #expect(keys.perform(.clear) && model.todaySelected == nil)
    }

    @Test func theArrowsOpenAndFoldAProjectFromTheKeys() throws {
        let model = WindowModel()
        let keys = TodayKeys(model: model, store: store)
        let heading = try #require(keys.cursor.places.first { $0.task == nil && $0.card == "Slipped" })
        let before = keys.cursor.places.count
        model.todaySelected = heading.id
        // Left on a folded project does nothing; Right opens it, and its rows are places.
        #expect(keys.perform(.fold) && keys.cursor.places.count == before)
        #expect(keys.perform(.unfold) && keys.cursor.places.count > before)
        // Left on one of its rows folds it and the heading has the selection.
        #expect(keys.perform(.move(1)) && keys.cursor.place(model.todaySelected)?.task != nil)
        #expect(keys.perform(.fold) && model.todaySelected == heading.id && keys.cursor.places.count == before)
        // Space on a heading opens it too.
        #expect(keys.perform(.tick) && keys.cursor.places.count > before)
        // A row of a card with no headings has nothing to fold: the key is the window's.
        model.todaySelected = keys.cursor.places[0].id
        #expect(!keys.perform(.fold) && !keys.perform(.unfold))
    }

    @Test func aKeyWithAModifierIsNotThePages() {
        #expect(TodayKeys.action(key: "j") == .move(1) && TodayKeys.action(key: .upArrow) == .move(-1))
        #expect(TodayKeys.action(key: .space) == .tick && TodayKeys.action(key: .return) == .open)
        #expect(TodayKeys.action(key: "e") == .edit && TodayKeys.action(key: "t") == .today && TodayKeys.action(key: "p") == .postpone)
        #expect(TodayKeys.action(key: .leftArrow) == .fold && TodayKeys.action(key: "l") == .unfold && TodayKeys.action(key: .escape) == .clear)
        #expect(TodayKeys.action(key: "t", modifiers: .command) == nil && TodayKeys.action(key: "e", modifiers: .option) == nil)
        #expect(TodayKeys.action(key: "x") == nil)
    }

    /// A selected row that left by another hand (a click on its box, a pull) gives its place to the
    /// row that moved up, which is not drawn selected yet: the first key only selects it, so Space never
    /// ticks a task the person did not see selected.
    @Test func aKeyAfterTheSelectedRowLeftOnlySelectsTheRowThatMovedUp() async throws {
        let model = WindowModel()
        let keys = TodayKeys(model: model, store: store)
        #expect(keys.perform(.move(1)))
        let gone = try #require(keys.cursor.place(model.todaySelected)?.task)
        #expect(gone.task.text == "Renew the passport")
        store.toggleTask(path: gone.path, line: gone.task.line, status: gone.task.status)
        let before = try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8)
        // The index has the tick after its batch of file events.
        for _ in 0..<40 where keys.cursor.place(model.todaySelected) != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(keys.cursor.place(model.todaySelected) == nil)
        #expect(keys.perform(.tick))
        #expect(try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8) == before)
        let shown = try #require(keys.cursor.place(model.todaySelected)?.task)
        #expect(shown.task.text == "Book the train")
        // Now that it is drawn selected, Space ticks it.
        #expect(keys.perform(.tick))
        #expect(try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8).contains("- [x] Book the train"))
    }

    /// A key typed in quick add's field is the field's: it comes to the page's key handler
    /// first, and there j, Space, T and P moved, ticked and moved rows of the vault.
    @Test func aKeyTypedInQuickAddIsTypedAndActsOnNoRow() async throws {
        let model = WindowModel()
        model.showsToday = true
        let window = try await Self.keyWindow(TodayView(model: model).environment(store))
        defer { window.orderOut(nil) }
        func type(_ characters: String, _ code: UInt16) async throws { try await Self.type(characters, code, in: window) }
        let places = TodayKeys(model: model, store: store).cursor.places
        // The page has the keys once it is shown: j selects the first row.
        for _ in 0..<60 where model.todaySelected == nil {
            try await type("j", 38)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(model.todaySelected == places[0].id)
        let before = try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8)
        // N's way into the field, then a sentence with the page's letters in it.
        func editor() -> NSTextView? { window.firstResponder as? NSTextView }
        for _ in 0..<60 where editor() == nil {
            if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
            model.todayAdd += 1
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(editor() != nil)
        for (character, code) in [("k", UInt16(40)), (" ", 49), ("t", 17), ("p", 35), ("e", 14), ("j", 38)] {
            try await type(character, code)
        }
        // The field's own text: the window's field editor may be another suite's by now.
        for _ in 0..<20 where Self.quickAddField(in: window)?.stringValue != "k tpej" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(Self.quickAddField(in: window)?.stringValue == "k tpej", "\(String(describing: window.firstResponder)) \(editor()?.string ?? "-") \(model.todayTyping) \(window.isKeyWindow)")
        #expect(model.todaySelected == places[0].id && model.taskEdit == nil)
        #expect(try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8) == before)
    }

    /// On a clear day the first task due turns the calm card into Due today: quick add is the same
    /// field through that (it was made again, and lost its keys, its line and its "Added to" line).
    @Test func quickAddIsTheSameFieldWhenACalmDayGetsATaskDue() async throws {
        let empty = try Self.emptyVault()
        let model = WindowModel()
        model.showsToday = true
        let window = try await Self.keyWindow(TodayView(model: model).environment(empty))
        defer { window.orderOut(nil) }
        func editor() -> NSTextView? { window.firstResponder as? NSTextView }
        for _ in 0..<60 where editor() == nil {
            if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
            model.todayAdd += 1
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(editor() != nil)
        try await Self.type("a", 0, in: window)
        func field() -> NSTextField? { Self.quickAddField(in: window) }
        for _ in 0..<20 where field()?.stringValue != "a" { try await Task.sleep(for: .milliseconds(50)) }
        let typed = try #require(field())
        #expect(typed.stringValue == "a")
        // A task due today arrives (the field's own Return, another window, a pull): the calm card goes.
        try empty.write("# Nothing\n\n- [ ] Water the plants 📅 \(Day.today())\n", to: "Note.md")
        for _ in 0..<40 where empty.taskGroups().today.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!empty.taskGroups().today.isEmpty)
        try await Task.sleep(for: .milliseconds(400))
        // The same field, with what was typed. (Its keys too, but SwiftUI moves the focus only in the key
        // window, and with every suite running at once another window may have it.)
        #expect(field() === typed && typed.stringValue == "a")
    }

    @Test func quickAddWritesATaskForTodayAtTheEndOfTodaysScratchpadSection() async throws {
        let today = Day.today()
        try "# Inbox\n\n## 2020-01-01\n- an old line\n".write(to: root.appending(path: "Scratchpad.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let line = try #require(TaskLists.quickTask("Buy milk", today: today).flatMap(TaskLine.written))
        #expect(await TodayQuickAdd.add(line, store: store) == "Scratchpad.md")
        let text = try String(contentsOf: root.appending(path: "Scratchpad.md"), encoding: .utf8)
        // Every line it had stays; the task is under today's heading, made at the end.
        #expect(text == "# Inbox\n\n## 2020-01-01\n- an old line\n\n## \(today)\n\n- [ ] Buy milk ➕ \(today) ⏳ \(today)\n")
        // A second one goes under the first, in the same section.
        let next = try #require(TaskLists.quickTask("Call Sara", today: today).flatMap(TaskLine.written))
        #expect(await TodayQuickAdd.add(next, store: store) == "Scratchpad.md")
        let twice = try String(contentsOf: root.appending(path: "Scratchpad.md"), encoding: .utf8)
        #expect(twice.hasSuffix("- [ ] Buy milk ➕ \(today) ⏳ \(today)\n- [ ] Call Sara ➕ \(today) ⏳ \(today)\n"))
        // It is due today on the page once the index has the write (a batch of file events, a quarter second later).
        for _ in 0..<40 where !store.taskGroups().today.contains(where: { $0.task.text == "Buy milk" }) {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(store.taskGroups().today.map(\.task.text).contains("Buy milk"))
        // N on the page asks for the field.
        let model = WindowModel()
        #expect(TodayKeys.action(key: "n") == .add && TodayKeys(model: model, store: store).perform(.add) && model.todayAdd == 1)
    }

    @Test func quickAddInAReadOnlyVaultWritesNothing() async throws {
        let git = Git(root: root)
        try await git.run(["init", "-q", "-b", "main"])
        try await git.run(["config", "--local", "daftar.readonly", "true"])
        let readOnly = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        readOnly.openSynchronously(root)
        #expect(readOnly.readOnly)
        #expect(await TodayQuickAdd.add("- [ ] Buy milk", store: readOnly) == nil)
        #expect(readOnly.notice == VaultStore.readOnlyNotice)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Scratchpad.md").path))
        // A project's New Task is refused the same way.
        let section = try #require(readOnly.taskSections(readOnly.taskGroups().slipped).first)
        readOnly.notice = nil
        #expect(TaskListCard.newTask(in: section, store: readOnly) == nil && readOnly.notice == VaultStore.readOnlyNotice)
    }

    @Test func aProjectsPlusFilesTheNewTaskAtTheEndOfThatSection() throws {
        let sections = store.taskSections(store.taskGroups().slipped)
        let kit = try #require(sections.first { $0.project == "Kit" })
        let garden = try #require(sections.first { $0.project == "Garden" })
        let new = try #require(TaskListCard.newTask(in: kit, store: store))
        #expect(new.path == "Tasks/Home.md" && new.headingLine == 0)
        #expect(TaskListCard.newTask(in: garden, store: store)?.headingLine == 22)
        // The form's write: at the end of Kit, before ## Trip, and every other line kept.
        let before = try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8)
        var fields = TaskFields.new(today: .today())
        fields.text = "Sand the edges"
        #expect(store.addTask(fields, to: new.path, headingLine: new.headingLine))
        let after = try String(contentsOf: root.appending(path: "Tasks/Home.md"), encoding: .utf8).components(separatedBy: "\n")
        let trip = try #require(after.firstIndex(of: "## Trip"))
        #expect(after[trip - 1] == "- [ ] Sand the edges ➕ \(Day.today())")
        var kept = after
        kept.remove(at: trip - 1)
        #expect(kept.joined(separator: "\n") == before)
    }

    @Test func picture() async throws {
        guard let tasksPicture else { return }
        let overdue = store.taskGroups().overdue
        try await draw(
            TaskListCard(
                title: "Overdue", symbol: "exclamationmark.circle.fill", tasks: overdue, color: Palette.red, model: WindowModel(), folds: false,
                shownActions: overdue.first?.id
            ).padding(32).frame(maxHeight: .infinity, alignment: .top),
            size: CGSize(width: 824, height: 180), to: "\(tasksPicture)-actions.png")
        try await draw(page, size: CGSize(width: 824, height: 2600), to: "\(tasksPicture)-today.png")
        // A row and a folded project's heading as the keys' selection draws them.
        let model = WindowModel()
        model.todaySelected = TodayKeys(model: model, store: store).cursor.places[1].id
        let selected = TodayPage(model: model).padding(32).frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
        try await draw(selected, size: CGSize(width: 824, height: 1100), to: "\(tasksPicture)-selected.png")
        model.todaySelected = TodayKeys(model: model, store: store).cursor.places.first { $0.task == nil }?.id
        try await draw(selected, size: CGSize(width: 824, height: 2300), to: "\(tasksPicture)-heading.png")
        // A project's New Task button, as the pointer on its heading shows it.
        let slipped = store.taskGroups().slipped
        try await draw(
            TaskListCard(
                title: "Slipped", symbol: "hourglass", tasks: slipped, color: Palette.yellow, model: WindowModel(),
                shownAdd: store.taskSections(slipped).first?.id
            ).padding(32).frame(maxHeight: .infinity, alignment: .top),
            size: CGSize(width: 824, height: 260), to: "\(tasksPicture)-add.png")
        let empty = try Self.emptyVault()
        try await draw(page, size: CGSize(width: 824, height: 500), to: "\(tasksPicture)-empty.png", store: empty)
        // The menu bar's popover: plain SwiftUI, no glass and no scroll view.
        try await draw(MenuBarView().frame(maxHeight: .infinity, alignment: .top), size: CGSize(width: 360, height: 640), to: "\(tasksPicture)-menu.png")
        try await draw(MenuBarView().frame(maxHeight: .infinity, alignment: .top), size: CGSize(width: 360, height: 240), to: "\(tasksPicture)-menu-empty.png", store: empty)
    }

    /// [view] in a window off screen that is the key window: SwiftUI moves the focus only in the
    /// key window, and with every suite running at once another window may have taken it.
    private static func keyWindow<V: View>(_ view: V) async throws -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: -6000, y: -6000, width: 900, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        for _ in 0..<40 where !window.isKeyWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(50))
        }
        return window
    }

    /// Quick add's own text field in [window], which holds the line however the focus goes.
    private static func quickAddField(in window: NSWindow) -> NSTextField? {
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == "New task for today" { return field }
            return view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }

    /// A key typed in [window], which is made the key window again first.
    private static func type(_ characters: String, _ code: UInt16, in window: NSWindow) async throws {
        if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
        window.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
        try await Task.sleep(for: .milliseconds(80))
    }

    /// The page as the window lays it out, with no scroll view.
    private var page: some View {
        TodayPage(model: WindowModel()).padding(32).frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
    }

    /// A vault with one note and no task.
    static func emptyVault() throws -> VaultStore {
        let root = FileManager.default.temporaryDirectory.appending(path: "daftar-tasklists-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "# Nothing\n".write(to: root.appending(path: "Note.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
        return store
    }

    private func draw<V: View>(_ view: V, size: CGSize, to path: String, store: VaultStore? = nil) async throws {
        let store = store ?? self.store
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(rootView: view.environment(store).frame(width: size.width, height: size.height).background(Palette.background))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(900))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: path))
    }
}
