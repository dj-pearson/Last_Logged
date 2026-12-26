import ActivityKit
import SwiftUI
import WidgetKit

/// "Just logged" on the lock screen and in the Dynamic Island.
struct LastLoggedLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LastLoggedActivityAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: SymbolName.drawable(context.attributes.iconName))
                    .font(.title2)
                    .foregroundStyle(Palette.brand.color)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    name(context)
                    ago(context)
                }
                Spacer()
                check.font(.title)
            }
            .padding(16)
            .widgetURL(DeepLinkRouter.trackerURL(context.attributes.trackerId))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: SymbolName.drawable(context.attributes.iconName))
                        .font(.title2)
                        .foregroundStyle(Palette.brand.color)
                        .padding(.leading, 4)
                        .accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    check.font(.title2).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        name(context)
                        ago(context)
                    }
                }
            } compactLeading: {
                check
            } compactTrailing: {
                Image(systemName: SymbolName.drawable(context.attributes.iconName))
                    .accessibilityLabel(Text(context.attributes.trackerName))
            } minimal: {
                check
            }
            .widgetURL(DeepLinkRouter.trackerURL(context.attributes.trackerId))
        }
    }

    private var check: some View {
        Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(Palette.brand.color)
            .accessibilityLabel("Logged")
    }

    private func name(_ context: ActivityViewContext<LastLoggedActivityAttributes>) -> some View {
        Text(context.attributes.trackerName)
            .font(.headline)
            .lineLimit(1)
            .privacySensitive()
    }

    /// A fixed time. A relative one ticks every second on the Lock Screen.
    private func ago(_ context: ActivityViewContext<LastLoggedActivityAttributes>) -> some View {
        Text("Logged at \(context.state.loggedAt, format: .dateTime.hour().minute())")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}
