import AppKit
import CryptoKit
import DaftarCore
import Observation
import SwiftUI

/// The focus of the windows of one vault (`docs/specs/redesign.md` in
/// daftar-linux, section 6.6): each window has its own, and the one changed
/// last is written to `focus-<hash>.json` in the state folder a second
/// after the change and when the app quits, as `TodayFoldBook` writes the
/// folds. A restart gives it to the window it restores. Never in the vault,
/// never in the settings.
@MainActor @Observable
final class FocusBook {
    /// The id kept for the vault: an area's, or `none`; nil for no focus.
    private(set) var kept: String?
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var save: Task<Void, Never>?

    init() {}

    static func file(root: URL, directory: URL) -> URL {
        let name = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: "focus-\(name).json")
    }

    private struct File: Codable {
        var focus: String?
    }

    /// The focus kept for the vault at [root]; what waited to be written for the vault before is written first.
    func load(root: URL, directory: URL) {
        write()
        let file = Self.file(root: root, directory: directory)
        self.file = file
        kept = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(File.self, from: $0) }?.focus
    }

    /// The vault is left: its focus is written, and none stays for the next one.
    func left() {
        write()
        file = nil
        kept = nil
    }

    /// A window's focus changed to [scope]: written a second later.
    func keep(_ scope: AreaScope?) {
        guard scope?.id != kept || save != nil else { return }
        kept = scope?.id
        guard file != nil else { return }
        save?.cancel()
        save = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    /// Now, if anything is waiting to be written.
    func write() {
        guard let save, let file else { return }
        save.cancel()
        self.save = nil
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try? encoder.encode(File(focus: kept)).write(to: file, options: .atomic)
    }
}

extension VaultStore {
    /// The vault's areas (`[areas.<id>]`).
    var areas: Areas { settings.areas }

    /// The job search's notes, which take an area of their own (section 2.2,
    /// step 3): found once for each version of the index.
    var jobNotes: JobNotes {
        if let memo = jobNotesMemo, memo.generation == indexGeneration { return memo.notes }
        let notes = JobNotes(index: index)
        jobNotesMemo = (indexGeneration, notes)
        return notes
    }

    /// Whether [path] is in the area of [focus]; every path is with none.
    func holds(_ path: String, in focus: AreaScope?) -> Bool {
        guard let focus else { return true }
        return areas.holds(path, in: focus, jobs: jobNotes)
    }

    /// The name of [focus]: its area's, or `No area`.
    func name(of focus: AreaScope) -> String { areas.name(of: focus) }

    /// The badge of an area (section 2.1): the logo of its first folder that
    /// has one, else its icon, else a dot, in its colour; nil is No area.
    func badge(of area: Area?) -> AreaBadge {
        guard let area else { return AreaBadge(logo: nil, icon: nil, color: Palette.muted) }
        return AreaBadge(logo: area.logo(in: index.files), icon: area.icon, color: Palette.named(area.color == "grey" ? "muted" : area.color))
    }
}

extension VaultStore {
    /// The badge of [meeting]'s area before its title in a list of meetings;
    /// none in a vault with no area.
    func meetingBadge(_ meeting: Meeting) -> AreaBadge? {
        areas.isEmpty ? nil : badge(of: areas.area(of: meeting))
    }
}

/// What an area's badge draws.
struct AreaBadge {
    var logo: String?
    var icon: String?
    var color: Color
}

/// An area's badge: its logo, its Lucide icon, or a dot, in its colour.
struct AreaBadgeView: View {
    var badge: AreaBadge

    var body: some View {
        Group {
            if let logo = badge.logo {
                IconicImage(icon: nil, fallback: "circle.fill", fallbackColor: badge.color, logo: logo)
            } else if let icon = badge.icon, let symbol = IconicImage.symbols[icon].flatMap(IconicImage.known) {
                Image(systemName: symbol).resizable().scaledToFit().foregroundStyle(badge.color)
                    .frame(width: IconicImage.slot - 4, height: IconicImage.slot - 4)
                    .frame(width: IconicImage.slot, height: IconicImage.slot)
            } else {
                Circle().fill(badge.color).frame(width: 8, height: 8).frame(width: IconicImage.slot, height: IconicImage.slot)
            }
        }
        .accessibilityHidden(true)
    }
}

extension WindowTabs {
    /// A new window takes the focus of the window it was opened from, [opener].
    func takeFocus(from opener: WindowTabs?) {
        guard let opener, opener !== self else { return }
        focus = opener.focus
        focusTaken = true
    }

    /// The vault's [areas] were read, or changed: a window that has taken
    /// no focus yet takes the one [kept] for the vault, and a focus on an
    /// area that is gone is cleared, with no notice.
    func follow(_ areas: Areas, kept: String?) {
        if let focus {
            self.focus = areas.kept(focus.id)
        } else if !focusTaken, !areas.isEmpty {
            focus = areas.kept(kept)
            focusTaken = true
        }
    }

    /// Sets the window's focus: the store keeps it for the next launch, and
    /// VoiceOver hears it (`Focus: HatchUp`, `Focus cleared`).
    func setFocus(_ scope: AreaScope?, store: VaultStore) {
        guard scope != focus else { return }
        focus = scope
        store.focusBook.keep(scope)
        announce(scope.map { "Focus: \(store.name(of: $0))" } ?? "Focus cleared")
    }
}

extension WindowModel {
    /// The focus of the window this tab is in.
    var focus: AreaScope? { tabs?.focus }

