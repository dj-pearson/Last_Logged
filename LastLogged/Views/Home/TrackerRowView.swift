import SwiftUI

struct TrackerRowView: View {
    let item: TrackerItem
    let category: TrackerCategory?
    let now: Date
    /// Off where the heading above already names the category.
    var showsCategory = false
    let onLog: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Selected on iPad, where the row turns teal and no other color can be read on it.
    @Environment(\.backgroundProminence) private var prominence

    private var due: DueStatus {
        DueStatus(lastCompletedAt: item.lastCompletedAt, intervalDays: item.reminderIntervalDays, now: now)
    }

    private var elapsed: String { ElapsedText.string(since: item.lastCompletedAt, now: now) }

    private var isOnTeal: Bool { prominence == .increased }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // Side by side, the name would be down to a letter or two per line.
                VStack(alignment: .leading, spacing: 10) {
                    text
                    Button("Log", systemImage: "checkmark.circle", action: onLog)
                        .buttonStyle(.bordered)
                }
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 12) {
                    IconTile(iconName: item.iconName, colorHex: category?.colorHex)
                    text
                    Spacer(minLength: 0)
                    logButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue(spokenStatus)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.name)
                .font(.body.weight(.medium))
                .foregroundStyle(isOnTeal ? Color(.systemBackground) : .primary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { details }
                VStack(alignment: .leading, spacing: 2) { details }
            }
            .font(.subheadline)
        }
    }

    @ViewBuilder
    private var details: some View {
        // Without a reminder there is nothing to be due.
        if due.level != .neutral { StatusLabel(due: due, tint: isOnTeal ? Color(.systemBackground) : nil) }
        if item.lastCompletedAt != nil || due.level == .neutral {
            Text(elapsed).foregroundStyle(isOnTeal ? Color(.systemBackground) : Color(.secondaryLabel))
        }
    }

    private var logButton: some View {
        Button(action: onLog) {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .foregroundStyle(isOnTeal ? Color(.systemBackground) : .accentColor)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var spokenStatus: String {
        var parts: [String] = []
        if due.level != .neutral { parts.append(due.text) }
        parts.append(item.lastCompletedAt == nil ? elapsed : String(localized: "Last logged \(elapsed)"))
        if showsCategory, let category { parts.append(category.name) }
        return parts.joined(separator: ", ")
    }
}
