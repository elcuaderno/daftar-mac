import Foundation

/// How the person left the views of one vault on this Mac: state the app
/// keeps for itself, never a setting. It is read leniently, as everything
/// kept is: a file that is not there or cannot be read is the defaults, a
/// key that is not known is left out, and a value of the wrong kind is its
/// default, so an older or a newer Daftar never fails on it.
public struct ViewMemory: Equatable, Sendable {
    /// The inspector beside a note.
    public var inspector = true
    /// The job board's closed stages, each as a column.
    public var jobClosed = false
    /// The sidebar's Tags section.
    public var sidebarTagsOpen = false
    /// The sidebar's "Updated since you read" section.
    public var sidebarUpdatedOpen = true
    /// The Problems panel's filter, by its name.
    public var problemsFilter = Problems.Filter.all.rawValue

    public init() {}

    /// The Problems panel's filter; a name no filter has is All.
    public var problems: Problems.Filter {
        get { Problems.Filter(rawValue: problemsFilter) ?? .all }
        set { problemsFilter = newValue.rawValue }
    }

    private enum Key: String {
        case inspector, jobClosed = "job_closed", sidebarTagsOpen = "sidebar_tags_open", sidebarUpdatedOpen = "sidebar_updated_open"
        case problemsFilter = "problems_filter"
    }

    public init(data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        // A JSON number is no answer to an open or shut question: only true and false are read.
        func flag(_ key: Key, _ fallback: Bool) -> Bool {
            guard let number = object[key.rawValue] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return fallback }
            return number.boolValue
        }
        inspector = flag(.inspector, inspector)
        jobClosed = flag(.jobClosed, jobClosed)
        sidebarTagsOpen = flag(.sidebarTagsOpen, sidebarTagsOpen)
        sidebarUpdatedOpen = flag(.sidebarUpdatedOpen, sidebarUpdatedOpen)
        if let name = object[Key.problemsFilter.rawValue] as? String, let filter = Problems.Filter(rawValue: name) { problemsFilter = filter.rawValue }
    }

    /// The file's bytes: one object, its keys in order, so the file changes only where a view did.
    public var data: Data {
        let object: [String: Any] = [
            Key.inspector.rawValue: inspector,
            Key.jobClosed.rawValue: jobClosed,
            Key.sidebarTagsOpen.rawValue: sidebarTagsOpen,
            Key.sidebarUpdatedOpen.rawValue: sidebarUpdatedOpen,
            Key.problemsFilter.rawValue: problems.rawValue,
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])) ?? Data("{}".utf8)
    }
}
