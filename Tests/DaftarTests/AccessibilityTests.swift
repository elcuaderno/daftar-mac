import AppKit
import DaftarCore
import Foundation
import SwiftUI
import Testing
import WebKit

@testable import DaftarUI

/// What VoiceOver gets from the app's views: each view is drawn in an
/// off-screen window and its accessibility tree read through AppKit's
/// `NSAccessibility` protocol, as an assistive app reads it. Every button
/// must have a name, and the rows say in words what their colours say.
@MainActor
@Suite(.serialized) struct AccessibilityTests {
    let root: URL
    let store: VaultStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "daftar-a11y-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Work"), withIntermediateDirectories: true)
        let today = Day.today()
        let late = today.adding(days: -3)
        try "# Plan\n\n## Kit\n- [ ] Call Sara ⏫ 📅 \(today)\n- [/] Build the shelf\n- [ ] Pay rent 📅 \(late)\n\nSee [[Notes]].\n"
            .write(to: root.appending(path: "Work/Plan.md"), atomically: true, encoding: .utf8)
        try "# Notes\n\n## One\n\nText.\n\n### Two\n\nMore. #project/kit\n".write(to: root.appending(path: "Notes.md"), atomically: true, encoding: .utf8)
        store = VaultStore(settings: AppSettings(url: root.appending(path: "config/config.toml")), openVault: false)
        store.openSynchronously(root)
    }

    /// One element of the tree: its role and the name VoiceOver says.
    struct Element {
        var role: String
        var name: String
        var value: String
        /// The actions it offers besides its press, by name.
        var actions: [String] = []
        var size = CGSize.zero
    }

    /// [view] in a window off screen, and every element of its tree.
    func elements<V: View>(_ view: V, size: CGSize = CGSize(width: 900, height: 700)) async throws -> [Element] {
        // What an assistive app sets when it starts: SwiftUI builds its
        // accessibility tree only then.
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        let window = TestWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: view.environment(store))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        // SwiftUI builds its accessibility tree when it is first asked for it.
        _ = NSApplication.shared
        _ = hosting.accessibilityChildren()
        _ = window.accessibilityChildren()
        try await Task.sleep(for: .milliseconds(800))
        hosting.layoutSubtreeIfNeeded()
        var out: [Element] = []
        func walk(_ node: Any, depth: Int) {
            // Read as an assistive app reads: by the protocol's getters,
            // or the AX attributes of an element that has only those.
            guard depth < 40, let element = node as? NSObject else { return }
            func get(_ getter: String, _ attribute: NSAccessibility.Attribute) -> Any? {
                let selector = NSSelectorFromString(getter)
                if element.responds(to: selector), let found = element.perform(selector)?.takeUnretainedValue(), (found as? String)?.isEmpty != true { return found }
                return element.accessibilityAttributeNames().contains(attribute) ? element.accessibilityAttributeValue(attribute) : nil
            }
            // A title can come as attributed text.
            func text(_ any: Any?) -> String { any as? String ?? (any as? NSAttributedString)?.string ?? "" }
            let label = text(get("accessibilityLabel", .description))
            let title = text(get("accessibilityTitle", .title))
            out.append(Element(role: text(get("accessibilityRole", .role)), name: label.isEmpty ? title : label, value: text(get("accessibilityValue", .value))))
            // A frame is a struct, which `perform` cannot give back: key-value coding boxes it.
            if element.responds(to: NSSelectorFromString("accessibilityFrame")), let frame = element.value(forKey: "accessibilityFrame") as? NSValue {
                out[out.count - 1].size = frame.rectValue.size
            }
            let custom = NSSelectorFromString("accessibilityCustomActions")
            if element.responds(to: custom), let actions = element.perform(custom)?.takeUnretainedValue() as? [NSAccessibilityCustomAction] {
                out[out.count - 1].actions = actions.map(\.name)
            }
            // A scroll bar's arrows and page areas are AppKit's, not the app's.
            guard out.last?.role != NSAccessibility.Role.scrollBar.rawValue else { return }
            for child in get("accessibilityChildren", .children) as? [Any] ?? [] { walk(child, depth: depth + 1) }
        }
        walk(window, depth: 0)
        return out
    }

    /// Every button has a name: an icon alone says nothing to VoiceOver.
    func expectNamedButtons(_ elements: [Element], sourceLocation: SourceLocation = #_sourceLocation) {
        let unnamed = elements.filter { [NSAccessibility.Role.button.rawValue, NSAccessibility.Role.menuButton.rawValue].contains($0.role) && $0.name.isEmpty }
        #expect(unnamed.isEmpty, "buttons with no name: \(unnamed.count)", sourceLocation: sourceLocation)
    }

    /// Section 11.1: an empty state is one element, "<title>. <line>", then its button.
    @Test func anEmptyStateIsOneElementThenItsButton() async throws {
        let state = EmptyStates.board(EmptyStates.BoardFacts(query: "", note: nil, checklistsWouldShow: false, checklistsWouldMatch: false, anyTask: false, anyOpen: false))
        for compact in [false, true] {
            let found = try await elements(EmptyStateView(state: state, compact: compact) { _ in }, size: CGSize(width: 600, height: 400))
            // Static text says its words as its value.
            let words = found.map { $0.name.isEmpty ? $0.value : $0.name }.filter { $0.contains("No tasks") || $0.contains("Call Sara") }
            #expect(words == ["No tasks. A task is a line like - [ ] Call Sara 📅 2026-11-02 in any note."], "\(compact): \(found.map { "\($0.role) \($0.name) \($0.value)" })")
            #expect(found.filter { $0.role == NSAccessibility.Role.button.rawValue }.map(\.name) == ["New Task"])
        }
    }

    /// About Daftar says the lines the three apps share, in their order, and
    /// every link is a link. `DAFTAR_VIEWS_PICTURE=/tmp/views` draws it too.
    @Test func aboutSaysTheSharedLinesInOrder() async throws {
        let view = AboutView(version: "1.2.3")
        let found = try await elements(view, size: CGSize(width: 380, height: 760))
        let said = found.map { $0.name.isEmpty ? $0.value : $0.name }.filter { !$0.isEmpty }
        let lines = [
            "Daftar", "Version 1.2.3", About.tagline, "By El Cuaderno", "Parham Alvani", "© 2026 El Cuaderno",
            "Website", "Source code", "Report an issue", "El Cuaderno on GitHub", "License", "GPL-3.0", "Credits",
        ]
        let at = lines.map { line in said.firstIndex(of: line) }
        #expect(!at.contains(nil), "\(said)")
        #expect(at.compactMap(\.self) == at.compactMap(\.self).sorted(), "\(said)")
        let links = found.filter { $0.role == NSAccessibility.Role.link.rawValue }.map(\.name)
        #expect(links == ["Website", "Source code", "Report an issue", "El Cuaderno on GitHub", "GPL-3.0"] + About.credits.map(\.name), "\(links)")
        for dark in [false, true] {
            _ = try await OffScreen.draw(view, size: CGSize(width: 380, height: 760), dark: dark, named: dark ? "about-dark" : "about-light")
        }
    }

    @Test func todaySaysEachTaskInWords() async throws {
        let found = try await elements(TodayView(model: WindowModel()))
        #expect(found.count > 5)
        expectNamedButtons(found)
        let names = found.map(\.name)
        #expect(names.contains { $0.hasPrefix("Call Sara, open, due today, high priority, in Plan › Kit") })
        #expect(names.contains { $0.hasPrefix("Pay rent, open, due ") && $0.contains("overdue") })
        // The square is a toggle with its task, not an unnamed image.
        #expect(found.contains { $0.name == "Call Sara" && $0.value == "open" })
        // What the pointer gets as buttons on the row, VoiceOver gets as the row's actions:
        // a task of today has no Do Today, a late one has it.
        let late = try #require(found.first { $0.name.hasPrefix("Pay rent, open") })
        #expect(Set(late.actions) == ["Do Today", "Do Tomorrow", "Edit Task"])
        let now = try #require(found.first { $0.name.hasPrefix("Call Sara, open") })
        #expect(Set(now.actions) == ["Do Tomorrow", "Edit Task"])
    }

    /// Do today past its first 50 rows ends with `Show all N`, which VoiceOver names
    /// with the count (a link-style button is a link to it, as Slipped and waiting's is).
    @Test func doTodaysShowAllIsNamed() async throws {
        try (0..<60).map { "- [ ] Late \($0) 📅 2020-01-02\n" }.joined().write(to: root.appending(path: "Work/Late.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        // Tall enough for the 50 rows and the button under them.
        let found = try await elements(TodayView(model: WindowModel()), size: CGSize(width: 900, height: 4000))
        expectNamedButtons(found)
        #expect(found.contains { $0.role == NSAccessibility.Role.link.rawValue && $0.name == "Show all 63" })
        #expect(!found.contains { $0.name.hasPrefix("Late 50,") })
    }

    @Test func boardCardsAreElementsWithTheirTask() async throws {
        let found = try await elements(BoardView(model: WindowModel()), size: CGSize(width: 1400, height: 800))
        expectNamedButtons(found)
        let names = found.map(\.name)
        #expect(names.contains { $0.hasPrefix("Build the shelf, in progress") })
        #expect(names.contains { $0.hasPrefix("To do, ") || $0.hasPrefix("To Do, ") || $0.contains(", 2 tasks") })
        // What the pointer does on a card VoiceOver does by name, and a card is not offered the column it is in.
        let card = try #require(found.first { $0.name.hasPrefix("Build the shelf, in progress") })
        #expect(card.actions.contains("Edit Task") && card.actions.contains("Open Note") && card.actions.contains("Complete"))
        #expect(Set(card.actions.filter { $0.hasPrefix("Move to ") }) == ["Move to To Do", "Move to Done", "Move to Cancelled"], "\(card.actions)")
    }

    @Test func jobCardsAreElementsWithTheirApplication() async throws {
        try FileManager.default.createDirectory(at: root.appending(path: "Companies/Acme"), withIntermediateDirectories: true)
        try "---\njob_stage: screening\njob_roles:\n  - Platform Engineer\njob_channel: LinkedIn\n---\n"
            .write(to: root.appending(path: "Companies/Acme/Acme.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let found = try await elements(JobBoardView(model: WindowModel()), size: CGSize(width: 1600, height: 800))
        expectNamedButtons(found)
        let names = found.map(\.name)
        #expect(names.contains { $0.hasPrefix("Acme, Screening, Platform Engineer, via LinkedIn") })
        #expect(names.contains("Screening, 1 application"))
        #expect(names.contains { $0.hasPrefix("Closed, ") })
    }

    /// The cross of a chip is small, and what a click has to meet is not.
    @Test func theCrossOfAChipIsWideEnoughToClick() async throws {
        try "---\ntags: [home, work]\n---\n# Tagged\n".write(to: root.appending(path: "Tagged.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let found = try await elements(PropertiesView(path: "Tagged.md"), size: CGSize(width: 600, height: 400))
        let crosses = found.filter { $0.name.hasPrefix("Remove ") && $0.role == NSAccessibility.Role.button.rawValue }
        #expect(crosses.map(\.name).contains("Remove home") && crosses.map(\.name).contains("Remove work"), "\(found.map(\.name))")
        #expect(crosses.allSatisfy { $0.size.width >= 20 && $0.size.height >= 20 }, "\(crosses.map(\.size))")
    }

    @Test func returnOnABookedEventOpensTheCompanysNote() async throws {
        try FileManager.default.createDirectory(at: root.appending(path: "Companies/Acme"), withIntermediateDirectories: true)
        try "---\njob_stage: interviewing\njob_next: \(Day.today().adding(days: 2))T15:30\n---\n"
            .write(to: root.appending(path: "Companies/Acme/Acme.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let application = try #require(JobSearch(index: store.index).applications.first)
        let model = WindowModel()
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 300, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: JobEventTile(application: application, model: model, now: LocalTime(date: Date())).environment(\.cardFocus, .automatic).environment(store))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        func press(_ characters: String, code: UInt16) throws {
            let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(key)
        }
        // The tile takes the keys at the end of a turn of the run loop: Tab and Return are sent until it has them.
        for _ in 0..<50 where model.path == nil {
            window.makeKeyAndOrderFront(nil)
            try press("\t", code: 48)
            try await Task.sleep(for: .milliseconds(50))
            try press("\r", code: 36)
        }
        #expect(model.path == "Companies/Acme/Acme.md")
    }

    @Test func theSidebarSaysWhatColoursAndIconsSay() async throws {
        let model = WindowModel()
        let found = try await elements(FilesList(model: model), size: CGSize(width: 320, height: 900))
        expectNamedButtons(found)
        #expect(found.contains { $0.name == "Plan" || $0.name == "Notes" })
        #expect(found.contains { $0.value.hasPrefix("Note") || $0.value.hasPrefix("Folder") })
    }

    /// The bar of tabs names each tab, says which one is in front, and names its + button.
    @Test func theTabsAreNamedAndTheOneInFrontIsSaid() async throws {
        let tabs = WindowTabs()
        tabs.current.open("Notes.md", store: store)
        tabs.add { $0.open("Work/Plan.md", store: self.store) }
        let found = try await elements(TabStrip(tabs: tabs), size: CGSize(width: 700, height: 60))
        expectNamedButtons(found)
        #expect(found.contains { $0.name == "Notes" && $0.value.isEmpty })
        #expect(found.contains { $0.name == "Plan" && $0.value == "Selected" })
        #expect(found.contains { $0.name == "New Tab" })
        // One tab: no bar.
        let alone = try await elements(TabStrip(tabs: WindowTabs()), size: CGSize(width: 700, height: 60))
        #expect(!alone.contains { $0.name == "New Tab" })
    }

    @Test func theInspectorOutlineSaysTheLevel() async throws {
        let model = WindowModel()
        model.open("Notes.md", store: store)
        let found = try await elements(InspectorView(model: model), size: CGSize(width: 320, height: 900))
        expectNamedButtons(found)
        #expect(found.contains { $0.name == "Heading level 2, One" })
        #expect(found.contains { $0.name == "Heading level 3, Two" })
    }

    /// The Problems panel says each finding's level and line in words, and
    /// names its icon buttons.
    @Test func theProblemsPanelSaysEachFindingInWords() async throws {
        let cli = try FakeCLI()
        store.checks.opened(root)
        store.checks.locate = { cli.path }
        store.checks.refresh()
        for _ in 0..<100 where store.checks.problems.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let found = try await elements(ProblemsPanel(model: WindowModel()), size: CGSize(width: 900, height: 300))
        expectNamedButtons(found)
        let names = found.map(\.name)
        #expect(names.contains("Error, line 2: the body is joined to the title. callout-body"))
        #expect(names.contains("Warning, line 1: bare URL. MD034"))
        #expect(names.contains("Fix MD034 in Home"))
        #expect(names.contains("Hide Problems"))
        #expect(names.contains("Check Again"))
    }

    @Test func aSplitPaneHasANamedCloseButton() async throws {
        let model = WindowModel()
        model.open("Notes.md", store: store)
        model.toggleSplit()
        let found = try await elements(Breadcrumb(path: "Work/Plan.md", model: model, onClose: {}), size: CGSize(width: 700, height: 40))
        expectNamedButtons(found)
        #expect(found.contains { $0.name == "Close Pane" })
        #expect(found.contains { $0.name == "Folder Work" })
    }

    /// The breadcrumb in plain text says what it said with its icons and its
    /// glass: the vault, each folder, the note, and how long the note is,
    /// which a narrow pane does not draw until the pointer is over the bar.
    @Test func theBreadcrumbNamesEachCrumbAndSaysTheWordCountInANarrowPaneToo() async throws {
        try FileManager.default.createDirectory(at: root.appending(path: "Work/Deep"), withIntermediateDirectories: true)
        try ("# Long\n\n" + Array(repeating: "word", count: 440).joined(separator: " ") + "\n")
            .write(to: root.appending(path: "Work/Deep/Long.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        let model = WindowModel()
        model.open("Work/Deep/Long.md", store: store)
        for width in [Breadcrumb.roomy - 220, Breadcrumb.roomy + 180] {
            let found = try await elements(Breadcrumb(path: "Work/Deep/Long.md", model: model), size: CGSize(width: width, height: 40))
            expectNamedButtons(found)
            let names = found.map(\.name)
            #expect(names.contains("Path of the note"))
            #expect(names.contains("Vault \(store.name)"))
            #expect(names.contains("Folder Work") && names.contains("Folder Deep"))
            #expect(names.contains("Long"))
            #expect(names.contains("441 words, 2 minutes to read"), "at \(width) points: \(names)")
            #expect(!names.contains("Close Pane"))
        }
        #expect(Breadcrumb.reading(441).drawn == "441 words · 2 min")
        #expect(Breadcrumb.reading(60).said == "60 words, 1 minutes to read")
    }

    @Test func reviewCardsSaysTheQuestionAndHidesTheAnswer() async throws {
        let deck = root.appending(path: Drill.folder)
        try FileManager.default.createDirectory(at: deck, withIntermediateDirectories: true)
        try "## Part 1\n\n### Q1. What is a goroutine?\n\nA function run on its own.\n".write(to: deck.appending(path: "Go.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        store.drill.follow(store)
        for _ in 0..<100 where !store.drill.ready { try await Task.sleep(for: .milliseconds(20)) }
        let model = WindowModel()
        model.showsDrill = true
        let found = try await elements(DrillView(model: model))
        expectNamedButtons(found)
        // macOS 27 says the label of a combined text as its value, macOS 26 as its name.
        #expect(found.contains { ($0.name.isEmpty ? $0.value : $0.name).hasPrefix("Question: Q1. What is a goroutine?. From Go › Part 1") })
        // The page's heading, then the progress in words.
        #expect(found.contains { $0.name == "Review Cards" } && found.contains { $0.name == "Progress: Card 1 of 1" })
        #expect(found.contains { $0.name == "Show Answer" })
        // The answer is not read out before it is shown.
        #expect(!found.contains { $0.value.contains("A function run on its own") || $0.name.contains("A function run on its own") })
    }

    @Test func theHomePageNamesItsControlsAndHidesThePicture() async throws {
        try FileManager.default.createDirectory(at: root.appending(path: ".obsidian/plugins/beautitab"), withIntermediateDirectories: true)
        try #"{"greetingText": "Hello, Tester.", "showBookmarks": true}"#
            .write(to: root.appending(path: ".obsidian/plugins/beautitab/data.json"), atomically: true, encoding: .utf8)
        store.toggleBookmark("Notes.md")
        let picture = root.appending(path: "home.png")
        try HomeViewTests.picture(at: picture, red: 0.2, green: 0.3, blue: 0.5, width: 64, height: 40)
        store.settings.homeImage = picture.path
        let model = WindowModel()
        model.open("Work/Plan.md", store: store)
        model.focused.request = nil
        let found = try await elements(HomeView(model: model, pane: model.focused))
        expectNamedButtons(found)
        let names = found.map(\.name)
        // The time, the date and the greeting are one text.
        #expect(found.contains { ($0.name + $0.value).contains("Hello, Tester.") })
        #expect(names.contains("Find a note"))
        #expect(names.contains("Plan, in Work"))
        #expect(names.contains("Notes"))
        // The picture and the icons are decoration.
        #expect(!found.contains { $0.role == NSAccessibility.Role.image.rawValue }, "\(found.filter { $0.role == NSAccessibility.Role.image.rawValue })")
    }

    @Test func theTaskSheetNamesItsFieldsAndSaysTheChoice() async throws {
        let found = try await elements(TaskEditSheet(task: TaskRef(path: "Work/Plan.md", line: 3)))
        expectNamedButtons(found)
        #expect(found.contains { $0.name == "Task" })
        // Start, Created and Repeat are folded under More while they are empty.
        #expect(found.contains { $0.name == "More Fields" })
        #expect(found.contains { $0.name == "Due date" })
    }

    @Test func theMoveSheetListsFoldersAsButtons() async throws {
        let found = try await elements(FileActionSheet(action: .move("Notes.md"), model: WindowModel()))
        expectNamedButtons(found)
        #expect(found.contains { $0.role == NSAccessibility.Role.button.rawValue && $0.name == "Work" })
    }

    @Test func replaceInVaultNamesItsFieldsAndBoxes() async throws {
        let found = try await elements(VaultReplaceSheet(target: ReplaceTarget(folder: "")))
        expectNamedButtons(found)
        #expect(found.contains { $0.name == "Find" })
        #expect(found.contains { $0.name == "Replace with" })
    }

    @Test func quickCaptureAndTheIconPickerHaveNoUnnamedButtons() async throws {
        let capture = try await elements(CaptureView(model: CaptureModel(), add: { _ in }, close: {}), size: CGSize(width: 560, height: 140))
        expectNamedButtons(capture)
        #expect(capture.contains { $0.name == "Add as Task" })
        let icons = try await elements(IconPicker(target: IconTarget(path: "Notes.md", folder: false)))
        expectNamedButtons(icons)
        #expect(icons.contains { $0.name == "No colour" })
        #expect(icons.contains { $0.role == NSAccessibility.Role.textField.rawValue && $0.name == "Find an icon" })
    }

    /// The reader page in a real web view: the controls the page adds after
    /// rendering (fold chevrons, copy buttons, find bar) have names, a task
    /// in progress is a mixed box, a callout is a note.
    @Test func theReaderPageNamesItsControls() async throws {
        try "# Page\n\n## Part\n\nText.\n\n```swift\nlet a = 1\n```\n\n- [/] Half done\n\n> [!tip] Mind\n> Body\n".write(to: root.appending(path: "Page.md"), atomically: true, encoding: .utf8)
        store.openSynchronously(root)
        var web: WKWebView?
        let reader = ReaderView(request: ReaderRequest(path: "Page.md"), store: store, onOpen: { _, _, _ in }, onTag: { _ in }, onView: { web = $0 })
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: reader.environment(store))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        var found: String?
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(150))
            guard let web else { continue }
            let script = """
                (() => { const q = (s, a) => document.querySelector(s)?.getAttribute(a) ?? "";
                  if (!document.querySelector('.code-copy')) return null;
                  window.daftar.findCommand('open');
                  return [q('.fold-toggle', 'aria-label'), q('.fold-toggle', 'aria-expanded'), q('.code-copy', 'aria-label'),
                    String(document.querySelector('input.task-list-item-checkbox')?.indeterminate), q('input.task-list-item-checkbox', 'aria-label'),
                    q('.callout', 'role'), q('#progress', 'role'), q('.find-close', 'aria-label'), q('.find-bar input', 'aria-label')].join('|'); })()
                """
            if let result = try? await web.evaluateJavaScript(script) as? String { found = result; break }
        }
        #expect(found == "Fold “Page”|true|Copy code|true|Half done, in progress|note|progressbar|Close find|Find in note")
    }
}
