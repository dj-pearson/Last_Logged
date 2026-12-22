package com.pearsonmedia.lastlogged.data.repository

import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.util.ExportDocument
import com.pearsonmedia.lastlogged.util.InputSanitizer

/** What an import added. */
data class ImportReport(
    val trackers: Int = 0,
    val logs: Int = 0,
    /** Trackers put in the archive because the free plan had no room for them. */
    val archivedForRoom: Int = 0
)

/**
 * Adds what an export file has and this phone doesn't, by the rules in docs/data-file.md.
 * Something that exists already stays as it is, except a tracker the file has a newer version
 * of. Something that was deleted comes back. Must run in a transaction.
 */
internal class BackupMerge(db: AppDatabase, private val quota: TrackerQuota, private val now: Long) {
    private val database = db
    private val dao = db.syncDao()
    private var owner: String? = null

    private fun newId(id: String) = owner?.let { ExportDocument.importedId(id, it) } ?: id

    /** A row can be known by the file's id or by the one an earlier import gave it. A live one counts first. */
    private fun <T> Map<String, T>.known(id: String, isLive: (T) -> Boolean): T? {
        val found = listOfNotNull(this[id], this[newId(id)])
        return found.firstOrNull(isLive) ?: found.firstOrNull()
    }

    private fun editTime(previous: Long) = maxOf(now, previous + 1)

    suspend fun merge(document: ExportDocument): ImportReport {
        owner = dao.getState()?.ownerAuthId
        val categoryIds = mergeCategories(document.categories)
        val fallback = liveCategories().minBy { it.sortOrder }.id

        val stored = dao.getAllItems().associateBy { it.id }.toMutableMap()
        var active = stored.values.count { it.deletedAt == null && !it.isArchived }
        val trackerIds = mutableMapOf<String, String>()
        var added = 0
        var archivedForRoom = 0
        for (incoming in document.trackerItems.sortedBy { it.sortOrder }) {
            val name = InputSanitizer.sanitizeTrackerName(incoming.name)
            if (name.isEmpty()) continue
            val match = stored.known(incoming.id) { it.deletedAt == null }
            val edited = (match ?: TrackerItem(
                id = newId(incoming.id), name = name, createdAt = incoming.createdAt, sortOrder = incoming.sortOrder,
                updatedAt = now
            )).copy(
                name = name,
                categoryId = categoryIds[incoming.categoryId] ?: fallback,
                reminderIntervalDays = incoming.reminderIntervalDays?.takeIf { it > 0 }
                    ?.coerceAtMost(TrackerRepository.REMINDER_DAYS.last),
                iconName = icon(incoming.iconName),
                syncStatus = SyncStatus.PENDING,
                updatedAt = match?.let { editTime(it.updatedAt) } ?: now
            )
            trackerIds[incoming.id] = edited.id

            val item = if (match != null && match.deletedAt == null) {
                if (incoming.updatedAt == null || incoming.updatedAt <= match.updatedAt) continue
                edited
            } else {
                val hasRoom = quota.canCreateTracker(active)
                if (!incoming.isArchived) if (hasRoom) active++ else archivedForRoom++
                added++
                edited.copy(deletedAt = null, lastCompletedAt = null, isArchived = incoming.isArchived || !hasRoom)
            }
            stored[item.id] = item
            dao.upsertItems(listOf(item))
        }
        return ImportReport(added, mergeLogs(document.completionLogs, trackerIds), archivedForRoom)
    }

    private suspend fun liveCategories() = dao.getAllCategories().filter { it.deletedAt == null }

    /** Returns the category here for each one in the file. One with the same name is the same category. */
    private suspend fun mergeCategories(categories: List<ExportDocument.Category>): Map<String, String> {
        val stored = dao.getAllCategories().associateBy { it.id }
        val live = stored.values.filter { it.deletedAt == null }.sortedBy { it.sortOrder }.toMutableList()
        val ids = mutableMapOf<String, String>()
        for (incoming in categories.sortedBy { it.sortOrder }) {
            val name = InputSanitizer.sanitizeCategoryName(incoming.name)
            if (name.isEmpty()) continue
            val match = live.firstOrNull { it.id == incoming.id || it.id == newId(incoming.id) }
                ?: live.firstOrNull { it.name.trim().equals(name, ignoreCase = true) }
            if (match != null) {
                ids[incoming.id] = match.id
                continue
            }
            val sortOrder = (live.maxOfOrNull { it.sortOrder } ?: -1) + 1
            val deleted = stored.known(incoming.id) { it.deletedAt == null }
            val category = deleted?.copy(
                name = name, deletedAt = null, sortOrder = sortOrder, syncStatus = SyncStatus.PENDING,
                updatedAt = editTime(deleted.updatedAt)
            ) ?: TrackerCategory(
                id = newId(incoming.id), name = name, iconName = icon(incoming.iconName),
                colorHex = color(incoming.colorHex), sortOrder = sortOrder, createdAt = now, updatedAt = now
            )
            dao.upsertCategories(listOf(category))
            live += category
            ids[incoming.id] = category.id
        }
        if (live.isEmpty()) DefaultCategories.seed(database, now)
        return ids
    }

    private suspend fun mergeLogs(logs: List<ExportDocument.Log>, trackerIds: Map<String, String>): Int {
        val stored = dao.getAllLogs().associateBy { it.id }.toMutableMap()
        val added = mutableListOf<CompletionLog>()
        for (incoming in logs) {
            val trackerId = trackerIds[incoming.trackerItemId] ?: continue
            val match = stored.known(incoming.id) { it.deletedAt == null }
            if (match != null && match.deletedAt == null) continue
            val notes = incoming.notes?.let(InputSanitizer::sanitizeNotes)?.takeIf { it.isNotEmpty() }
            val log = match?.copy(
                deletedAt = null, trackerItemId = trackerId, completedAt = incoming.completedAt, notes = notes,
                syncStatus = SyncStatus.PENDING, updatedAt = editTime(match.updatedAt)
            ) ?: CompletionLog(
                id = newId(incoming.id), trackerItemId = trackerId, completedAt = incoming.completedAt, notes = notes,
                createdAt = now, updatedAt = now
            )
            stored[log.id] = log
            added += log
        }
        dao.upsertLogs(added)
        added.map { it.trackerItemId }.distinct().forEach { dao.recomputeLastCompleted(it) }
        return added.size
    }

    private fun icon(name: String) = if (name.length in 1..100) TrackerIcons.symbolFor(name) else TrackerIcons.DEFAULT

    private fun color(hex: String) = hex.trim().removePrefix("#").takeIf { COLOR.matches(it) }?.let { "#$it" } ?: DEFAULT_COLOR

    private companion object {
        val COLOR = Regex("[0-9A-Fa-f]{6}")
        const val DEFAULT_COLOR = "#1A8A7A"
    }
}
