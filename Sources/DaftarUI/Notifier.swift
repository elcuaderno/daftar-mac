import AppKit
import DaftarCore
import Foundation
import UserNotifications

/// Meeting alerts, the morning task digest and the person's own rules
/// (`NotificationRule`), through Notification Center.
///
/// All are planned ahead as notification requests, so they arrive while the
/// app is closed too. They are planned again whenever the vault changes: a
/// week note written by the phone, a task ticked, today's heading written
/// in a note a rule watches.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    /// Nil outside an app bundle (`swift run`), where asking for the center
    /// aborts the process.
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    private var authorized = false

    private static let meetingPrefix = "meeting."
    private static let digestId = "digest"
    private static let rulePrefix = "rule."
    /// An alert asked for again an hour later: planned by the person, not by the vault, so a new plan neither takes it away nor counts it.
    nonisolated static let snoozePrefix = "snooze."
    nonisolated private static let joinAction = "join"
    nonisolated static let openTodayAction = "openToday"
    nonisolated static let snoozeAction = "snooze"
    nonisolated static let doneAction = "done"
    /// The digest and a rule's list of tasks: Open Today and Remind Me in an Hour.
    static let tasksCategory = "tasks"
    /// A rule's alert about one task: Mark Done too.
    static let taskCategory = "task"

    /// A store that has loaded, for an action taken on a banner: set at each plan.
    private weak var store: VaultStore?

    func start() {
        guard let center else { return }
        center.delegate = self
        let join = UNNotificationAction(identifier: Self.joinAction, title: "Join", options: [.foreground])
        let open = UNNotificationAction(identifier: Self.openTodayAction, title: "Open Today", options: [.foreground])
        let snooze = UNNotificationAction(identifier: Self.snoozeAction, title: "Remind Me in an Hour", options: [])
        let done = UNNotificationAction(identifier: Self.doneAction, title: "Mark Done", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "meeting", actions: [join], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.tasksCategory, actions: [open, snooze], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.taskCategory, actions: [done, open, snooze], intentIdentifiers: []),
        ])
        Task {
            authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    /// One alert the vault calls for, as plain values, so a plan can be
    /// compared with the one before.
    struct Planned: Equatable {
        var id: String
        var title: String
        var body: String
        var category = ""
        var userInfo: [String: String] = [:]
        /// Meetings ring; the digest comes in silence.
        var sound = false
        var at: DateComponents

        var request: UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if sound { content.sound = .default }
            if !category.isEmpty { content.categoryIdentifier = category }
            content.userInfo = userInfo
            return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false))
        }
    }

    /// What was asked of Notification Center last, kept until the app quits.
    private var planned: [Planned]?

    /// The note each tonight rule rings with next, by the rule's id: the one
    /// of the night it rings in, so the home page's while that night lasts.
    static func tonightsNotes(store: VaultStore, now: Date = Date()) async -> [String: TonightsNote] {
        var notes: [String: TonightsNote] = [:]
        for rule in store.settings.notificationRules where rule.kind == .tonight {
            guard let next = rule.next(now: now, due: { _ in true }) else { continue }
            notes[rule.id] = await store.tonight.read(store, night: TonightsRead.night(next.at))
        }
        return notes
    }

    /// The meeting alerts, the digest and the rules' alerts the vault calls
    /// for now; [tonight] is what `tonightsNotes` found, read off the main thread.
    static func plan(store: VaultStore, now: Date = Date(), tonight: [String: TonightsNote] = [:]) -> [Planned] {
        let settings = store.settings
        var out: [Planned] = []
        let minute: (Date) -> DateComponents = { Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
        if settings.meetingAlerts {
            let lead = TimeInterval(settings.meetingLead * 60)
            let meetings = store.calendarDays(from: Day(date: now, in: .current), count: 3).flatMap(\.meetings)
                .filter { ($0.start ?? .distantPast).addingTimeInterval(-lead) > now }
                .prefix(40)
            for meeting in meetings {
                guard let start = meeting.start else { continue }
                let time = start.formatted(date: .omitted, time: .shortened)
                var body = settings.meetingLead > 0 ? "In \(settings.meetingLead) minutes, at \(time)" : "Now, at \(time)"
                if let overlaps = meeting.overlaps { body += ". Overlaps \(overlaps)" }
                out.append(Planned(
                    id: meetingPrefix + meeting.id, title: meeting.title + (meeting.tentative ? " (maybe)" : ""), body: body,
                    category: meeting.join == nil ? "" : "meeting", userInfo: meeting.join.map { ["join": $0.absoluteString] } ?? [:],
                    sound: true, at: minute(start.addingTimeInterval(-lead))))
            }
        }
        if settings.taskDigest {
            let (at, day) = nextDigest(minutes: settings.digestTime, now: now)
            let groups = store.taskGroups(today: day, days: 0)
            // Only the tasks every line of `notifications.digest_filter` matches.
            let keep = { (tasks: [VaultTask]) in
                TasksQuery.filtered(tasks, by: settings.digestFilter, today: day, statuses: store.index.statuses)
            }
            if let digest = TaskLists.digest(due: keep(groups.today), overdue: keep(groups.overdue), slipped: keep(groups.slipped)) {
                out.append(Planned(
                    id: digestId, title: digest.title, body: digest.body, category: tasksCategory, userInfo: ["open": "today"], at: minute(at)))
            }
        }
        for rule in settings.notificationRules {
            switch rule.kind {
            case .heading:
                let text = store.url(of: rule.note).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                guard let (at, day) = rule.next(now: now, text: text) else { continue }
                out.append(Planned(
                    id: rule.alertId, title: rule.alertTitle, body: rule.body(day), userInfo: ["open": rule.note], sound: true, at: minute(at)))
            case .query:
                var found: [VaultTask] = []
                guard let (at, _) = rule.next(now: now, due: { day in
                    found = rule.tasks(in: store.index, today: day)
                    return !found.isEmpty
                }) else { continue }
                // One task: the banner can tick it, by the place and the line it had.
                let one = found.count == 1 ? found.first : nil
                out.append(Planned(
                    id: rule.alertId, title: rule.alertTitle, body: rule.body(tasks: found.map { TaskRow.plain($0.task.text) }),
                    category: one == nil ? tasksCategory : taskCategory, userInfo: ["open": "today"].merging(one.map(doneInfo) ?? [:]) { $1 },
                    sound: true, at: minute(at)))
            case .quiet:
                let changed = lastChange(of: rule.note, in: store)
                var quiet = 0
                guard let (at, _) = rule.next(now: now, due: { day in
                    quiet = rule.quietDays(lastChange: changed, day: day) ?? 0
                    return quiet > 0
                }) else { continue }
                out.append(Planned(
                    id: rule.alertId, title: rule.alertTitle, body: rule.body(quietFor: changed == nil ? nil : quiet), userInfo: ["open": rule.note],
                    sound: true, at: minute(at)))
            case .tonight:
                guard let note = tonight[rule.id], let (at, _) = rule.next(now: now, due: { _ in true }) else { continue }
                out.append(Planned(
                    id: rule.alertId, title: rule.alertTitle, body: rule.body(tonight: note), userInfo: ["open": note.path], sound: true, at: minute(at)))
            case .tracker(let id):
                guard let tracker = settings.trackers.first(where: { $0.id == id }) else { continue }
                let text = store.text(of: tracker.note)
                var alert: (title: String, body: String)?
                guard let (at, _) = rule.next(now: now, due: { day in
                    alert = rule.alert(tracker: tracker, text: text, day: day)
                    return alert != nil
                }), let alert else { continue }
                out.append(Planned(
                    id: rule.alertId, title: alert.title, body: alert.body, userInfo: ["open": Destination.trackers.id], sound: true, at: minute(at)))
            case .ahead:
                let dates = store.index.dates { store.excluded.contains($0) }
                var body: String?
                guard let (at, _) = rule.next(now: now, due: { day in
                    body = rule.body(ahead: dates, day: day)
                    return body != nil
                }), let body else { continue }
                out.append(Planned(
                    id: rule.alertId, title: rule.alertTitle, body: body, userInfo: ["open": Destination.datesAhead.id], sound: true, at: minute(at)))
            }
        }
        return out
    }

    /// `plan` with the notes of its tonight rules; nil when a newer plan took
    /// this one's place while they were read, so that a slow read never puts
    /// back what the vault said before.
    static func wanted(store: VaultStore, now: Date = Date()) async -> [Planned]? {
        let tonight = await tonightsNotes(store: store, now: now)
        return Task.isCancelled ? nil : plan(store: store, now: now, tonight: tonight)
    }

    /// When the note at [path] last changed: its last commit in the vault's
    /// history, else the file's modified time; nil for a note that is not there.
    static func lastChange(of path: String, in store: VaultStore) -> Date? {
        guard let url = store.url(of: path), FileManager.default.fileExists(atPath: url.path) else { return nil }
        if store.isRepository, let root = store.root, let date = Git(root: root).lastCommitDate(of: path) { return date }
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Replaces every pending request with the ones the vault calls for now,
    /// unless they are the ones already pending: the vault changes at every
    /// save, its alerts seldom, and each request is a round trip to the
    /// notification server, which writes its store.
    func plan(store: VaultStore) async {
        guard let center else { return }
        if !authorized { authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }
        guard authorized else { return }
        self.store = store
        guard let wanted = await Self.wanted(store: store) else { return }
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter(Self.isPlanned)
        if wanted == planned, Set(pending) == Set(wanted.map(\.id)) { return }
        planned = nil
        center.removePendingNotificationRequests(withIdentifiers: pending)
        for request in wanted { try? await center.add(request.request) }
        planned = wanted
    }

    /// Whether the request [id] is one a plan makes, and so one a new plan
    /// replaces. A snoozed alert (`snoozePrefix`) is not: it stays until it
    /// rings, and its id is not compared with the plan.
    static func isPlanned(_ id: String) -> Bool {
        id.hasPrefix(meetingPrefix) || id == digestId || id.hasPrefix(rulePrefix)
    }

    /// The id an alert snoozed from [id] is asked for again under: one for
    /// each alert, so a second snooze replaces the first.
    nonisolated static func snoozedId(_ id: String) -> String {
        id.hasPrefix(snoozePrefix) ? id : snoozePrefix + id
    }

    /// What Mark Done needs to find [task] again: its note, line, status and text.
    static func doneInfo(_ task: VaultTask) -> [String: String] {
        ["path": task.path, "line": String(task.task.line), "status": String(task.task.status), "text": task.task.text]
    }

    /// Mark Done on a banner: ticks the task [info] names, only while the
    /// index has that task at that line, with that status and text; the
    /// store's toggle then reads the file again and refuses a line that
    /// changed. False when nothing was asked of the store.
    @discardableResult
    static func markDone(_ info: [String: String], store: VaultStore) -> Bool {
        guard let path = info["path"], let line = info["line"].flatMap(Int.init), let status = info["status"]?.first, let text = info["text"],
            let task = store.index.notes[path]?.parsed.tasks.first(where: { $0.line == line }),
            task.status == status, task.text == text
        else {
            store.notice = "That task changed since the alert. Nothing was written."
            return false
        }
        store.toggleTask(path: path, line: line, status: status)
        return true
    }

    /// The store once a vault has loaded, waited for as Services waits: a
    /// banner's action may start the app.
    private func loadedStore(waiting limit: Duration = .seconds(60)) async -> VaultStore? {
        let end = ContinuousClock.now + limit
        while ContinuousClock.now < end {
            if let store = store ?? QuickCaptureController.shared.store, store.root != nil, !store.loading { return store }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// Remind Me in an Hour: the same alert, asked for again in an hour.
    nonisolated private static func snooze(_ request: UNNotificationRequest, in center: UNUserNotificationCenter) async {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return }
        let again = UNNotificationRequest(
            identifier: Self.snoozedId(request.identifier), content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false))
        try? await center.add(again)
    }

    /// The next time the digest is due, and the day it is about.
    static func nextDigest(minutes: Int, now: Date = Date()) -> (Date, Day) {
        let calendar = Calendar.current
        var at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now)!
        if at <= now { at = calendar.date(byAdding: .day, value: 1, to: at)! }
        return (at, Day(date: at, in: .current))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case Self.snoozeAction:
            await Self.snooze(response.notification.request, in: center)
            return
        case Self.doneAction:
            let plain = info.reduce(into: [String: String]()) { if let key = $1.key as? String, let value = $1.value as? String { $0[key] = value } }
            if let store = await loadedStore() { await MainActor.run { _ = Self.markDone(plain, store: store) } }
            return
        case Self.openTodayAction:
            if let url = Self.openURL("today") { await MainActor.run { _ = NSWorkspace.shared.open(url) } }
            return
        default: break
        }
        if let join = info["join"] as? String, let url = URL(string: join), Vault.leavesTheApp(url),
            response.actionIdentifier == Self.joinAction || response.actionIdentifier == UNNotificationDefaultActionIdentifier
        {
            await MainActor.run { _ = NSWorkspace.shared.open(url) }
        } else if let path = info["open"] as? String, let url = Self.openURL(path) {
            await MainActor.run { _ = NSWorkspace.shared.open(url) }
        }
    }

    /// `daftar://open?path=…`: the Today page for `today`, else the note at [path].
    nonisolated static func openURL(_ path: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "daftar"
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "path", value: path)]
        return parts.url
    }
}
