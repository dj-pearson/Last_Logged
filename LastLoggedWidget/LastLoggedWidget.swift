import AppIntents
import SwiftUI
import WidgetKit

struct LastLoggedWidgetEntry: TimelineEntry {
    enum Content {
        case items([OverdueItem])
        case empty
        /// A category or tracker was chosen in the settings but not picked yet, or it's gone.
        case needsChoice
        /// Every size but the small one belongs to Premium.
        case premiumOnly
        /// No database yet, or one the app hasn't moved to this version. Only the app migrates it.
        case needsApp
        /// The database is there but couldn't be read.
        case unavailable
    }

    let date: Date
    let content: Content
    /// A gallery preview of a Premium-only size, shown to someone without Premium.
    var showsPremiumBadge = false
}

struct LastLoggedWidgetProvider: AppIntentTimelineProvider {
    static let maxItems = 7

    func placeholder(in context: Context) -> LastLoggedWidgetEntry {
        LastLoggedWidgetEntry(date: Date(), content: .items(OverdueItem.sampleItems))
    }

    func snapshot(for configuration: WidgetSettingsIntent, in context: Context) async -> LastLoggedWidgetEntry {
        guard context.isPreview else { return entry(for: configuration, family: context.family, at: Date()) }
        var preview = placeholder(in: context)
        preview.showsPremiumBadge = Self.needsPremium(context.family) && !WidgetDataProvider.shared.isPremium
        return preview
    }

    static func needsPremium(_ family: WidgetFamily) -> Bool { family != .systemSmall }

    func timeline(
        for configuration: WidgetSettingsIntent, in context: Context
    ) async -> Timeline<LastLoggedWidgetEntry> {
        let now = Date()
        var dates = [now, now.addingTimeInterval(30 * 60)]
        // "Due tomorrow" turns into "Due today" at midnight, whenever iOS next asks.
        if let midnight = Calendar.current.date(
            byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)
        ) { dates.append(midnight) }
        let entries = dates.sorted().map { entry(for: configuration, family: context.family, at: $0) }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(60 * 60)))
    }

    private func entry(for configuration: WidgetSettingsIntent, family: WidgetFamily, at date: Date) -> LastLoggedWidgetEntry {
        guard !Self.needsPremium(family) || WidgetDataProvider.shared.isPremium else {
            return LastLoggedWidgetEntry(date: date, content: .premiumOnly)
        }
        guard let scope = configuration.scope else { return LastLoggedWidgetEntry(date: date, content: .needsChoice) }
        let items: [OverdueItem]
        do {
            items = try WidgetDataProvider.shared.getTopOverdueItems(count: Self.maxItems, scope: scope, now: date)
        } catch LocalStore.OpenError.needsApp {
            return LastLoggedWidgetEntry(date: date, content: .needsApp)
        } catch {
            return LastLoggedWidgetEntry(date: date, content: .unavailable)
        }
        guard items.isEmpty else { return LastLoggedWidgetEntry(date: date, content: .items(items)) }
        return LastLoggedWidgetEntry(date: date, content: scope == .all ? .empty : .needsChoice)
    }
}

struct LastLoggedWidget: Widget {
    let kind: String = "LastLoggedWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind, intent: WidgetSettingsIntent.self, provider: LastLoggedWidgetProvider()
        ) { entry in
            LastLoggedWidgetEntryView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Last Logged")
        .description("See what's due next, and log it with a tap. Medium, large and Lock Screen sizes need Premium.")
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}

// MARK: - Entry

