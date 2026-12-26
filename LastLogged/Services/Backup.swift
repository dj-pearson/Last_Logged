import Foundation
import SwiftData

/// Reads the database into an export file, and merges such a file back.
enum Backup {

    static func document(in context: ModelContext, now: Date = Date()) throws -> ExportDocument {
        let trackers = try context.fetch(TrackerStore.liveTrackers())
        let trackerIds = Set(trackers.map(\.id))
        // A log can outlive its tracker: made on one phone while another deleted it.
        let logs = try context.fetch(TrackerStore.liveLogs()).filter { trackerIds.contains($0.trackerItemId) }
        return ExportDocument(
            schemaVersion: ExportDocument.currentVersion,
            exportedAt: SyncDate.truncated(now),
            platform: "ios",
            categories: try context.fetch(TrackerStore.liveCategories()).map {
                .init(
                    id: $0.id, name: $0.name, iconName: $0.iconName, colorHex: $0.colorHex,
                    sortOrder: $0.sortOrder, isDefault: $0.isDefault
                )
            },
            trackerItems: trackers.map {
                .init(
                    id: $0.id, name: $0.name, categoryId: $0.categoryId, iconName: $0.iconName,
                    sortOrder: $0.sortOrder, isArchived: $0.isArchived, createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt, reminderIntervalDays: $0.reminderIntervalDays,
                    lastCompletedAt: $0.lastCompletedAt
                )
            },
            completionLogs: logs.map {
                .init(id: $0.id, trackerItemId: $0.trackerItemId, completedAt: $0.completedAt, notes: $0.notes)
            }
        )
    }

    // MARK: - Importing

    struct Report: Equatable, Sendable {
        var trackers = 0
        var logs = 0
        /// Trackers put in the archive because the free plan had no room for them.
        var archivedForRoom = 0
    }

    /// Adds what the file has and this device doesn't. Something that exists already
    /// stays as it is, except a tracker the file has a newer version of.
    ///
    /// Doesn't save, so the caller can take back a failed import whole.
    static func merge(
        _ document: ExportDocument, isPremium: Bool, into context: ModelContext, now: Date = Date()
    ) throws -> Report {
        var report = Report()
        let owner = try SyncState.existing(in: context)?.ownerAuthId
        func newId(_ id: UUID) -> UUID { owner.map { ExportDocument.importedId(id, owner: $0) } ?? id }

        // Categories. One with the same name is the same category.
        var liveCategories = try context.fetch(TrackerStore.liveCategories())
        var categoryIds: [UUID: UUID] = [:]
        for incoming in document.categories.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let name = InputSanitizer.sanitizeCategoryName(incoming.name)
            guard !name.isEmpty else { continue }
            let key = CategoryMerge.key(for: name)
            let known = [incoming.id, newId(incoming.id)]
            if let match = liveCategories.first(where: { known.contains($0.id) })
                ?? liveCategories.first(where: { CategoryMerge.key(for: $0.name) == key }) {
                categoryIds[incoming.id] = match.id
                continue
            }
            let category: TrackerCategory
            if let deleted = try existing(TrackerCategory.self, known, in: context) {
                category = deleted
                category.deletedAt = nil
                category.name = name
                category.markEdited(now: now)
            } else {
                category = TrackerCategory(
                    id: newId(incoming.id), name: name, iconName: icon(incoming.iconName),
                    colorHex: color(incoming.colorHex),
                    updatedAt: now
                )
                context.insert(category)
            }
            category.sortOrder = (liveCategories.map(\.sortOrder).max() ?? -1) + 1
            liveCategories.append(category)
            categoryIds[incoming.id] = category.id
        }
        if liveCategories.isEmpty {
            DataSeeder.insertDefaultCategories(in: context, now: now)
            liveCategories = try context.fetch(TrackerStore.liveCategories())
        }

        // Trackers.
        var room = FreeTierLimits.room(
            active: try context.fetchCount(TrackerStore.activeTrackers()), isPremium: isPremium
        ) ?? .max
        var trackerIds: [UUID: UUID] = [:]
        for incoming in document.trackerItems.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let name = InputSanitizer.sanitizeTrackerName(incoming.name)
            guard !name.isEmpty else { continue }
            let categoryId = categoryIds[incoming.categoryId] ?? liveCategories[0].id
            let known = [incoming.id, newId(incoming.id)]
            let match = try existing(TrackerItem.self, known, in: context)

