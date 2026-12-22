import Foundation

/// What a tracker's history adds up to. The formulas are the ones in Android's
/// `TrackerRepository.observeStats`; `stats-vectors.json` holds cases both must pass.
struct TrackerStats: Equatable, Sendable {
    struct Gap: Equatable, Sendable, Identifiable {
        /// The later of the two logs.
        let endedAt: Date
        let days: Double
        var id: Date { endedAt }
    }

    private(set) var total = 0
    /// Logs in a row that each came in time. Zero once the current gap is too long.
    private(set) var streak = 0
    /// nil until there are two logs to measure between.
    private(set) var averageDays: Int?
    /// Oldest first.
    private(set) var gaps: [Gap] = []

    /// - Parameter dates: every live log, whatever the plan lets the user see.
    init(dates: [Date], intervalDays: Int?, now: Date) {
        let dates = dates.sorted(by: >)
        total = dates.count
        guard let newest = dates.first, let oldest = dates.last else { return }
        if total >= 2 {
            let mean = newest.timeIntervalSince(oldest) / Double(total - 1) / 86_400
            averageDays = max(1, Int(mean.rounded()))
        }

        // In time means within one and a half intervals, or one and a half of the usual
        // gap for a tracker without a reminder.
        let longest = (intervalDays ?? averageDays).map { Double($0) * 1.5 * 86_400 } ?? .infinity
        if now.timeIntervalSince(newest) <= longest {
            streak = 1
            for (later, earlier) in zip(dates, dates.dropFirst()) {
                guard later.timeIntervalSince(earlier) <= longest else { break }
                streak += 1
            }
        }
        gaps = zip(dates, dates.dropFirst())
            .map { Gap(endedAt: $0, days: $0.timeIntervalSince($1) / 86_400) }
            .reversed()
    }
}

/// Counts worth a word when a tracker reaches them. The same ones as Android.
enum Milestone {
    static let counts = [3, 7, 14, 30, 100]

    static func reached(by count: Int) -> Int? {
        counts.contains(count) ? count : nil
    }
}
