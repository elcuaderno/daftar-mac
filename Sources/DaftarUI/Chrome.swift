import SwiftUI

/// The few sizes every sheet and panel shares, so two of them opened one
/// after the other look like one app. A corner is always `.continuous`.
enum Metrics {
    /// Chips, inline fields, a row in a picker.
    static let radiusSmall: CGFloat = 6
    /// Rows, inset panels, cards in columns.
    static let radius: CGFloat = 10
    /// Cards and glass panels.
    static let radiusLarge: CGFloat = 14
    /// The room between a sheet's edge and what it holds.
    static let sheetPadding: CGFloat = 20
    /// The room around a work page's column, and between its parts.
    static let pagePadding: CGFloat = 32
    static let pageSpacing: CGFloat = 24
    /// A pinned header's room above it, under the toolbar, and between it
    /// and the page (`pinnedPageHeader`): twice the gap is `pageSpacing`.
    static let pinnedTop: CGFloat = 20
    static let pinnedGap: CGFloat = 12
    /// The measure of a work page's column: Today, Upcoming, Ready, the Inbox.
    static let pageWidth: CGFloat = 760
}

/// A symbol in white on a rounded square of colour: what stands at the head
/// of a sheet and of a page. One shape for every size: the corner is 0.26
/// of the side and the symbol 0.48, with no shadow.
struct IconTile: View {
    enum Size: CGFloat, CaseIterable {
        case small = 26, regular = 30, large = 42

        var corner: CGFloat { (rawValue * 0.26).rounded() }
        var symbol: CGFloat { (rawValue * 0.48).rounded() }
    }

    var symbol: String
    /// One colour, or the stops of a gradient from the top left corner.
    var colors: [Color]
    var size = Size.regular
    /// The symbol pulses while work is under way; never with Reduce Motion.
    var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size.symbol, weight: .semibold))
            .foregroundStyle(.white)
            .symbolEffect(.pulse, isActive: pulsing && !reduceMotion && !Motion.reduced)
            .frame(width: size.rawValue, height: size.rawValue)
            .background(
                LinearGradient(colors: colors.count == 1 ? colors + colors : colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: size.corner, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The head of a sheet: a tile, what the sheet is, and one grey line of
/// what it is about, with the sheet's own controls after them.
struct SheetHeader<Tile: View, Trailing: View>: View {
    var title: String
    var subtitle: String
    /// The lines the subtitle may take; one, cut in the middle, unless it is a sentence.
    var subtitleLines = 1
    @ViewBuilder var tile: Tile
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(subtitleLines).truncationMode(subtitleLines == 1 ? .middle : .tail)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

extension SheetHeader where Tile == IconTile {
    /// A header with the tile every sheet has, 42 points.
    init(
        symbol: String, colors: [Color], title: String, subtitle: String, subtitleLines: Int = 1, pulsing: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(title: title, subtitle: subtitle, subtitleLines: subtitleLines) {
            IconTile(symbol: symbol, colors: colors, size: .large, pulsing: pulsing)
        } trailing: {
            trailing()
        }
    }
}

extension SheetHeader where Tile == IconTile, Trailing == EmptyView {
    init(symbol: String, colors: [Color], title: String, subtitle: String, subtitleLines: Int = 1, pulsing: Bool = false) {
        self.init(symbol: symbol, colors: colors, title: title, subtitle: subtitle, subtitleLines: subtitleLines, pulsing: pulsing) { EmptyView() }
    }
}

extension View {
    /// The grey panel a sheet sets a list, a preview or a diff in.
    func insetPanel() -> some View {
        background(.quaternary.opacity(0.4), in: .rect(cornerRadius: Metrics.radius, style: .continuous))
    }
}
