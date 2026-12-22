import SwiftUI

/// When a tracker is due, in words, with an icon and a color that say the same.
struct StatusLabel: View {
    let due: DueStatus
    /// Takes the color of the text around it, for a row that is itself colored.
    var isPlain = false

    var body: some View {
        // Not a Label: that lines the icon up with the first line only at some sizes,
        // and drops the text in tight toolbars.
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: due.icon)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(due.text)
        }
        .foregroundStyle(isPlain ? AnyShapeStyle(.foreground) : AnyShapeStyle(due.level.color))
    }
}

/// A tracker's symbol on a wash of its category's color.
struct IconTile: View {
    let iconName: String
    let colorHex: String?

    var body: some View {
        // Decoration: at the largest sizes the words need the room more.
        Tile(iconName: iconName, colorHex: colorHex).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct Tile: View {
    let iconName: String
    let colorHex: String?
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 38

    var body: some View {
        let tile = Palette.tile(hex: colorHex)
        Image(systemName: SymbolName.drawable(iconName))
            .font(.body.weight(.medium))
            .foregroundStyle(tile.symbol.color)
            .frame(width: size, height: size)
            .background(tile.fill.color, in: RoundedRectangle(cornerRadius: size * 0.26))
            .accessibilityHidden(true)
    }
}

/// A category's name above its trackers.
struct CategoryHeader: View {
    let category: TrackerCategory?

    var body: some View {
        Label(category?.name ?? String(localized: "Uncategorized"), systemImage: category.map { SymbolName.drawable($0.iconName) } ?? "tray")
            .font(.headline)
            .foregroundStyle(Palette.heading(hex: category?.colorHex).color)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview {
    List {
        ForEach([0, 60, 80, 95, 120], id: \.self) { days in
            HStack {
                IconTile(iconName: "car.fill", colorHex: "#F39C12")
                StatusLabel(due: DueStatus(
                    lastCompletedAt: Date().addingTimeInterval(-Double(days) * 86_400), intervalDays: 90
                ))
            }
        }
    }
}