            let item: TrackerItem
            if let match, match.deletedAt == nil {
                item = match
                trackerIds[incoming.id] = item.id
                guard let edited = incoming.updatedAt, edited > item.updatedAt else { continue }
                item.name = name
                item.categoryId = categoryId
                item.reminderIntervalDays = SyncPolicy.validInterval(incoming.reminderIntervalDays)
                item.iconName = icon(incoming.iconName)
                item.markEdited(now: now)
                continue
            } else if let match {
                item = match
                item.deletedAt = nil
                item.name = name
                item.categoryId = categoryId
                item.reminderIntervalDays = SyncPolicy.validInterval(incoming.reminderIntervalDays)
                item.iconName = icon(incoming.iconName)
                item.lastCompletedAt = nil
                item.markEdited(now: now)
            } else {
                item = TrackerItem(
                    id: newId(incoming.id), name: name, categoryId: categoryId,
                    reminderIntervalDays: SyncPolicy.validInterval(incoming.reminderIntervalDays),
                    createdAt: incoming.createdAt, sortOrder: incoming.sortOrder,
                    iconName: icon(incoming.iconName), updatedAt: now
                )
                context.insert(item)
            }
            item.isArchived = incoming.isArchived || room == 0
            if !incoming.isArchived {
                if room == 0 { report.archivedForRoom += 1 } else { room -= 1 }
            }
            trackerIds[incoming.id] = item.id
            report.trackers += 1
        }

        // History.
        var touched: Set<UUID> = []
        var liveIds = Set(try context.fetch(TrackerStore.liveLogs()).map(\.id))
        for incoming in document.completionLogs {
            guard let trackerId = trackerIds[incoming.trackerItemId] else { continue }
            let known = [incoming.id, newId(incoming.id)]
            guard liveIds.isDisjoint(with: known) else { continue }
            let notes = incoming.notes.map(InputSanitizer.sanitizeNotes) ?? ""
            if let deleted = try existing(CompletionLog.self, known, in: context) {
                deleted.deletedAt = nil
                deleted.trackerItemId = trackerId
                deleted.completedAt = incoming.completedAt
                deleted.notes = notes.isEmpty ? nil : notes
                deleted.markEdited(now: now)
            } else {
                context.insert(CompletionLog(
                    id: newId(incoming.id), trackerItemId: trackerId, completedAt: incoming.completedAt,
                    notes: notes.isEmpty ? nil : notes, updatedAt: now
                ))
            }
            liveIds.formUnion(known)
            touched.insert(trackerId)
            report.logs += 1
        }
        for id in touched { try TrackerStore.refreshLastCompleted(of: id, in: context) }
        return report
    }

    /// Finds tombstones too: importing something that was deleted brings it back.
    private static func existing<Model: SyncableModel>(
        _: Model.Type, _ ids: [UUID], in context: ModelContext
    ) throws -> Model? {
        let found = try context.fetch(Model.withIds(ids))
        return found.first { $0.deletedAt == nil } ?? found.first
    }

    /// `#RRGGBB`, the only form the server takes. Anything else it would refuse, along with
    /// every tracker in the category.
    private static func color(_ hex: String) -> String {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.utf8.count == 6, digits.utf8.allSatisfy({ isxdigit(Int32($0)) != 0 }) else {
            return Palette.defaultCategory
        }
        return "#" + digits
    }

    private static func icon(_ name: String) -> String {
        (1...100).contains(name.count) ? name : TrackerIcon.fallback
    }

    // MARK: - Files

    enum Format: String, CaseIterable, Identifiable, Sendable {
        case json, csv
        var id: Self { self }
    }

    /// Exports wait here while they are shared. Emptied with the account.
    static var directory: URL { URL.temporaryDirectory.appending(path: "exports") }

    static func write(_ document: ExportDocument, as format: Format, now: Date = Date()) throws -> URL {
        let day = SyncDate.string(from: now).prefix(10)
        let url: URL
        let data: Data
        switch format {
        case .json:
            url = directory.appending(path: "lastlogged-export-\(day).json")
            data = try document.json()
        case .csv:
            url = directory.appending(path: "lastlogged-history-\(day).csv")
            data = Data(document.historyCSV().utf8)
        }
        removeFiles()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func removeFiles() {
        try? FileManager.default.removeItem(at: directory)
    }
}
