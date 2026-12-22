import Foundation

/// A table row as it appears on the wire.
///
/// `encode(to:)` is written by hand in every row for one reason: synthesized
/// Codable drops nil optionals, and PostgREST leaves a column alone when an
/// upsert omits it, so a cleared reminder would never be cleared on the server.
protocol SyncRow: Codable, Sendable, Equatable {
    static var table: SyncTable { get }

    var id: UUID { get }
    var userId: UUID { get }
    /// When the user made the edit. Decides conflicts.
    var clientUpdatedAt: Date { get }
    /// Server clock. The pull cursor; decoded only, never sent.
    var updatedAt: ServerTimestamp? { get }
    var deletedAt: Date? { get }
}

enum SyncTable: String, CaseIterable, Sendable {
    case categories = "tracker_categories"
    case trackers = "tracker_items"
    case logs = "completion_logs"
}

/// Keeps the server's own text next to the parsed date. Postgres stores
/// microseconds; paging on a value rounded to milliseconds could skip a row.
struct ServerTimestamp: Codable, Sendable, Equatable {
    let text: String
    let date: Date

    init?(_ text: String) {
        guard let date = SyncDate.date(from: text) else { return nil }
        // "+" would need escaping inside a query string.
        self.text = text.replacingOccurrences(of: "+00:00", with: "Z")
        self.date = date
    }

    init(date: Date) {
        text = SyncDate.string(from: date)
        self.date = date
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = ServerTimestamp(raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad timestamp \(raw)")
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

// MARK: - Categories

struct CategoryRow: SyncRow {
    static let table = SyncTable.categories

    let id: UUID
    let userId: UUID
    var name: String
    var iconName: String
    var colorHex: String
    var sortOrder: Int
    var isDefault: Bool
    var clientUpdatedAt: Date
    var updatedAt: ServerTimestamp?
    var deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case name
        case iconName = "icon_name"
        case colorHex = "color_hex"
        case sortOrder = "sort_order"
        case isDefault = "is_default"
        case clientUpdatedAt = "client_updated_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userId, forKey: .userId)
        try container.encode(name, forKey: .name)
        try container.encode(iconName, forKey: .iconName)
        try container.encode(colorHex, forKey: .colorHex)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encode(isDefault, forKey: .isDefault)
        try container.encodeTimestamp(clientUpdatedAt, forKey: .clientUpdatedAt)
        try container.encodeTimestamp(deletedAt, forKey: .deletedAt)
    }
}

extension CategoryRow {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        userId = try container.decode(UUID.self, forKey: .userId)
        name = try container.decode(String.self, forKey: .name)
        iconName = try container.decode(String.self, forKey: .iconName)
        colorHex = try container.decode(String.self, forKey: .colorHex)
        sortOrder = try container.decode(Int.self, forKey: .sortOrder)
        isDefault = try container.decode(Bool.self, forKey: .isDefault)
        clientUpdatedAt = try container.decodeTimestamp(forKey: .clientUpdatedAt)
        updatedAt = try container.decodeIfPresent(ServerTimestamp.self, forKey: .updatedAt)
        deletedAt = try container.decodeTimestampIfPresent(forKey: .deletedAt)
    }
}

// MARK: - Trackers

struct TrackerRow: SyncRow {
    static let table = SyncTable.trackers

