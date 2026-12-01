import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing

@testable import DaftarUI

/// Where `TaskListViewsTests.picture` writes Today and the board, when asked:
/// `DAFTAR_TASKS_PICTURE=/tmp/tasks swift test --filter TaskListViewsTests/picture`
/// writes `/tmp/tasks-today.png` and `/tmp/tasks-empty.png` (a vault with
/// no task), drawn by the view itself with no window on screen, and
/// `TaskListViewsTests/boardPicture` the board, dark and light
/// (`/tmp/tasks-board-status.png`, `-board-day.png`, `-board-narrow.png`, each with a
/// `-light` twin). The board's columns are glass in a scroll view, which an
/// off-screen snapshot leaves white, so it is drawn with `boardPlain`:
/// plain stacks on panel fills, the same cards and headers.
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
        // A task under way is never slipped (`docs/specs/redesign.md`, 7.3): Paint the frame is in progress only.
        #expect(groups.today.count == 2 && groups.slipped.count == 20)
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

    /// One more plan that slipped, in a note of its own: twenty-one, more than a group shows unfolded.
    func oneMoreSlipped() throws {
        try "- [ ] Mend the gate ⏳ \(Day.today().adding(days: -50))\n".write(to: root.appending(path: "Tasks/Yard.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
    }

    @Test func aFoldOutlivesItsViewAndIsWrittenToTheStateFolderOnly() throws {
        try oneMoreSlipped()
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
        // The full layout's cards, each a list of its own.
        store.settings.todayLayout = .full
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
        // The full layout's cards, each a list of its own, with Slipped's projects folded.
        store.settings.todayLayout = .full
        try oneMoreSlipped()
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
            // A busy runner can take the key window away between two keys, and the field's focus with it:
            // the field gets it back, with the caret at the end, before the next key, as a person clicking in it would.
            for _ in 0..<40 where editor() == nil || !model.todayTyping {
                if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
                model.todayAdd += 1
                try await Task.sleep(for: .milliseconds(50))
                editor()?.moveToEndOfDocument(nil)
            }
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
        // A task added here is an edit that can be taken back, as New Task's is: the last line goes, and only it.
        #expect(store.undoable.last?.action == "Add Task" && store.undoable.last?.path == "Scratchpad.md")
        #expect(store.undoLastEdit())
        #expect(try String(contentsOf: root.appending(path: "Scratchpad.md"), encoding: .utf8) == text)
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
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 900, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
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

    /// The board as a picture: by status and by day at a wide window's size, and in a narrow one.
    @Test func boardPicture() async throws {
        guard let tasksPicture else { return }
        for dark in [true, false] {
            let name = dark ? "" : "-light"
            try await draw(BoardView(model: board()).environment(\.boardPlain, true), size: CGSize(width: 1700, height: 900),
                to: "\(tasksPicture)-board-status\(name).png", dark: dark)
            try await draw(BoardView(model: board(.day)).environment(\.boardPlain, true), size: CGSize(width: 1700, height: 900),
                to: "\(tasksPicture)-board-day\(name).png", dark: dark)
            try await draw(BoardView(model: board()).environment(\.boardPlain, true), size: CGSize(width: 700, height: 900),
                to: "\(tasksPicture)-board-narrow\(name).png", dark: dark)
        }
    }

    /// Cards alone, as they are and as under the pointer: the two buttons are there only then.
    @Test func cardPicture() async throws {
        guard let tasksPicture else { return }
        let tasks = BoardView.shown(store.index.tasks, excluded: store.excluded, file: nil, query: "", folders: store.settings.taskFolders)
        let columns = TaskBoard.columns(tasks, by: .status, today: .today(), statuses: store.index.statuses)
        let some = ["Renew the passport", "Book the train", "Review the wiring diagram", "Dig"].compactMap { text in tasks.first { $0.task.text == text } }
        for dark in [true, false] {
            try await draw(CardsPicture(tasks: some, columns: columns), size: CGSize(width: 660, height: 420), to: "\(tasksPicture)-board-cards\(dark ? "" : "-light").png", dark: dark)
        }
    }

    private struct CardsPicture: View {
        var tasks: [VaultTask]
        var columns: [TaskBoard.Column]
        @FocusState private var focus: String?

        var body: some View {
            HStack(alignment: .top, spacing: 20) {
                ForEach([false, true], id: \.self) { lit in
                    VStack(spacing: 8) {
                        ForEach(tasks) { BoardCard(task: $0, targets: TaskBoard.targets(for: $0, in: columns), model: WindowModel(), focus: $focus, lit: lit) }
                    }
                    .frame(width: 284)
                }
            }
            .padding(20)
        }
    }

    /// A window's model whose board is this vault's, grouped by [grouping].
    private func board(_ grouping: TaskBoard.Grouping = .status) -> WindowModel {
        let model = WindowModel()
        model.followBoard(of: store)
        model.board.grouping = grouping
        return model
    }

    /// The grouping and the filters are the window's, not the board view's:
    /// a card's click opens its note, the view goes, and ⌘2 shows the board as it was left.
    @Test func theBoardIsAsItWasLeftAfterACardsNoteWasOpened() {
        let model = WindowModel()
        model.showsBoard = true
        model.followBoard(of: store)
        model.board = BoardState(grouping: .day, file: "Tasks/Home.md", query: "shelf", allClosed: true, checklists: true)
        model.open("Tasks/Home.md", line: 1, store: store)
        #expect(!model.showsBoard)
        model.showsBoard = true
        model.followBoard(of: store)
        #expect(model.board == BoardState(grouping: .day, file: "Tasks/Home.md", query: "shelf", allClosed: true, checklists: true))
    }

    /// The state is kept by the vault's folder in the app's state folder:
    /// another window, or the next launch, starts from it, without the typed words.
    @Test func theBoardsStateIsKeptForTheVaultAndReadByAnotherWindow() throws {
        let file = BoardState.file(of: root, in: store.settings.stateDirectory)
        #expect(file.lastPathComponent == "board-\(VaultTabs.hash(of: root)).json" && file.path.hasPrefix(root.appending(path: "config/state").path))
        let model = WindowModel()
        // Nothing is kept before the vault's state was read: a write then would be of the defaults.
        model.board.grouping = .file
        model.keepBoard(of: store)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        model.followBoard(of: store)
        #expect(model.board == BoardState())
        // Reading writes nothing, and neither do typed words alone.
        model.keepBoard(of: store)
        model.board.query = "shelf"
        model.keepBoard(of: store)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        model.board.grouping = .project
        model.board.file = "Tasks/Home.md"
        model.board.checklists = true
        model.keepBoard(of: store)
        let second = WindowModel()
        second.followBoard(of: store)
        #expect(second.board == BoardState(grouping: .project, file: "Tasks/Home.md", checklists: true))
        // A model that holds another vault's state reads this vault's: nothing of the vault before stays.
        let other = WindowModel()
        other.boardRoot = root.appending(path: "elsewhere")
        other.board = BoardState(grouping: .day, file: "Other.md", query: "words", allClosed: true)
        other.followBoard(of: store)
        #expect(other.board == second.board)
        // A vault never shown on the board starts from the defaults.
        let fresh = BoardState.read(from: BoardState.file(of: root.appending(path: "elsewhere"), in: store.settings.stateDirectory))
        #expect(fresh == BoardState())
    }

    /// A kept note that holds no task any more filters nothing, and the state is not rewritten for it.
    @Test func aKeptNoteThatWentFiltersNothing() {
        let files = BoardView.files(store.index.tasks.map(\.path))
        #expect(BoardView.file("Tasks/Home.md", among: files) == "Tasks/Home.md")
        #expect(BoardView.file("Tasks/Gone.md", among: files) == nil)
        #expect(BoardView.file(nil, among: files) == nil)
    }

    /// The board laid out with no screen: every column is inside the window,
    /// each card is inside its column, and no card lies over another.
    @Test func theBoardsColumnsAndCardsDoNotOverlap() async throws {
        let size = CGSize(width: 1700, height: 900)
        let found = try await frames(BoardView(model: board()).environment(\.boardPlain, true), size: size)
        let tasks = BoardView.shown(store.index.tasks, excluded: store.excluded, file: nil, query: "", folders: store.settings.taskFolders)
        let columns = TaskBoard.columns(tasks, by: .status, today: .today(), statuses: store.index.statuses)
        #expect(columns.count == 5)
        var cards = 0
        for (title, tasks) in columns.map({ ($0.title, $0.tasks) }) {
            let header = try #require(found.first { $0.name == "\(title), \(Spoken.count(tasks.count, "task"))" }, "no header for \(title)")
            // The header is named inside its padding (12) and the column's (8): the column is that much wider.
            let column = header.frame.insetBy(dx: -20, dy: 0)
            #expect(column.minX >= 0 && column.maxX <= size.width, "\(header.name) is at \(column)")
            var above = header.frame
            for task in tasks.prefix(BoardScroll<EmptyView>.plainCards) {
                let name = store.work.spoken(task, today: .today())
                let card = try #require(found.first { $0.name == name }, "no card for \(task.task.text)")
                #expect(card.frame.minX >= column.minX && card.frame.maxX <= column.maxX, "\(task.task.text) is at \(card.frame), outside \(column)")
                #expect(card.frame.minY >= above.maxY - 0.5, "\(task.task.text) at \(card.frame) lies over \(above)")
                #expect(card.frame.height > 20)
                above = card.frame
                cards += 1
            }
        }
        #expect(cards > 12)
    }

    /// The columns share the window: wider in a wide one, never under a card's width, and scrolling when there are more than fit.
    @Test func theColumnsShareTheWindow() async throws {
        #expect(BoardView.columnWidth(in: 1800, columns: 5) == 342)
        #expect(BoardView.columnWidth(in: 1800, columns: 4) == 360)
        #expect(BoardView.columnWidth(in: 1000, columns: 5) == 260)
        #expect(BoardView.columnWidth(in: 0, columns: 0) == 260 && BoardView.columnWidth(in: -40, columns: 3) == 260)
        let titles = ["To Do", "In Progress", "In Review", "Done", "Cancelled"]
        for (size, each, inside) in [(CGSize(width: 1800, height: 900), CGFloat(342), 5), (CGSize(width: 1000, height: 900), CGFloat(260), 3)] {
            let found = try await frames(BoardView(model: board()).environment(\.boardPlain, true), size: size)
            let headers = titles.compactMap { title in found.first { $0.name.hasPrefix("\(title), ") } }
            #expect(headers.count == 5)
            // A header stands inside its column's padding (8).
            #expect(headers.allSatisfy { abs($0.frame.width + 16 - each) < 1 }, "\(headers.map(\.frame.width)) at \(size.width)")
            #expect(headers.filter { $0.frame.maxX + 8 <= size.width }.count == inside, "\(headers.map(\.frame.maxX)) at \(size.width)")
            for (left, right) in zip(headers, headers.dropFirst()) { #expect(right.frame.minX - left.frame.maxX >= 16 + BoardView.gap - 1) }
        }
        // By day the empty columns that take no drop are not drawn; the empty ones that do say they take one.
        let day = try await frames(BoardView(model: board(.day)).environment(\.boardPlain, true), size: CGSize(width: 1800, height: 900))
        #expect(!day.contains { $0.name.hasPrefix("Later, ") } && day.contains { $0.name.hasPrefix("Overdue, 1 task") } && day.contains { $0.name.hasPrefix("Tomorrow, ") })
    }

    /// The note filter lists the notes whose tasks the board shows, with their open tasks, and the checklist notes apart.
    @Test func theNoteFilterListsTaskNotesFirst() {
        let menu = BoardView.fileMenu(store.index.tasks, folders: store.settings.taskFolders, excluded: store.excluded, statuses: store.index.statuses)
        #expect(menu.primary == [BoardView.FileMenu.Row(path: "Tasks/Home.md", title: "Home", open: 28)])
        #expect(menu.other == [BoardView.FileMenu.Row(path: "Learning/Go.md", title: "Go", open: 2)])
        #expect(menu.paths == ["Tasks/Home.md", "Learning/Go.md"])
        // With no task folders named there are no checklists: every note is a task note, by title.
        let all = BoardView.fileMenu(store.index.tasks, folders: [], statuses: store.index.statuses)
        #expect(all.primary.map(\.title) == ["Go", "Home"] && all.other.isEmpty)
        // A dated box makes a note outside the folders a task note; a closed one is not counted as open.
        let dated = VaultTask(path: "Learning/Rust.md", task: NoteParser.parse("- [x] Read 📅 2026-10-01\n").tasks[0])
        let more = BoardView.fileMenu(store.index.tasks + [dated], folders: ["Tasks"], statuses: store.index.statuses)
        #expect(more.primary.map(\.path) == ["Tasks/Home.md", "Learning/Rust.md"] && more.primary[1].open == 0)
        #expect(BoardView.fileMenu([], folders: ["Tasks"]) == BoardView.FileMenu())
    }

    /// The board is driven from the keys: ⌘F puts them in the filter, where
    /// a letter is a letter and no card's key; Escape empties it and gives
    /// the keys to the first card, E edits the card with the keys, J goes
    /// down a column and L to the next one.
    @Test func theBoardTakesTheKeys() async throws {
        _ = NSApplication.shared
        let model = board()
        model.showsBoard = true
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 1400, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: BoardView(model: model).environment(\.boardPlain, true).environment(store).frame(width: 1400, height: 800))
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        // Every suite runs at once and windows come and go: the window is made key again before
        // each key, and each step is waited for, not timed.
        func type(_ characters: String, code: UInt16 = 0) throws {
            if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
        func spin() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        func eventually(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<100 where !condition() {
                // The run loop turns too: SwiftUI moves the keys at the end of one.
                spin()
                try? await Task.sleep(for: .milliseconds(30))
            }
            return condition()
        }
        /// E on the card with the keys, once it has them: [task] is edited.
        func edits(_ task: VaultTask) async throws -> Bool {
            let wanted = TaskRef(path: task.path, line: task.task.line)
            for _ in 0..<20 {
                // The keys move a turn after the arrow: wait for it before E.
                spin()
                try await Task.sleep(for: .milliseconds(100))
                model.taskEdit = nil
                try type("e", code: 14)
                if await eventually({ model.taskEdit != nil }), model.taskEdit == wanted {
                    model.taskEdit = nil
                    try await Task.sleep(for: .milliseconds(200))
                    return true
                }
            }
            return false
        }
        let columns = TaskBoard.visible(TaskBoard.columns(store.index.tasks.filter { $0.path.hasPrefix("Tasks/") }, by: .status, today: .today(), statuses: store.index.statuses))

        model.find(.showFindInterface)
        #expect(model.boardFind == 1)
        #expect(await eventually { window.firstResponder is NSTextView }, "the filter has the keys")
        try type("e", code: 14)
        #expect(await eventually { model.board.query == "e" }, "the letter went to the filter")
        #expect(model.taskEdit == nil, "no card took the letter")
        try type("\u{1b}", code: 53)
        #expect(await eventually { model.board.query.isEmpty && !(window.firstResponder is NSTextView) })
        #expect(try await edits(columns[0].tasks[0]))
        try type("j", code: 38)
        #expect(try await edits(columns[0].tasks[1]))
        try type("l", code: 37)
        #expect(try await edits(columns[1].tasks[0]))
        // ⇧→ moves the card to the next column that takes it, as a drop there would write it.
        let moved = columns[1].tasks[0], next = try #require(TaskBoard.neighbourDrop(of: columns[1].id, .right, in: columns))
        guard case .status(let symbol, _) = next.drop else { Issue.record("\(next.drop)"); return }
        let shift = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift, .numericPad, .function], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124))
        window.makeKeyAndOrderFront(nil)
        window.sendEvent(shift)
        let file = root.appending(path: moved.path)
        for _ in 0..<100 where !(try String(contentsOf: file, encoding: .utf8)).contains("- [\(symbol)] \(moved.task.text)") {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")[moved.task.line].hasPrefix("- [\(symbol)] \(moved.task.text)"))
    }

    /// Words typed in a date field, then a chip: the chip's day is set and the words go, so
    /// Return saves again and a cleared date's field starts empty.
    @Test func aChipTakesTheWordsTypedAway() async throws {
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 720, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: TaskEditSheet(new: NewTask(path: "Tasks/Home.md", headingLine: nil)).environment(store))
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        func dueField() -> NSTextField? { fields(hosting).first { $0.placeholderString == "tomorrow, fri, +3d…" } }
        /// Presses the element VoiceOver names [name].
        func press(_ name: String) -> Bool {
            var done = false
            func walk(_ node: Any, depth: Int) {
                guard !done, depth < 40, let element = node as? NSObject else { return }
                let label = element.responds(to: NSSelectorFromString("accessibilityLabel")) ? element.perform(NSSelectorFromString("accessibilityLabel"))?.takeUnretainedValue() as? String : nil
                if label == name, element.responds(to: NSSelectorFromString("accessibilityPerformPress")) {
                    _ = element.perform(NSSelectorFromString("accessibilityPerformPress"))
                    done = true
                    return
                }
                let children = element.responds(to: NSSelectorFromString("accessibilityChildren")) ? element.perform(NSSelectorFromString("accessibilityChildren"))?.takeUnretainedValue() as? [Any] : nil
                for child in children ?? [] { walk(child, depth: depth + 1) }
            }
            walk(hosting, depth: 0)
            return done
        }
        let due = try #require(dueField())
        window.makeFirstResponder(due)
        let editor = try #require(due.currentEditor() as? NSTextView)
        editor.insertText("fr", replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(300))
        _ = hosting.accessibilityChildren()
        try await Task.sleep(for: .milliseconds(300))
        #expect(press("Due Tomorrow"))
        try await Task.sleep(for: .milliseconds(500))
        _ = hosting.accessibilityChildren()
        try await Task.sleep(for: .milliseconds(300))
        #expect(placed(in: hosting).contains { $0.name == "Clear Due" })
        #expect(press("Clear Due"))
        try await Task.sleep(for: .milliseconds(500))
        hosting.layoutSubtreeIfNeeded()
        #expect(try #require(dueField()).stringValue == "", "the words typed before the chip are gone")
    }

    /// The task form takes a day in words: "fri" typed in Due and Return set the next Friday.
    @Test func theTaskFormTakesADayInWords() async throws {
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 720, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: TaskEditSheet(new: NewTask(path: "Tasks/Home.md", headingLine: nil)).environment(store))
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        let due = try #require(fields(hosting).first { $0.placeholderString == "tomorrow, fri, +3d…" })
        #expect(placed(in: hosting).contains { $0.name == "Due Tomorrow" }, "the chips are offered while there is no date")
        window.makeFirstResponder(due)
        let editor = try #require(due.currentEditor() as? NSTextView)
        editor.insertText("fri", replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(300))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(300))
        _ = hosting.accessibilityChildren()
        try await Task.sleep(for: .milliseconds(800))
        let friday = DayPhrase.next(4, after: .today())
        let found = placed(in: hosting)
        let date = try #require(found.first { $0.name == "Due date" })
        #expect(date.value == "\(RelativeDay.label(friday, today: .today())), \(friday)", "\(date)")
        #expect(found.contains { $0.name == "Clear Due" })
        #expect(!found.contains { $0.name == "Due Tomorrow" })
    }

    /// ⌘Return saves from a date field with words still in it: the words are its date, never dropped.
    @Test func commandReturnTakesTheWordsTypedInADateField() async throws {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(x: -6000, y: -6000, width: 720, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: TaskEditSheet(new: NewTask(path: "Tasks/Home.md", headingLine: nil, text: "Words in a date")).environment(store))
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        let due = try #require(fields(hosting).first { $0.placeholderString == "tomorrow, fri, +3d…" })
        window.makeFirstResponder(due)
        let editor = try #require(due.currentEditor() as? NSTextView)
        editor.insertText("fri", replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(300))
        let chord = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
                                                  context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(window.performKeyEquivalent(with: chord))
        try await Task.sleep(for: .milliseconds(800))
        let friday = DayPhrase.next(4, after: .today())
        let written = store.text(of: "Tasks/Home.md") ?? ""
        #expect(written.contains("Words in a date") && written.contains("📅 \(friday)"), "\(written.suffix(200))")
    }

    @Test func taskFormPicture() async throws {
        guard let tasksPicture else { return }
        // Due today and repeating, so More is open; done, with its day; and a new task.
        for (name, view, height) in [("open", AnyView(TaskEditSheet(task: TaskRef(path: "Tasks/Home.md", line: 10), onOpen: { _, _ in })), 560.0),
                                     ("done", AnyView(TaskEditSheet(task: TaskRef(path: "Tasks/Home.md", line: 31), onOpen: { _, _ in })), 480),
                                     ("new", AnyView(TaskEditSheet(new: NewTask(path: "Tasks/Home.md", headingLine: nil))), 520)] {
            for dark in [true, false] {
                try await draw(view, size: CGSize(width: 680, height: height), to: "\(tasksPicture)-form-\(name)\(dark ? "" : "-light").png", dark: dark)
            }
        }
    }

    /// The header's controls are all inside the window at any width: they fold into menus, and none is cut off.
    @Test func theHeaderFitsANarrowWindow() async throws {
        for width in [1200.0, 760, 480] {
            let size = CGSize(width: width, height: 600)
            let found = try await frames(BoardView(model: board()).environment(\.boardPlain, true), size: size)
            let filter = try #require(found.first { $0.name == "Filter tasks" }, "no filter at \(width)")
            #expect(filter.frame.minX >= 0 && filter.frame.maxX <= size.width && filter.frame.width >= 109, "the filter is at \(filter.frame) of \(width)")
            let names = Set(found.map(\.name))
            #expect(names.contains("Board") && names.contains { $0.hasPrefix("28 open") }, "\(names)")
            // Wide: the switches by name. Narrow: one menu holds them, under the counts.
            if width == 1200 { #expect(names.contains("Checklists"), "\(names) at \(width)") }
            if width == 480 { #expect(names.contains("View options"), "\(names) at \(width)") }
            for control in found where ["Group by", "Notes", "Checklists", "All closed", "View options", "Board"].contains(control.name) {
                #expect(control.frame.minX >= 0 && control.frame.maxX <= size.width, "\(control.name) is at \(control.frame) of \(width)")
            }
        }
    }

    /// The spec's test 54: one title "Board" in the page, the counts under
    /// it, the grouping at the right on a wide window; on a narrow one the
    /// controls go under the counts.
    @Test func theBoardHeaderHasOneTitle() async throws {
        let wide = try await frames(BoardView(model: board()).environment(\.boardPlain, true), size: CGSize(width: 1200, height: 600))
        #expect(wide.filter { $0.name == "Board" }.count == 1, "\(wide.map(\.name))")
        let title = try #require(wide.first { $0.name == "Board" })
        let summary = try #require(wide.first { $0.name.hasPrefix("28 open") }, "\(wide.map(\.name))")
        let group = try #require(wide.first { $0.name == "Group by" }, "\(wide.map(\.name))")
        #expect(abs(summary.frame.minX - title.frame.minX) < 2 && summary.frame.midY != title.frame.midY)
        // Beside the title and the counts, not under them.
        #expect(group.frame.minX > summary.frame.maxX + 40 && group.frame.minY < summary.frame.maxY, "the grouping is at \(group.frame), the counts at \(summary.frame)")
        let narrow = try await frames(BoardView(model: board()).environment(\.boardPlain, true), size: CGSize(width: 560, height: 600))
        let filter = try #require(narrow.first { $0.name == "Filter tasks" }, "\(narrow.map(\.name))")
        let counts = try #require(narrow.first { $0.name.hasPrefix("28 open") })
        // Under the counts, from the start of the page.
        #expect(filter.frame.minX < counts.frame.maxX && abs(filter.frame.midY - counts.frame.midY) > 12, "the filter is at \(filter.frame), the counts at \(counts.frame)")
    }

    /// The spec's test 55: Ready in a vault with no task shows the one
    /// empty-state component, and its button opens Upcoming.
    @Test func theReadyPageShowsTheEmptyState() async throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: "daftar-ready-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        try "Words.\n".write(to: empty.appending(path: "Note.md"), atomically: true, encoding: .utf8)
        let other = VaultStore(settings: AppSettings(url: empty.appending(path: "config/config.toml")), openVault: false)
        other.openSynchronously(empty)
        let model = WindowModel()
        model.page = .ready
        let found = try await frames(WorkListView(kind: .ready, model: model).environment(other), size: CGSize(width: 900, height: 700))
        let names = found.map(\.name)
        // The title and the line, said as one element.
        #expect(names.contains { $0.hasPrefix("All clear. No task can be started today.") }, "\(names)")
        #expect(names.filter { $0 == "Show Upcoming" }.count == 1, "\(names)")
        model.run(.showUpcoming, store: other)
        #expect(model.page == .upcoming)
    }

    @Test func headerPicture() async throws {
        guard let tasksPicture else { return }
        let chosen = board()
        chosen.board.file = "Tasks/Home.md"
        chosen.board.query = "plant"
        for (width, model) in [(1200.0, board()), (760, board()), (480, board()), (900, chosen), (480, chosen)] {
            try await draw(BoardView(model: model).environment(\.boardPlain, true), size: CGSize(width: width, height: 220),
                to: "\(tasksPicture)-header-\(Int(width))\(model === chosen ? "-note" : "").png")
        }
    }

    @Test func anEmptyBoardSaysWhy() async throws {
        // On the board: words that match nothing, and a note with only checklist items behind the folders' rule.
        let model = board()
        model.board.query = "zebra"
        var found = try await frames(BoardView(model: model).environment(\.boardPlain, true), size: CGSize(width: 1000, height: 700))
        #expect(found.contains { $0.name.hasPrefix("No task matches “zebra”. ") }, "\(found.map(\.name))")
        model.board.query = "chapter"
        found = try await frames(BoardView(model: model).environment(\.boardPlain, true), size: CGSize(width: 1000, height: 700))
        #expect(found.contains { $0.name.hasPrefix("No task matches “chapter”. ") } && found.contains { $0.name == "Show Checklists" }, "\(found.map(\.name))")
    }

    /// One element of a view's accessibility tree, and where it is in the
    /// view: from the left and from the top.
    struct Placed {
        var name: String
        var frame: CGRect
        var value = ""
    }

    /// [view] in a window off screen, and where each named element of it is.
    private func frames<V: View>(_ view: V, size: CGSize) async throws -> [Placed] {
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: view.environment(store).frame(width: size.width, height: size.height))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        _ = hosting.accessibilityChildren()
        _ = window.accessibilityChildren()
        try await Task.sleep(for: .milliseconds(800))
        return placed(in: hosting)
    }

    /// Each named element of [hosting]'s accessibility tree, and where it is.
    private func placed(in hosting: NSView) -> [Placed] {
        guard let window = hosting.window else { return [] }
        hosting.layoutSubtreeIfNeeded()
        let whole = window.convertToScreen(hosting.convert(hosting.bounds, to: nil))
        var out: [Placed] = []
        func walk(_ node: Any, depth: Int) {
            // Read as an assistive app reads: by the protocol's getters,
            // or the AX attributes of an element that has only those.
            guard depth < 40, let element = node as? NSObject else { return }
            func get(_ getter: String, _ attribute: NSAccessibility.Attribute) -> Any? {
                let selector = NSSelectorFromString(getter)
                if element.responds(to: selector), let found = element.perform(selector)?.takeUnretainedValue(), (found as? String)?.isEmpty != true { return found }
                return element.accessibilityAttributeNames().contains(attribute) ? element.accessibilityAttributeValue(attribute) : nil
            }
            func text(_ any: Any?) -> String { any as? String ?? (any as? NSAttributedString)?.string ?? "" }
            let label = text(get("accessibilityLabel", .description))
            var name = label.isEmpty ? text(get("accessibilityTitle", .title)) : label
            // A text is named by what it says.
            if name.isEmpty, text(get("accessibilityRole", .role)) == NSAccessibility.Role.staticText.rawValue { name = text(get("accessibilityValue", .value)) }
            // A frame is a struct, which `perform` cannot give back: key-value coding boxes it.
            let frame = element.responds(to: NSSelectorFromString("accessibilityFrame")) ? (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue : nil
            if !name.isEmpty, let frame, frame.width > 0 {
                // The screen counts from the bottom; a view is read from the top.
                out.append(Placed(name: name, frame: CGRect(x: frame.minX - whole.minX, y: whole.maxY - frame.maxY, width: frame.width, height: frame.height),
                    value: text(get("accessibilityValue", .value))))
            }
            guard text(get("accessibilityRole", .role)) != NSAccessibility.Role.scrollBar.rawValue else { return }
            for child in get("accessibilityChildren", .children) as? [Any] ?? [] { walk(child, depth: depth + 1) }
        }
        walk(hosting, depth: 0)
        return out
    }

    private func draw<V: View>(_ view: V, size: CGSize, to path: String, store: VaultStore? = nil, dark: Bool = true) async throws {
        let store = store ?? self.store
        _ = NSApplication.shared
        let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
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