struct LastLoggedWidgetEntryView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    let entry: LastLoggedWidgetEntry
    /// Only for tests: the environment's value can't be set from outside a widget.
    var testFamily: WidgetFamily?

    private var family: WidgetFamily { testFamily ?? environmentFamily }

    var body: some View {
        // The frame doesn't grow with the text, so past these sizes words only get cut off.
        let isOnHomeScreen = [.systemSmall, .systemMedium, .systemLarge].contains(family)
        badged.dynamicTypeSize(...(isOnHomeScreen ? DynamicTypeSize.accessibility1 : .xLarge))
    }

    /// In the gallery a free user sees the sample, marked as Premium, before adding it.
    @ViewBuilder
    private var badged: some View {
        if entry.showsPremiumBadge {
            switch family {
            case .systemMedium, .systemLarge:
                VStack(alignment: .leading, spacing: 4) {
                    PremiumBadge()
                    layout
                }
            default:
                // Lock Screen sizes have no room for the sample and a badge.
                message("Premium", "Lock Screen widgets come with Premium.", icon: "lock")
            }
        } else {
            layout
        }
    }

    @ViewBuilder
    private var layout: some View {
        switch entry.content {
        case .items(let items): content(items)
        case .needsApp:
            message("Open Last Logged", "Your trackers show here once the app has opened.", icon: "arrow.up.forward.app")
        case .unavailable:
            message("Can't show trackers", "Open Last Logged, then check back.", icon: "exclamationmark.triangle")
        case .empty:
            message("Nothing tracked yet", "Open Last Logged to add something.", icon: "plus.circle")
        case .needsChoice:
            message("Nothing to show", "Hold the widget and tap Edit Widget to choose.", icon: "slider.horizontal.3")
        case .premiumOnly:
            message("Premium widget", "Tap to see what Premium includes.", icon: "lock")
                .widgetURL(DeepLinkRouter.premiumURL)
        }
    }

    @ViewBuilder
    private func content(_ items: [OverdueItem]) -> some View {
        switch family {
        case .systemSmall:
            SmallWidgetView(item: items[0], date: entry.date)
                .widgetURL(DeepLinkRouter.trackerURL(items[0].id))
        case .systemLarge:
            WidgetListView(items: items, date: entry.date, counts: [7, 6, 5, 4, 3, 2, 1])
        case .accessoryCircular:
            CircularWidgetView(item: items[0], date: entry.date)
                .widgetURL(DeepLinkRouter.trackerURL(items[0].id))
        case .accessoryRectangular:
            RectangularWidgetView(item: items[0], date: entry.date)
                .widgetURL(DeepLinkRouter.trackerURL(items[0].id))
        case .accessoryInline:
            Label("\(items[0].name): \(items[0].statusText(at: entry.date))", systemImage: SymbolName.drawable(items[0].iconName))
                .privacySensitive()
                .widgetURL(DeepLinkRouter.trackerURL(items[0].id))
        default:
            WidgetListView(items: items, date: entry.date, counts: [3, 2, 1])
        }
    }

    private func block(_ title: LocalizedStringKey, _ text: LocalizedStringKey, icon: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(Palette.brand.color)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Text(title).font(.headline)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func message(_ title: LocalizedStringKey, _ text: LocalizedStringKey, icon: String) -> some View {
        switch family {
        case .accessoryInline:
            Label(title, systemImage: icon)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: icon).font(.title2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label(title, systemImage: icon).font(.headline)
                Text(text).font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            // The largest text that still fits whole; the icon goes first.
            ViewThatFits(in: .vertical) {
                block(title, text, icon: icon)
                block(title, text, icon: nil)
                block(title, text, icon: nil).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                block(title, text, icon: nil).dynamicTypeSize(...DynamicTypeSize.large)
            }
        }
    }
}

// MARK: - Home screen

