import AppIntents
import DaftarCore
import Foundation

// More of Daftar's actions for Shortcuts: a task ticked or postponed, the
// vault searched, and a Focus filter that sets the area focus. A task is
// named by its note and line, and carries its text: the action writes only
// when that line still holds that text, as a click on a row does
// (`VaultStore.toggleTask`, `VaultStore.moveTask`).

/// An open task of the vault.
struct TaskEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Task"
    static let defaultQuery = TaskQuery()

    /// `Folder/Note.md:12`, as `VaultTask.id`.
    var id: String
    /// The line's task text, as the index read it when the task was found.
    var text: String
    var path: String
    /// The day it is due, scheduled or starts, the first there is.
    var day: String?

    init(_ task: VaultTask) {
        id = task.id
        text = task.task.text
        path = task.path
        day = task.task.due ?? task.task.scheduled ?? task.task.start
    }

    var displayRepresentation: DisplayRepresentation {
        let note = Vault.title(of: path)
        return DisplayRepresentation(title: "\(TaskText.plain(text))", subtitle: "\(day.map { "\(note) · \($0)" } ?? note)")
    }
}

/// Today's tasks first; found by their words, as the vault folds them for search.
struct TaskQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [TaskEntity] {
        await DaftarTaskIntents.tasks { store in
            let wanted = Set(identifiers)
            return store.index.tasks.filter { wanted.contains($0.id) }
        }
    }

    func entities(matching string: String) async throws -> [TaskEntity] {
        await DaftarTaskIntents.tasks { store in
            let words = Slugs.matching(string).split(separator: " ").map(String.init)
            return Array(DaftarTaskIntents.open(store).filter { task in
                let text = Slugs.matching(TaskText.plain(task.task.text))
                return words.allSatisfy { text.contains($0) }
            }.prefix(40))
        }
    }

    func suggestedEntities() async throws -> [TaskEntity] {
        await DaftarTaskIntents.tasks { store in Array(store.taskGroups(today: .today()).doTodayTasks(today: .today()).prefix(40)) }
    }
}

struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let description = IntentDescription("Marks a task done in its note, with today's ✅ date, as a tick in Daftar does.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Task") var task: TaskEntity

    static var parameterSummary: some ParameterSummary { Summary("Complete \(\.$task)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await DaftarTaskIntents.complete(task)
        return .result(dialog: "Done: \(text).")
    }
}

/// How far Postpone Task moves a task's day (`TaskLine.Postpone`).
enum PostponeSpan: String, AppEnum {
    case day, twoDays, threeDays, week, twoWeeks, month

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Postpone by"
    static let caseDisplayRepresentations: [PostponeSpan: DisplayRepresentation] = [
        .day: "a Day", .twoDays: "2 Days", .threeDays: "3 Days", .week: "a Week", .twoWeeks: "2 Weeks", .month: "a Month",
    ]

    var postpone: TaskLine.Postpone { TaskLine.Postpone(rawValue: rawValue) ?? .day }
}

struct PostponeTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Postpone Task"
    static let description = IntentDescription("Moves a task's day later, as Postpone in Daftar does. A task with no day is left as it is.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Task") var task: TaskEntity
    @Parameter(title: "By", default: .day) var span: PostponeSpan

    static var parameterSummary: some ParameterSummary { Summary("Postpone \(\.$task) by \(\.$span)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await DaftarTaskIntents.postpone(task, by: span.postpone)
        return .result(dialog: "Postponed: \(text).")
    }
}

struct SearchNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Notes"
    static let description = IntentDescription("Finds the notes whose text has the words, as Daftar's search does, and gives them to the shortcut.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Words") var query: String

    static var parameterSummary: some ParameterSummary { Summary("Search Daftar for \(\.$query)") }

    func perform() async throws -> some IntentResult & ReturnsValue<[NoteEntity]> {
        .result(value: try await DaftarTaskIntents.search(query))
    }
}

