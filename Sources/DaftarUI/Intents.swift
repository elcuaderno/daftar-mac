import AppIntents
import DaftarCore
import Foundation

// Daftar's actions for Shortcuts, Spotlight and Siri. Each one goes through
// what the app already does for another app: a place or a note opens by its
// `daftar://open` link, as a click on a link does (`WindowModel.handle`), and
// a task or an inbox line is written as Today's quick add and the Services
// menu write them (`TodayQuickAdd.add`, `DaftarServices.add`). The vault is
// waited for as a service waits for it, since an action may start the app.

/// A place of the sidebar that an action opens, by its link name (`Destination`).
enum DaftarPlace: String, AppEnum {
    case today, inbox, upcoming, ready, waiting, review
    case weeklyReview = "weekly-review"
    case updates

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
    static let caseDisplayRepresentations: [DaftarPlace: DisplayRepresentation] = [
        .today: DisplayRepresentation(title: "Today", image: .init(systemName: "checkmark.circle")),
        .inbox: DisplayRepresentation(title: "Inbox", image: .init(systemName: "tray")),
        .upcoming: DisplayRepresentation(title: "Upcoming", image: .init(systemName: "calendar")),
        .ready: DisplayRepresentation(title: "Ready", image: .init(systemName: "checkmark.seal")),
        .waiting: DisplayRepresentation(title: "Waiting", image: .init(systemName: "person.crop.circle.badge.clock")),
        .review: DisplayRepresentation(title: "Review", image: .init(systemName: "calendar.badge.checkmark")),
        .weeklyReview: DisplayRepresentation(title: "Weekly Review", image: .init(systemName: "doc.text.magnifyingglass")),
        .updates: DisplayRepresentation(title: "Updates", image: .init(systemName: "sparkles")),
    ]
}

/// A note of the vault, by its vault path.
struct NoteEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Note"
    static let defaultQuery = NoteQuery()

    var id: String

    var displayRepresentation: DisplayRepresentation {
        let folder = QuickSwitcher.folder(of: id)
        return DisplayRepresentation(title: "\(Vault.title(of: id))", subtitle: folder.isEmpty ? nil : "\(folder)")
    }
}

/// The notes an action may name: found by their name as Quick Open finds
/// them (`QuickSwitcher`), the notes read last first.
struct NoteQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [NoteEntity] {
        await DaftarIntents.notes { store in identifiers.filter { store.index.files.contains($0) } }
    }

    func entities(matching string: String) async throws -> [NoteEntity] {
        await DaftarIntents.notes { store in store.quickOpen(string, recent: DaftarIntents.recent, limit: 40) }
    }

    func suggestedEntities() async throws -> [NoteEntity] {
        await DaftarIntents.notes { store in store.quickOpen("", recent: DaftarIntents.recent, limit: 20) }
    }
}

struct OpenPlaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Place"
    static let description = IntentDescription("Opens a page of Daftar: Today, the Inbox, Upcoming, Ready, Waiting, Review, the Weekly Review or Updates.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Place", default: .today) var place: DaftarPlace

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$place) in Daftar") }

    func perform() async throws -> some IntentResult {
        try await DaftarIntents.open(place.rawValue)
        return .result()
    }
}

struct OpenNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Note"
    static let description = IntentDescription("Opens a note of the vault in Daftar.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Note") var note: NoteEntity

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$note) in Daftar") }

    func perform() async throws -> some IntentResult {
        try await DaftarIntents.open(note.id)
        return .result()
    }
}

struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription(
        "Adds a task to today's section of the inbox note, as Today's quick add does: \"Call the bank tomorrow p1\" is read into its text, date and priority.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Task", inputOptions: String.IntentInputOptions(multiline: false)) var text: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to Daftar") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let path = try await DaftarIntents.addTask(text)
        return .result(dialog: "Added to \(Vault.title(of: path)).")
    }
}

struct AddToInboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Inbox"
    static let description = IntentDescription("Adds a line to today's section of the inbox note, as the Services menu's Add to Daftar Scratchpad does.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: false)) var text: String

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to the Daftar inbox") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let path = try await DaftarIntents.addToInbox(text)
        return .result(dialog: "Added to \(Vault.title(of: path)).")
    }
}

