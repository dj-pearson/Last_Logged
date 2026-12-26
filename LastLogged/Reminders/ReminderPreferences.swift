import Foundation

struct ReminderTime: Equatable, Sendable {
    var hour = 9
    var minute = 0
}

/// Reminder settings, in the app group so the widget plans the same reminders as the
/// app after it logs something.
///
/// Muting and snoozing are about this phone, so they aren't synced.
struct ReminderPreferences {
    private enum Key {
        static let isEnabled = "remindersEnabled"
        static let hour = "defaultReminderHour"
        static let minute = "defaultReminderMinute"
        static let muted = "mutedReminders"
        static let snoozed = "snoozedReminders"
        static let wasOffered = "remindersOffered"
        static let sentProfile = "reminderProfileSent"
    }

    let defaults: UserDefaults

    static var shared: ReminderPreferences {
        ReminderPreferences(defaults: UserDefaults(suiteName: LocalStore.appGroup) ?? .standard)
    }

    var isEnabled: Bool {
        get { defaults.object(forKey: Key.isEnabled) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.isEnabled) }
    }

    /// Unset means 9 AM. A stored hour of 0 is midnight.
    var time: ReminderTime {
        get {
            var time = ReminderTime()
            if let hour = defaults.object(forKey: Key.hour) as? Int, (0..<24).contains(hour) { time.hour = hour }
            if let minute = defaults.object(forKey: Key.minute) as? Int, (0..<60).contains(minute) {
                time.minute = minute
            }
            return time
        }
        nonmutating set {
            defaults.set(newValue.hour, forKey: Key.hour)
            defaults.set(newValue.minute, forKey: Key.minute)
        }
    }

    var mutedIds: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Key.muted) ?? []).compactMap(UUID.init)) }
        nonmutating set { defaults.set(newValue.map(\.uuidString).sorted(), forKey: Key.muted) }
    }

    var snoozes: [UUID: Date] {
        get {
            let stored = defaults.dictionary(forKey: Key.snoozed) as? [String: Double] ?? [:]
            return Dictionary(uniqueKeysWithValues: stored.compactMap { id, time in
                UUID(uuidString: id).map { ($0, Date(timeIntervalSince1970: time)) }
            })
        }
        nonmutating set {
            defaults.set(
                Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.uuidString, $0.value.timeIntervalSince1970) }),
                forKey: Key.snoozed
            )
        }
    }

    /// The user has seen our own explanation and answered it.
    var wasOffered: Bool {
        get { defaults.bool(forKey: Key.wasOffered) }
        nonmutating set { defaults.set(newValue, forKey: Key.wasOffered) }
    }

    /// What the server was last told, so it's only told about changes.
    var sentProfile: String? {
        get { defaults.string(forKey: Key.sentProfile) }
        nonmutating set { defaults.set(newValue, forKey: Key.sentProfile) }
    }

    /// Run when an account's data leaves this phone. The time of day is the phone
    /// owner's choice and stays.
    func forgetTrackers() {
        for key in [Key.muted, Key.snoozed, Key.sentProfile] { defaults.removeObject(forKey: key) }
    }

    /// Keeps a tracker muted or snoozed when sync gives it a new id.
    func moveTracker(_ old: UUID, to new: UUID) {
        var muted = mutedIds
        if muted.remove(old) != nil {
            muted.insert(new)
            mutedIds = muted
        }
        var snoozes = snoozes
        if let until = snoozes.removeValue(forKey: old) {
            snoozes[new] = until
            self.snoozes = snoozes
        }
    }

    /// Earlier versions kept the settings where only the app could read them.
    func importSettings(from old: UserDefaults) {
        for key in [Key.isEnabled, Key.hour, Key.minute] {
            guard let value = old.object(forKey: key) else { continue }
            if defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
            old.removeObject(forKey: key)
        }
    }

    /// The part of the settings the server's daily summary needs.
    func profile(timeZone: TimeZone = .current) -> ReminderProfile {
        ReminderProfile(isEnabled: isEnabled, hour: time.hour, timeZone: ReminderProfile.ianaName(timeZone))
    }
}

/// Columns of `public.users` that steer the server's daily summary.
struct ReminderProfile: Encodable, Equatable, Sendable {
    let isEnabled: Bool
    let hour: Int
    /// IANA name. nil leaves the column as it is.
    let timeZone: String?

    /// A phone set to a bare offset calls its zone something like `GMT-0600`, which the
    /// server can't use and which says nothing about daylight saving.
    static func ianaName(_ timeZone: TimeZone) -> String? {
        let name = timeZone.identifier
        return name.hasPrefix("GMT") && name != "GMT" ? nil : name
    }

    enum CodingKeys: String, CodingKey {
        case isEnabled = "reminders_enabled"
        case hour = "reminder_hour"
        case timeZone = "timezone"
    }
}
