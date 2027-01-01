import DaftarCore
import SwiftUI

/// What was read from a task typed as one line, a chip for each part. A
/// click on a chip keeps its words as text (`quick-add.md` in daftar-linux's
/// `docs/specs/`, section 1).
struct QuickAddChips: View {
    var pieces: [QuickAdd.Piece]
    var areas: [QuickAdd.Target]
    var keep: (QuickAdd.Piece) -> Void

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(pieces, id: \.self) { piece in
                let label = Self.label(piece, areas: areas, today: .today())
                if piece.hasWords {
                    Button { keep(piece) } label: {
                        HStack(spacing: 5) {
                            Text(label)
                            Image(systemName: "xmark").font(.caption2.weight(.bold)).opacity(0.7)
                        }
                        .modifier(Chip(color: Self.color(piece.kind)))
                    }
                    .buttonStyle(.plain)
                    .help("Keep these words as text")
                    .accessibilityLabel(label)
                    .accessibilityHint("Keeps these words as text")
                } else {
                    Text(label).modifier(Chip(color: Self.color(piece.kind)))
                        .help("The first day of the repeat rule")
                }
            }
        }
    }

    private struct Chip: ViewModifier {
        var color: Color

        func body(content: Content) -> some View {
            content.font(.callout).lineLimit(1).foregroundStyle(color)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(color.opacity(0.12), in: Capsule())
        }
    }

    /// "Scheduled tomorrow", "Due 20 Dec", "High priority", "Repeats every week", "@HatchUp".
    static func label(_ piece: QuickAdd.Piece, areas: [QuickAdd.Target], today: Day) -> String {
        func day() -> String { Day(piece.value).map { RelativeDay.label($0, today: today) } ?? piece.value }
        switch piece.kind {
        case .scheduled: return "Scheduled \(day())"
        case .due: return "Due \(day())"
        case .priority:
            let names = ["Highest", "High", "Medium", "Low", "Lowest"]
            return QuickAdd.priorities.firstIndex(of: piece.value).map { "\(names[$0]) priority" } ?? piece.value
        case .recurring: return "Repeats \(piece.value)"
        case .area: return "@\(areas.first { $0.id == piece.value }?.name ?? piece.value)"
        }
    }

    static func color(_ kind: QuickAdd.Kind) -> Color {
        switch kind {
        case .scheduled: Palette.blue
        case .due: Palette.accent
        case .priority: Palette.red
        case .recurring: Palette.pink
        case .area: Palette.purple
        }
    }
}

extension VaultStore {
    /// The areas an `@word` of a new task can name, each with the note its
    /// tasks go in. The shopping list has a page of its own to add to.
    var quickAddAreas: [QuickAdd.Target] {
        areas.isEmpty ? [] : QuickAdd.targets(areas.list, files: index.files, except: settings.shoppingNote)
    }
}
