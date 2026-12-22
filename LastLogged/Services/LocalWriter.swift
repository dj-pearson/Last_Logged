import Foundation
import SwiftData

/// Saves a change made by a screen, or takes it back whole.
@MainActor
struct LocalWriter {
    let context: ModelContext
    /// Reloads the screens, reminders and widgets, and schedules a sync.
    var didChange: () -> Void = { SupabaseService.shared.localDataChanged() }

    /// Throws what `change` threw, or the save's error. Either way the screens go back
    /// to what is stored. `label` names the write in error reports.
    @discardableResult
    func write<Result>(_ label: String, _ change: (ModelContext) throws -> Result) throws -> Result {
        do {
            let result = try change(context)
            try context.save()
            didChange()
            return result
        } catch {
            context.rollback()
            NotificationCenter.default.post(name: .localDataDidChange, object: nil)
            // Something the user can fix is not a fault worth a report.
            if !(error is TrackerLimitReached), !(error is TrackerStore.CategoryProblem) {
                AnalyticsService.shared.trackError(label, error: error)
            }
            throw error
        }
    }

    /// For showing: our own explanation, or that nothing was saved.
    static func message(for error: any Error) -> String {
        (error as? TrackerStore.CategoryProblem)?.localizedDescription ?? String(localized: "error.saveFailed")
    }
}
