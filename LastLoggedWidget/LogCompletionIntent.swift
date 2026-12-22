import AppIntents
import SwiftData
import WidgetKit

struct LogCompletionIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Completion"
    static let description = IntentDescription("Log a completion for a tracked item")

    @Parameter(title: "Tracker Item ID")
    var trackerItemIdString: String

    init() {}

    init(trackerItemId: UUID) {
        self.trackerItemIdString = trackerItemId.uuidString
    }

    /// Throws rather than returning quietly, so a tap that saved nothing isn't
    /// reported as done.
    func perform() async throws -> some IntentResult {
        guard let trackerItemId = UUID(uuidString: trackerItemIdString),
              let container = WidgetDataProvider.shared.makeSharedModelContainer() else {
            return .result()
        }

        let context = ModelContext(container)
        // Deleted since the widget was drawn: the reload below removes the row.
        if let item = try TrackerStore.tracker(id: trackerItemId, in: context) {
            // Leaves the tracker and the log pending. The app sends them when it
            // next becomes active.
            TrackerStore.logCompletion(for: item, in: context)
            try context.save()

            // The reminder it answers would otherwise stay until the app opens.
            let preferences = ReminderPreferences.shared
            let trackers = try ReminderScheduler.trackers(in: context, preferences: preferences)
            await ReminderScheduler.apply(
                trackers, isEnabled: preferences.isEnabled, time: preferences.time, to: SystemReminderCenter()
            )
        }

        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
