import CryptoKit
import Foundation

/// The file both apps and the server write, version 1. Keys and formats match
/// `DataExporter.kt` and `export_user_data()`; sections this app doesn't know, such as
/// the server's account details, are ignored when reading.
struct ExportDocument: Codable, Equatable, Sendable {
    static let currentVersion = 1

    struct Category: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var iconName: String
        var colorHex: String
        var sortOrder: Int
        var isDefault: Bool

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id.text, forKey: .id)
            try container.encode(name, forKey: .name)
            try container.encode(iconName, forKey: .iconName)
            try container.encode(colorHex, forKey: .colorHex)
            try container.encode(sortOrder, forKey: .sortOrder)
            try container.encode(isDefault, forKey: .isDefault)
        }
    }

    struct Tracker: Codable, Equatable, Sendable {
        var id: UUID
        var name: String
        var categoryId: UUID
        var iconName: String
        var sortOrder: Int
        var isArchived: Bool
        var createdAt: Date
        /// Missing in files from before the format had a version.
        var updatedAt: Date?
        var reminderIntervalDays: Int?
        var lastCompletedAt: Date?

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id.text, forKey: .id)
            try container.encode(name, forKey: .name)
            try container.encode(categoryId.text, forKey: .categoryId)
            try container.encode(iconName, forKey: .iconName)
            try container.encode(sortOrder, forKey: .sortOrder)
            try container.encode(isArchived, forKey: .isArchived)
            try container.encode(createdAt, forKey: .createdAt)
            try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
            // Written even when empty: null says there is no reminder.
            try container.encode(reminderIntervalDays, forKey: .reminderIntervalDays)
            try container.encodeIfPresent(lastCompletedAt, forKey: .lastCompletedAt)
        }
    }

    struct Log: Codable, Equatable, Sendable {
        var id: UUID
        var trackerItemId: UUID
        var completedAt: Date
        var notes: String?

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id.text, forKey: .id)
            try container.encode(trackerItemId.text, forKey: .trackerItemId)
            try container.encode(completedAt, forKey: .completedAt)
            try container.encodeIfPresent(notes, forKey: .notes)
        }
    }

    /// Missing in files from before the format had a version.
    var schemaVersion: Int?
    var exportedAt: Date?
    var platform: String?
    var categories: [Category]
    var trackerItems: [Tracker]
    var completionLogs: [Log]

    enum ReadingProblem: Error, Equatable, LocalizedError {
        case notAnExport
        case madeByNewerVersion

        var errorDescription: String? {
            switch self {
            case .notAnExport:
                return String(localized: "This isn't a Last Logged export, or it's damaged. Nothing was changed.")
            case .madeByNewerVersion:
                return String(localized: "This file was made by a newer version of Last Logged. Update the app, then try again.")
            }
        }
    }

    // MARK: - JSON

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(SyncDate.string(from: date))
        }
        return try encoder.encode(self)
    }

    static func read(_ data: Data) throws -> ExportDocument {
        // Looked at first: a newer format may not decode at all, and deserves the
        // message that helps.
        struct Version: Decodable { var schemaVersion: Int? }
        let decoder = JSONDecoder()
        if let version = try? decoder.decode(Version.self, from: data).schemaVersion, version > currentVersion {
            throw ReadingProblem.madeByNewerVersion
        }
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            guard let date = SyncDate.date(from: try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a date")
            }
            return SyncDate.truncated(date)
        }
        do {
            return try decoder.decode(ExportDocument.self, from: data)
        } catch {
            throw ReadingProblem.notAnExport
        }
    }

    // MARK: - CSV

    /// The history as one table, for a spreadsheet. The JSON file is the one that can be
    /// imported again.
    func historyCSV() -> String {
        let categories = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let trackers = Dictionary(trackerItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = completionLogs.sorted { $0.completedAt > $1.completedAt }.map { log in
            let tracker = trackers[log.trackerItemId]
            return [
                tracker?.name ?? "",
                tracker.flatMap { categories[$0.categoryId] } ?? "",
                SyncDate.string(from: log.completedAt),
                log.notes ?? "",
            ]
        }
        let lines = ([["tracker", "category", "completedAt", "notes"]] + rows).map { row in
            row.map(Self.csvCell).joined(separator: ",") + "\r\n"
        }
        // Excel takes a file for UTF-8 only when it starts with a byte order mark.
        return "\u{FEFF}" + lines.joined()
    }

    static func csvCell(_ text: String) -> String {
        var text = text
        // A spreadsheet runs a cell that starts like this as a formula. The apostrophe
        // is how to say "text"; the server's export does the same.
        if let first = text.unicodeScalars.first, "=+-@\t\r\n".unicodeScalars.contains(first) { text = "'" + text }
        guard text.unicodeScalars.contains(where: { ",\"\r\n".unicodeScalars.contains($0) }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: - Ids

    /// The id an imported row gets in an account that doesn't have it yet.
    ///
    /// The file may come from someone else's account, and the server refuses a row whose
    /// id already belongs to another user. Made from both ids, so importing the same file
    /// twice adds nothing the second time.
    static func importedId(_ id: UUID, owner: UUID) -> UUID {
        let text = owner.text + id.text
        var bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80 // version 8: made from something of our own
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

private extension UUID {
    /// Lowercase, as Postgres and Android write ids. Swift's own encoding is uppercase.
    var text: String { uuidString.lowercased() }
}
