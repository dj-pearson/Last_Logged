import AppIntents
import SwiftData

/// "Log Oil Change in Last Logged", for Siri, Spotlight and Shortcuts.
struct LogTrackerIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a Tracker"
    static let description = IntentDescription("Records that you've just done something you track.")

    @Parameter(title: "Tracker", requestValueDialog: "What did you do?")
    var tracker: TrackerEntity

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$tracker)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // iOS launches the app for this, so its own database is open.
        guard let context = SupabaseService.shared.mainContext else { throw LogIntentError.unavailable }
        guard try await Self.log(tracker.id, in: context, reminders: .shared) else { throw LogIntentError.gone }
        return .result(dialog: "Logged \(tracker.name).")
    }

    /// The same routine as Log Now on a reminder.
    @MainActor
    static func log(_ id: UUID, in context: ModelContext, reminders: NotificationService) async throws -> Bool {
        guard try TrackerStore.tracker(id: id, in: context) != nil else { return false }
        return await reminders.logFromReminder(trackerId: id, in: context)
    }
}

enum LogIntentError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable, gone

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unavailable: return "Open Last Logged once, then try again."
        case .gone: return "That tracker isn't in Last Logged any more."
        }
    }
}

struct LastLoggedShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogTrackerIntent(),
            phrases: [
                "Log \(\.$tracker) in \(.applicationName)",
                "Log \(\.$tracker) with \(.applicationName)",
                "I did \(\.$tracker) in \(.applicationName)",
                "Log something in \(.applicationName)",
            ],
            shortTitle: "Log a Tracker",
            systemImageName: "checkmark.circle"
        )
    }
}