    /// Sets the window's focus, from a menu, a row or the palette.
    func setFocus(_ scope: AreaScope?, store: VaultStore) { tabs?.setFocus(scope, store: store) }
}

/// The focus switcher of the toolbar (section 6.1): the badge and the name
/// of the focus, or `All Areas`; its menu lists All Areas, every area with
/// its badge and its count, and No Area.
struct FocusSwitcher: View {
    var tabs: WindowTabs
    @Environment(VaultStore.self) private var store

    var body: some View {
        let focus = tabs.focus
        let counts = store.sidebar.counts.places
        Menu {
            FocusMenuItems(tabs: tabs, counts: counts)
        } label: {
            HStack(spacing: 5) {
                if let focus {
                    AreaBadgeView(badge: store.badge(of: focus.areaID.flatMap(store.areas.area)))
                    Text(store.name(of: focus)).foregroundStyle(store.badge(of: focus.areaID.flatMap(store.areas.area)).color)
                } else {
                    Image(systemName: "square.stack.3d.up")
                    Text("All Areas")
                }
            }
        }
        .help(CommandTable.mac("go.focus").help)
        .accessibilityLabel("Focus")
        .accessibilityValue(focus.map { store.name(of: $0) } ?? "All Areas")
        .onChange(of: tabs.focusMenuRequests) { _, _ in showMenu() }
    }

    /// Focus on Area… (⇧⌘A): the switcher's menu, at the toolbar.
    private func showMenu() {
        guard let window = tabs.window else { return }
        let menu = NSMenu()
        menu.addItem(FocusMenuAction.item("All Areas", checked: tabs.focus == nil) { tabs.setFocus(nil, store: store) })
        menu.addItem(.separator())
        let counts = store.sidebar.counts.places
        for area in store.areas.list {
            menu.addItem(FocusMenuAction.item("\(area.name)\(counts.area(area.id) > 0 ? "  \(counts.area(area.id))" : "")", checked: tabs.focus == .area(area.id)) {
                tabs.setFocus(.area(area.id), store: store)
            })
        }
        menu.addItem(.separator())
        menu.addItem(FocusMenuAction.item("No Area", checked: tabs.focus == AreaScope.none) { tabs.setFocus(AreaScope.none, store: store) })
        // Under the toolbar, below the switcher, which stands after Back, Forward and Home.
        guard let view = window.contentView else { return }
        let top = view.bounds.height - (window.contentLayoutRect.maxY < view.bounds.height ? view.bounds.height - window.contentLayoutRect.maxY : 0)
        menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSPoint(x: 200, y: top - 4), in: view)
    }
}

/// An `NSMenuItem` that runs a closure: Focus on Area…'s menu, made by hand.
final class FocusMenuAction: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }

    @MainActor
    static func item(_ title: String, checked: Bool, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = FocusMenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        item.state = checked ? .on : .off
        return item
    }
}

/// The items of the focus's menus: the switcher's, and Go › Focus.
struct FocusMenuItems: View {
    var tabs: WindowTabs
    var counts: PlaceCounts
    @Environment(VaultStore.self) private var store

    var body: some View {
        Toggle("All Areas", isOn: Binding { tabs.focus == nil } set: { if $0 { tabs.setFocus(nil, store: store) } })
        Divider()
        ForEach(store.areas.list) { area in
            Toggle(isOn: Binding { tabs.focus == .area(area.id) } set: { if $0 { tabs.setFocus(.area(area.id), store: store) } }) {
                Text(counts.area(area.id) > 0 ? "\(area.name)  \(counts.area(area.id))" : area.name)
            }
        }
        Divider()
        Toggle("No Area", isOn: Binding { tabs.focus == AreaScope.none } set: { if $0 { tabs.setFocus(AreaScope.none, store: store) } })
    }
}

/// The chip a narrowed page's header ends its summary with (section 6.4):
/// the badge, the name and a button that clears the focus.
struct FocusChip: View {
    var model: WindowModel
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let focus = model.focus {
            let badge = store.badge(of: focus.areaID.flatMap(store.areas.area))
            let name = store.name(of: focus)
            Button { model.setFocus(nil, store: store) } label: {
                HStack(spacing: 4) {
                    AreaBadgeView(badge: badge).scaleEffect(0.8)
                    Text(name).font(.callout.weight(.medium))
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .foregroundStyle(badge.color)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(badge.color.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Clear Focus")
            .accessibilityLabel("Focus: \(name)")
            .accessibilityHint("Clears the focus")
        }
    }
}

extension AreaScope {
    /// The area's id; nil for No area.
    var areaID: String? {
        if case .area(let id) = self { return id }
        return nil
    }
}

extension PaletteCommands {
    /// The commands made from the areas (section 6.1): Focus on <name> for
    /// each area and Focus on No Area, with no key, so a new area is in the
    /// palette without a release. Focus on Area… and Clear Focus are the table's.
    static func areas(model: WindowModel, store: VaultStore) -> [PaletteCommand] {
        guard !store.areas.isEmpty else { return [] }
        var out = store.areas.list.map { area in
            PaletteCommand(id: "focus:" + area.id, title: "Focus on \(area.name)", group: "Go", symbol: "scope", color: Palette.accent,
                           aliases: ["area", area.id]) {
                model.setFocus(.area(area.id), store: store)
            }
        }
        out.append(PaletteCommand(id: "focus:none", title: "Focus on No Area", group: "Go", symbol: "scope", color: Palette.accent, aliases: ["area"]) {
            model.setFocus(AreaScope.none, store: store)
        })
        return out
    }
}