struct SmallWidgetView: View {
    let item: OverdueItem
    let date: Date

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(showsElapsed: item.lastCompletedAt != nil)
            content(showsElapsed: false)
            content(showsElapsed: false, spacing: 0)
            // The status matters more than the end of a long name.
            content(showsElapsed: false, spacing: 0, nameLines: 1)
        }
    }

    private func content(showsElapsed: Bool, spacing: CGFloat = 4, nameLines: Int = 2) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack {
                Image(systemName: SymbolName.drawable(item.iconName))
                    .font(.title3)
                    .foregroundStyle(Palette.brand.color)
                    .accessibilityHidden(true)
                Spacer()
                LogButton(item: item)
            }
            Spacer(minLength: 0)
            Text(item.name)
                .font(.headline)
                .lineLimit(nameLines)
                .minimumScaleFactor(0.8)
                .privacySensitive()
            WidgetStatus(item: item, date: date, lines: 2).minimumScaleFactor(0.8)
            if showsElapsed {
                Text(ElapsedText.string(since: item.lastCompletedAt, now: date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// As many whole rows as fit at the user's text size.
struct WidgetListView: View {
    let items: [OverdueItem]
    let date: Date
    let counts: [Int]

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(counts.filter { $0 <= items.count }, id: \.self) { count in
                rows(count)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func rows(_ count: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.prefix(count).enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider() }
                WidgetRowView(item: item, date: date)
            }
        }
    }
}

struct WidgetRowView: View {
    let item: OverdueItem
    let date: Date
    // Icons differ in width; the names beside them line up at every text size.
    @ScaledMetric private var iconWidth = 26

    var body: some View {
        HStack(spacing: 10) {
            Link(destination: DeepLinkRouter.trackerURL(item.id)) {
                HStack(spacing: 10) {
                    Image(systemName: SymbolName.drawable(item.iconName))
                        .foregroundStyle(Palette.brand.color)
                        .frame(minWidth: iconWidth)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .privacySensitive()
                        WidgetStatus(item: item, date: date)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            LogButton(item: item)
        }
        .padding(.vertical, 0.5)
    }
}

struct WidgetStatus: View {
    let item: OverdueItem
    let date: Date
    var lines = 1

    var body: some View {
        Label {
            Text(item.statusText(at: date))
        } icon: {
            Image(systemName: item.due(at: date).icon)
        }
        .labelStyle(.titleAndIcon)
        .font(.caption)
        .foregroundStyle(item.urgencyLevel(at: date).color)
        .lineLimit(lines)
    }
}

struct LogButton: View {
    let item: OverdueItem

    var body: some View {
        Button(intent: LogCompletionIntent(trackerItemId: item.id)) {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .foregroundStyle(Palette.brand.color)
                // The smallest target Apple's guidelines allow.
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Log \(item.name)")
    }
}

struct PremiumBadge: View {
    var body: some View {
        Label("Premium", systemImage: "lock.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Palette.brand.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Palette.brand.color.opacity(0.15), in: Capsule())
            .accessibilityLabel("Needs Premium")
    }
}

// MARK: - Lock screen

struct CircularWidgetView: View {
    let item: OverdueItem
    let date: Date

    var body: some View {
        Group {
            if let interval = item.reminderIntervalDays, interval > 0 {
                Gauge(value: item.lastCompletedAt == nil ? 1 : min(max(item.score(at: date), 0), 1)) {
                    Image(systemName: SymbolName.drawable(item.iconName))
                } currentValueLabel: {
                    Image(systemName: SymbolName.drawable(item.iconName))
                }
                .gaugeStyle(.accessoryCircularCapacity)
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: SymbolName.drawable(item.iconName)).font(.title2)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.name))
        .accessibilityValue(Text(item.statusText(at: date)))
        .privacySensitive()
    }
}

struct RectangularWidgetView: View {
    let item: OverdueItem
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(item.name, systemImage: SymbolName.drawable(item.iconName))
                .font(.headline)
                .lineLimit(1)
                .privacySensitive()
            Text(item.statusText(at: date))
            if item.reminderIntervalDays != nil {
                Text(ElapsedText.string(since: item.lastCompletedAt, now: date))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private extension OverdueItem {
    /// Without a reminder there is no due date, so say when it was last done.
    func statusText(at date: Date) -> String {
        reminderIntervalDays == nil ? ElapsedText.string(since: lastCompletedAt, now: date) : due(at: date).text
    }

    func score(at date: Date) -> Double {
        DueStatus.score(lastCompletedAt: lastCompletedAt, intervalDays: reminderIntervalDays, now: date)
    }
}

// MARK: - Gallery

extension OverdueItem {
    static let sampleItems: [OverdueItem] = [
        sample(String(localized: "HVAC Filter"), "wind", daysAgo: 95, every: 90),
        sample(String(localized: "Oil Change"), "car.fill", daysAgo: 80, every: 90),
        sample(String(localized: "Call Parents"), "phone.fill", daysAgo: 10, every: 14),
        sample(String(localized: "Dental Cleaning"), "heart.fill", daysAgo: 60, every: 180),
        sample(String(localized: "Flea/Tick Treatment"), "pawprint.fill", daysAgo: 5, every: 30),
    ]

    private static func sample(_ name: String, _ icon: String, daysAgo: Int, every days: Int) -> OverdueItem {
        OverdueItem(
            id: UUID(), name: name, iconName: icon, categoryName: "", categoryColorHex: Palette.defaultCategory,
            lastCompletedAt: Date().addingTimeInterval(-Double(daysAgo) * 86_400), reminderIntervalDays: days,
            overdueScore: Double(daysAgo) / Double(days)
        )
    }
}