/// The actions that Spotlight and Shortcuts list with no setup.
struct DaftarShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(), phrases: ["Add a task in \(.applicationName)", "New \(.applicationName) task"],
            shortTitle: "Add Task", systemImageName: "checkmark.circle")
        AppShortcut(
            intent: AddToInboxIntent(), phrases: ["Add to the \(.applicationName) inbox", "Capture in \(.applicationName)"],
            shortTitle: "Add to Inbox", systemImageName: "tray")
        AppShortcut(
            intent: OpenPlaceIntent(), phrases: ["Open \(\.$place) in \(.applicationName)", "Show \(.applicationName) \(\.$place)"],
            shortTitle: "Open Place", systemImageName: "square.grid.2x2")
        AppShortcut(
            intent: OpenNoteIntent(), phrases: ["Open a note in \(.applicationName)"],
            shortTitle: "Open Note", systemImageName: "doc.text")
        AppShortcut(
            intent: CompleteTaskIntent(), phrases: ["Complete a task in \(.applicationName)", "Tick off a \(.applicationName) task"],
            shortTitle: "Complete Task", systemImageName: "checkmark.circle.fill")
        AppShortcut(
            intent: SearchNotesIntent(), phrases: ["Search \(.applicationName)", "Search my \(.applicationName) notes"],
            shortTitle: "Search Notes", systemImageName: "magnifyingglass")
    }
}

/// Why an action did nothing, in words Shortcuts shows.
struct DaftarIntentError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource

    static let noVault = DaftarIntentError(localizedStringResource: "Daftar has no vault open. Choose one in Daftar first.")
    static let noTask = DaftarIntentError(localizedStringResource: "There is no text for a task.")
    static let noText = DaftarIntentError(localizedStringResource: "There is no text to add.")
    static func notAdded(_ reason: String?) -> DaftarIntentError {
        DaftarIntentError(localizedStringResource: "Not added: \(reason ?? "the inbox note could not be written").")
    }
}

/// The work of the actions, on the main actor, where the store lives.
@MainActor
enum DaftarIntents {
    /// The notes of the window in front, read last first.
    static var recent: [String] { ActiveWindow.shared.model?.recent ?? [] }

    /// The notes among the paths [find] gives, once the vault is loaded.
    static func notes(_ find: @MainActor (VaultStore) -> [String]) async -> [NoteEntity] {
        guard let store = await DaftarServices.shared.loadedStore() else { return [] }
        return find(store).filter(Vault.isNote).map(NoteEntity.init(id:))
    }

    /// Opens a place or a note by its `daftar://open?path=` link, in a window.
    static func open(_ path: String) async throws {
        guard await DaftarServices.shared.loadedStore() != nil else { throw DaftarIntentError.noVault }
        var address = URLComponents(string: "daftar://open")!
        address.queryItems = [URLQueryItem(name: "path", value: path)]
        guard let url = address.url else { return }
        DaftarServices.shared.deliver(url)
    }

    /// Today's quick add, from words: the scratchpad's path, or why not.
    static func addTask(_ text: String) async throws -> String {
        guard let fields = TaskLists.quickTask(text, today: .today()), let line = TaskLine.written(fields) else { throw DaftarIntentError.noTask }
        guard let store = await DaftarServices.shared.loadedStore() else { throw DaftarIntentError.noVault }
        guard let path = await TodayQuickAdd.add(line, store: store) else { throw DaftarIntentError.notAdded(store.notice) }
        return path
    }

    /// Send to Daftar's line: the scratchpad's path, or why not (quick capture then has the line).
    static func addToInbox(_ text: String) async throws -> String {
        guard let line = SendToDaftar.scratchpadLine(text: text, url: nil) else { throw DaftarIntentError.noText }
        guard await DaftarServices.shared.loadedStore() != nil else { throw DaftarIntentError.noVault }
        guard let path = await DaftarServices.shared.add(line) else { throw DaftarIntentError.notAdded(nil) }
        return path
    }
}