    let id: UUID
    let userId: UUID
    var name: String
    var categoryId: UUID
    var reminderIntervalDays: Int?
    var lastCompletedAt: Date?
    var createdAt: Date
    var sortOrder: Int
    var iconName: String
    var isArchived: Bool
    var clientUpdatedAt: Date
    var updatedAt: ServerTimestamp?
    var deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case name
        case categoryId = "category_id"
        case reminderIntervalDays = "reminder_interval_days"
        case lastCompletedAt = "last_completed_at"
        case createdAt = "created_at"
        case sortOrder = "sort_order"
        case iconName = "icon_name"
        case isArchived = "is_archived"
        case clientUpdatedAt = "client_updated_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userId, forKey: .userId)
        try container.encode(name, forKey: .name)
        try container.encode(categoryId, forKey: .categoryId)
        try container.encode(reminderIntervalDays, forKey: .reminderIntervalDays)
        try container.encodeTimestamp(lastCompletedAt, forKey: .lastCompletedAt)
        try container.encodeTimestamp(createdAt, forKey: .createdAt)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encode(iconName, forKey: .iconName)
        try container.encode(isArchived, forKey: .isArchived)
        try container.encodeTimestamp(clientUpdatedAt, forKey: .clientUpdatedAt)
        try container.encodeTimestamp(deletedAt, forKey: .deletedAt)
    }
}

extension TrackerRow {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        userId = try container.decode(UUID.self, forKey: .userId)
        name = try container.decode(String.self, forKey: .name)
        categoryId = try container.decode(UUID.self, forKey: .categoryId)
        reminderIntervalDays = try container.decodeIfPresent(Int.self, forKey: .reminderIntervalDays)
        lastCompletedAt = try container.decodeTimestampIfPresent(forKey: .lastCompletedAt)
        createdAt = try container.decodeTimestamp(forKey: .createdAt)
        sortOrder = try container.decode(Int.self, forKey: .sortOrder)
        iconName = try container.decode(String.self, forKey: .iconName)
        isArchived = try container.decode(Bool.self, forKey: .isArchived)
        clientUpdatedAt = try container.decodeTimestamp(forKey: .clientUpdatedAt)
        updatedAt = try container.decodeIfPresent(ServerTimestamp.self, forKey: .updatedAt)
        deletedAt = try container.decodeTimestampIfPresent(forKey: .deletedAt)
    }
}

// MARK: - Logs

struct LogRow: SyncRow {
    static let table = SyncTable.logs

    let id: UUID
    let userId: UUID
    var trackerItemId: UUID
    var completedAt: Date
    var notes: String?
    var clientUpdatedAt: Date
    var updatedAt: ServerTimestamp?
    var deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case trackerItemId = "tracker_item_id"
        case completedAt = "completed_at"
        case notes
        case clientUpdatedAt = "client_updated_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(userId, forKey: .userId)
        try container.encode(trackerItemId, forKey: .trackerItemId)
        try container.encodeTimestamp(completedAt, forKey: .completedAt)
        try container.encode(notes, forKey: .notes)
        try container.encodeTimestamp(clientUpdatedAt, forKey: .clientUpdatedAt)
        try container.encodeTimestamp(deletedAt, forKey: .deletedAt)
    }
}

extension LogRow {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        userId = try container.decode(UUID.self, forKey: .userId)
        trackerItemId = try container.decode(UUID.self, forKey: .trackerItemId)
        completedAt = try container.decodeTimestamp(forKey: .completedAt)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        clientUpdatedAt = try container.decodeTimestamp(forKey: .clientUpdatedAt)
        updatedAt = try container.decodeIfPresent(ServerTimestamp.self, forKey: .updatedAt)
        deletedAt = try container.decodeTimestampIfPresent(forKey: .deletedAt)
    }
}

// MARK: - Coding helpers

private extension KeyedEncodingContainer {
    mutating func encodeTimestamp(_ date: Date?, forKey key: Key) throws {
        try encode(date.map(SyncDate.string(from:)), forKey: key)
    }
}

/// Rounded the way local dates are, so a date that went to the server and came
/// back equals the one that was sent.
private extension KeyedDecodingContainer {
    func decodeTimestamp(forKey key: Key) throws -> Date {
        SyncDate.truncated(try decode(ServerTimestamp.self, forKey: key).date)
    }

    func decodeTimestampIfPresent(forKey key: Key) throws -> Date? {
        try decodeIfPresent(ServerTimestamp.self, forKey: key).map { SyncDate.truncated($0.date) }
    }
}