/// An area of the vault's `.daftar.toml` (`Areas`).
struct AreaEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Area"
    static let defaultQuery = AreaQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct AreaQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [AreaEntity] {
        await DaftarTaskIntents.areas().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [AreaEntity] { await DaftarTaskIntents.areas() }
}

/// A Focus filter: a macOS Focus (Work, Personal) sets the focus of Daftar's
/// windows to an area; when the Focus ends, the system runs it with no area
/// and the focus is cleared.
struct DaftarFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Daftar's Focus"
    static let description = IntentDescription("Narrows Daftar's tasks and pages to an area while this Focus is on.")

    @Parameter(title: "Area") var area: AreaEntity?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(area.map { "Focus on \($0.name)" } ?? "No focus")")
    }

    func perform() async throws -> some IntentResult {
        await DaftarTaskIntents.focus(area?.id)
        return .result()
    }
}

/// The work of these actions, on the main actor, where the store lives.
@MainActor
enum DaftarTaskIntents {
    /// The open tasks, by the vault's statuses.
    static func open(_ store: VaultStore) -> [VaultTask] {
        let statuses = store.index.statuses
        return store.index.tasks.filter { !statuses.isClosed($0.task.status) }
    }

    static func tasks(_ find: @MainActor (VaultStore) -> [VaultTask]) async -> [TaskEntity] {
        guard let store = await DaftarServices.shared.loadedStore() else { return [] }
        return find(store).map(TaskEntity.init)
    }

    /// The task [entity] names, when its line still holds its text, with the store.
    static func current(_ entity: TaskEntity) async throws -> (VaultStore, VaultTask) {
        guard let store = await DaftarServices.shared.loadedStore() else { throw DaftarIntentError.noVault }
        guard !store.readOnly else { throw DaftarIntentError(localizedStringResource: "The vault is read-only.") }
        guard let task = store.index.tasks.first(where: { $0.id == entity.id && $0.task.text == entity.text }) else {
            throw DaftarIntentError(localizedStringResource: "The task changed in its note since it was chosen. Nothing was written.")
        }
        return (store, task)
    }

    static func complete(_ entity: TaskEntity) async throws -> String {
        let (store, task) = try await current(entity)
        guard !store.index.statuses.isClosed(task.task.status) else {
            throw DaftarIntentError(localizedStringResource: "The task is already closed.")
        }
        store.toggleTask(path: task.path, line: task.task.line, status: task.task.status)
        return TaskText.plain(task.task.text)
    }

    static func postpone(_ entity: TaskEntity, by span: TaskLine.Postpone) async throws -> String {
        let (store, task) = try await current(entity)
        guard task.task.due ?? task.task.scheduled ?? task.task.start != nil else {
            throw DaftarIntentError(localizedStringResource: "The task has no day to postpone.")
        }
        guard store.moveTask(task, to: .postpone(span)) else {
            throw DaftarIntentError(localizedStringResource: "The task changed in its note. Nothing was written.")
        }
        return TaskText.plain(task.task.text)
    }

    static func search(_ query: String) async throws -> [NoteEntity] {
        guard let store = await DaftarServices.shared.loadedStore() else { throw DaftarIntentError.noVault }
        var seen = Set<String>()
        return store.search.search(query, limit: 50).map(\.path)
            .filter { Vault.isNote($0) && !store.excluded.contains($0) && seen.insert($0).inserted }
            .prefix(20).map(NoteEntity.init(id:))
    }

    static func areas() async -> [AreaEntity] {
        guard let store = await DaftarServices.shared.loadedStore() else { return [] }
        return store.areas.list.map { AreaEntity(id: $0.id, name: $0.name) }
    }

    /// Every window's focus, and the one a new window starts with.
    static func focus(_ id: String?) async {
        guard let store = await DaftarServices.shared.loadedStore() else { return }
        let scope = id.flatMap { store.areas.area($0) }.map { AreaScope.area($0.id) }
        store.focusBook.keep(scope)
        for tabs in WindowTabs.all { tabs.setFocus(scope, store: store) }
    }
}
