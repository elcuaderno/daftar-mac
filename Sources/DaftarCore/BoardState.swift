import Foundation

/// How the person left the board: its grouping, the note it is filtered to
/// and what else it shows. State, not a setting: the app keeps it for each
/// vault in its state folder, so the board comes back as it was after a
/// card is opened, a tab is changed or the app is started again.
public struct BoardState: Equatable, Sendable {
    public var grouping = TaskBoard.Grouping.status
    /// The note the board is filtered to, by its vault path; nil is every note.
    public var file: String?
    /// The words the cards are filtered by. Kept while the app runs and
    /// never written: a typed search does not come back after a quit.
    public var query = ""
    /// Every done and cancelled task, not only the last two weeks'.
    public var allClosed = false
    /// The boxes with no date in notes outside `tasks.folders` too.
    public var checklists = false

    public init(grouping: TaskBoard.Grouping = .status, file: String? = nil, query: String = "", allClosed: Bool = false, checklists: Bool = false) {
        self.grouping = grouping
        self.file = file
        self.query = query
        self.allClosed = allClosed
        self.checklists = checklists
    }

    /// The state as it is written: without the typed words.
    public var kept: BoardState {
        var kept = self
        kept.query = ""
        return kept
    }

    /// The state [data] holds. Whatever cannot be read is the default: a
    /// grouping this version does not know, a key that is not there, a
    /// value of another kind, bytes that are no JSON. Never an error.
    public static func decode(_ data: Data) -> BoardState {
        (try? JSONDecoder().decode(BoardState.self, from: data)) ?? BoardState()
    }

    /// The state as JSON, keys in order, so the same state is the same bytes.
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }

    /// The state kept in [file]; the default when there is none.
    public static func read(from file: URL) -> BoardState {
        (try? Data(contentsOf: file)).map(decode) ?? BoardState()
    }

    /// Writes the state to [file], making its folder; false when it could not.
    @discardableResult
    public func write(to file: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded().write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

extension BoardState: Codable {
    private enum Keys: String, CodingKey {
        case grouping, file, allClosed, checklists
    }

    public init(from decoder: Decoder) throws {
        self.init()
        guard let values = try? decoder.container(keyedBy: Keys.self) else { return }
        if let name = try? values.decode(String.self, forKey: .grouping), let known = TaskBoard.Grouping(rawValue: name) { grouping = known }
        if let path = try? values.decode(String.self, forKey: .file), !path.isEmpty { file = path }
        if let all = try? values.decode(Bool.self, forKey: .allClosed) { allClosed = all }
        if let lists = try? values.decode(Bool.self, forKey: .checklists) { checklists = lists }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(grouping.rawValue, forKey: .grouping)
        try values.encodeIfPresent(file, forKey: .file)
        try values.encode(allClosed, forKey: .allClosed)
        try values.encode(checklists, forKey: .checklists)
    }
}
