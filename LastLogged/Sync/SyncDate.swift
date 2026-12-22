import Foundation

/// Timestamps as they travel to and from Postgres.
///
/// Rows are encoded with these strings rather than a `JSONEncoder` date strategy
/// so that a value survives a round trip unchanged: conflicts are decided by
/// comparing the stored edit time with the local one.
enum SyncDate {
    /// Rounds to milliseconds, the precision sent to the server.
    static func truncated(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    static func string(from date: Date) -> String {
        let millis = Int64((date.timeIntervalSince1970 * 1000).rounded())
        var seconds = millis / 1000
        var fraction = millis % 1000
        if fraction < 0 {
            fraction += 1000
            seconds -= 1
        }
        let base = Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(.iso8601)
        let padded = String(fraction)
        let zeros = String(repeating: "0", count: 3 - padded.count)
        return base.replacingOccurrences(of: "Z", with: ".\(zeros)\(padded)Z")
    }

    /// Accepts what PostgREST returns: optional fraction of any length, and
    /// either `Z` or a numeric offset.
    static func date(from string: String) -> Date? {
        var text = string.replacingOccurrences(of: " ", with: "T")
        var fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let digits = text[text.index(after: dot)...].prefix { $0.isNumber }
            guard !digits.isEmpty, let value = Double("0.\(digits)") else { return nil }
            fraction = value
            text.removeSubrange(dot..<digits.endIndex)
        }
        guard let base = try? Date(text, strategy: .iso8601) else { return nil }
        return base.addingTimeInterval(fraction)
    }
}

/// Produces the edit time stamped on a row when the user changes it.
enum EditClock {
    /// Never returns a time at or before the row's previous edit. A device whose
    /// clock runs behind would otherwise lose its own newest edit to the older
    /// one it is replacing.
    static func next(after previous: Date?, now: Date = Date()) -> Date {
        let current = SyncDate.truncated(now)
        guard let previous, previous >= current else { return current }
        return SyncDate.truncated(previous.addingTimeInterval(0.001))
    }
}
