package com.pearsonmedia.lastlogged.data.repository

import androidx.room.withTransaction
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.service.WidgetUpdater
import com.pearsonmedia.lastlogged.util.ExportDocument
import com.pearsonmedia.lastlogged.util.TemplateChoice
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.map
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.math.roundToInt

/**
 * The only place that writes user data outside of sync. Every write runs in a
 * transaction, stamps the row with a fresh edit time, marks it PENDING, then
 * refreshes widgets and tells sync.
 */
@Singleton
class TrackerRepository @Inject constructor(
    private val db: AppDatabase,
    private val widgetUpdater: WidgetUpdater,
    private val quota: TrackerQuota,
    private val events: TrackerEvents = TrackerEvents.None,
    private val localChangeListener: LocalChangeListener
) {
    private val trackerItemDao = db.trackerItemDao()
    private val completionLogDao = db.completionLogDao()
    private val trackerCategoryDao = db.trackerCategoryDao()
    private val syncDao = db.syncDao()

    internal var clock: () -> Long = System::currentTimeMillis

    private suspend fun <T> write(block: suspend () -> T): T {
        val result = db.withTransaction { block() }
        widgetUpdater.refresh()
        localChangeListener.onLocalChange()
        return result
    }

    /**
     * Always later than the version being replaced. Two edits in one millisecond,
     * or an edit on a phone whose clock is behind the last device to sync, would
     * otherwise look older than what they replace and be dropped.
     */
    private fun editTime(previous: Long): Long = maxOf(clock(), previous + 1)

    // --- TrackerItem ---

    fun getActiveItems(): Flow<List<TrackerItem>> = trackerItemDao.getActiveItems()

    fun getArchivedItems(): Flow<List<TrackerItem>> = trackerItemDao.getArchivedItems()

    fun observeItem(id: String): Flow<TrackerItem?> = trackerItemDao.observeItem(id)

    suspend fun getItemById(id: String): TrackerItem? = trackerItemDao.getItemById(id)

    suspend fun getActiveItemCount(): Int = trackerItemDao.getActiveItemCount()

    suspend fun createItem(
        name: String,
        categoryId: String?,
        reminderIntervalDays: Int?,
        iconName: String
    ): TrackerItem = write { insertItem(name, categoryId, reminderIntervalDays, iconName) }
        .also { events.onItemCreated() }

    private suspend fun insertItem(
        name: String,
        categoryId: String?,
        reminderIntervalDays: Int?,
        iconName: String
    ): TrackerItem {
        requireRoomForOneMore()
        val now = clock()
        val item = TrackerItem(
            id = UUID.randomUUID().toString(),
            name = name,
            categoryId = liveCategoryId(categoryId),
            reminderIntervalDays = reminderIntervalDays?.coerceIn(REMINDER_DAYS),
            iconName = iconName,
            sortOrder = trackerItemDao.nextSortOrder(),
            createdAt = now,
            updatedAt = now
        )
        syncDao.upsertItems(listOf(item))
        return item
    }

    /** The category can be deleted on another device while the form is open. */
    private suspend fun liveCategoryId(id: String?): String =
        id?.takeIf { trackerCategoryDao.getCategoryById(it) != null } ?: DefaultCategories.generalCategoryId(db, clock())

    /**
     * The server refuses whatever hangs on a row it refused. Once that row is edited, all of
     * it deserves another try, or a fixed tracker would reach the server without its history.
     */
    private suspend fun retryRejected(status: SyncStatus) {
        if (status != SyncStatus.REJECTED) return
        syncDao.requeueCategories(all = false)
        syncDao.requeueItems(all = false)
        syncDao.requeueLogs(all = false)
    }

    /** Inside the transaction, so two taps can't both see the last free place. */
    private suspend fun requireRoomForOneMore() {
        if (!quota.canCreateTracker(trackerItemDao.getActiveItemCount())) throw TrackerLimitException()
    }

    /**
     * Adds the chosen templates and any starter category that's missing, all or
     * nothing. A template that already has an active tracker is left out, so running
     * this again after an interruption adds nothing twice. Returns how many were added.
     */
    suspend fun addTemplates(templates: Collection<TemplateChoice>): Int = write {
        val categories = DefaultCategories.seed(db, clock())
        val existing = trackerItemDao.getActiveItemsOnce()
        val missing = templates.distinct().filter { choice -> existing.none { choice.matches(it.name) } }
        missing.forEach { (category, template) ->
            val categoryId = categories.entries.first { it.key.equals(category, ignoreCase = true) }.value
            insertItem(template.name, categoryId, template.reminderIntervalDays, template.iconName)
        }
        missing.size
    }.also { added -> repeat(added) { events.onItemCreated() } }

    /**
     * Applies the user-editable fields of [item] to the row as it is now. Archiving
     * isn't one of them: see [archiveItem] and [unarchiveItem].
     */
    suspend fun updateItem(item: TrackerItem) = write {
        val current = trackerItemDao.getItemById(item.id) ?: return@write
        syncDao.upsertItems(
            listOf(
                current.copy(
                    name = item.name,
                    categoryId = liveCategoryId(item.categoryId),
                    reminderIntervalDays = item.reminderIntervalDays?.coerceIn(REMINDER_DAYS),
                    sortOrder = item.sortOrder,
                    iconName = item.iconName,
                    syncStatus = SyncStatus.PENDING,
                    updatedAt = editTime(current.updatedAt)
                )
            )
        )
        retryRejected(current.syncStatus)
    }

    suspend fun archiveItem(id: String) = write {
        val current = trackerItemDao.getItemById(id) ?: return@write
        syncDao.upsertItems(
            listOf(
                current.copy(
                    isArchived = true,
                    syncStatus = SyncStatus.PENDING,
                    updatedAt = editTime(current.updatedAt)
                )
            )
        )
    }

    /**
     * Counts against the free limit like a new tracker, except as an [isUndo] of archiving
     * it a moment ago: someone over the limit after a downgrade would lose it otherwise.
     */
    suspend fun unarchiveItem(id: String, isUndo: Boolean = false) = write {
        val current = trackerItemDao.getItemById(id) ?: return@write
        if (!current.isArchived) return@write
        if (!isUndo) requireRoomForOneMore()
        syncDao.upsertItems(
            listOf(
                current.copy(
                    isArchived = false,
                    syncStatus = SyncStatus.PENDING,
                    updatedAt = editTime(current.updatedAt)
                )
            )
        )
    }

    /** Deletes a tracker and its history. Tombstones stay until the server has them. */
    suspend fun deleteItem(id: String) = write {
        val current = trackerItemDao.getItemById(id) ?: return@write
        tombstoneItems(listOf(current))
        tombstoneLogs(syncDao.getLogsOf(id))
    }

    /** Puts active trackers in the order of [ids]. Only the ones that move become edits. */
    suspend fun reorderItems(ids: List<String>) = write {
        val position = ids.withIndex().associate { (index, id) -> id to index }
        syncDao.upsertItems(
            trackerItemDao.getActiveItemsOnce().mapNotNull { item ->
                val order = position[item.id]?.takeIf { it != item.sortOrder } ?: return@mapNotNull null
                item.copy(sortOrder = order, syncStatus = SyncStatus.PENDING, updatedAt = editTime(item.updatedAt))
            }
        )
    }

    suspend fun logCompletion(trackerItemId: String, notes: String? = null): CompletionLog =
        logCompletionAt(trackerItemId, clock(), notes)

    /**
     * @throws IllegalArgumentException if [completedAt] hasn't happened yet or the
     * tracker has been deleted. Nothing is written.
     */
    suspend fun logCompletionAt(
        trackerItemId: String,
        completedAt: Long,
        notes: String? = null
    ): CompletionLog = write {
        val now = clock()
        require(completedAt <= now) { "A completion can't be in the future" }
        requireNotNull(trackerItemDao.getItemById(trackerItemId)) { "No such tracker" }
        val log = CompletionLog(
            id = UUID.randomUUID().toString(),
            trackerItemId = trackerItemId,
            completedAt = completedAt,
            notes = notes,
            createdAt = now,
            updatedAt = now
        )
        syncDao.upsertLogs(listOf(log))
        // Derived on the server as well, so the tracker itself isn't an edit. Marking
        // it as one would overwrite a rename made on another device.
        syncDao.recomputeLastCompleted(trackerItemId)
        log
    }.also { events.onItemLogged() }

    /**
     * @throws IllegalArgumentException if the time is changed to one that hasn't happened yet.
     * An entry from a phone whose clock runs fast can keep the time it has.
     */
    suspend fun updateLog(logId: String, completedAt: Long, notes: String?) = write {
        val log = syncDao.getLog(logId)?.takeIf { it.deletedAt == null } ?: return@write
        require(completedAt <= clock() || completedAt == log.completedAt) { "A completion can't be in the future" }
        syncDao.upsertLogs(
            listOf(
                log.copy(
                    completedAt = completedAt,
                    notes = notes,
                    syncStatus = SyncStatus.PENDING,
                    updatedAt = editTime(log.updatedAt)
                )
            )
        )
        syncDao.recomputeLastCompleted(log.trackerItemId)
    }

    /**
     * Takes back [deleteLog]. The deletion may already be on the server, so this is a newer
     * edit that brings the entry back there too.
     */
    suspend fun restoreLog(logId: String) = write {
        val log = syncDao.getLog(logId) ?: return@write
        // Its tracker went in the meantime; an entry without one can't be shown.
        if (log.deletedAt == null || trackerItemDao.getItemById(log.trackerItemId) == null) return@write
        syncDao.upsertLogs(
            listOf(log.copy(deletedAt = null, syncStatus = SyncStatus.PENDING, updatedAt = editTime(log.updatedAt)))
        )
        syncDao.recomputeLastCompleted(log.trackerItemId)
    }

    /** Deletes one entry. `last_completed_at` falls back to the newest one left. */
    suspend fun deleteLog(logId: String) = write {
        val log = syncDao.getLog(logId) ?: return@write
        tombstoneLogs(listOf(log))
        syncDao.recomputeLastCompleted(log.trackerItemId)
    }

    private suspend fun tombstoneItems(items: List<TrackerItem>) = syncDao.upsertItems(
        items.filter { it.deletedAt == null }.map {
            val time = editTime(it.updatedAt)
            it.copy(deletedAt = time, updatedAt = time, syncStatus = SyncStatus.PENDING)
        }
    )

    private suspend fun tombstoneLogs(logs: List<CompletionLog>) = syncDao.upsertLogs(
        logs.filter { it.deletedAt == null }.map {
            val time = editTime(it.updatedAt)
            it.copy(deletedAt = time, updatedAt = time, syncStatus = SyncStatus.PENDING)
        }
    )

    // --- CompletionLog ---

    fun getLogsForTracker(trackerItemId: String): Flow<List<CompletionLog>> =
        completionLogDao.getLogsForTracker(trackerItemId)

    fun getLogsForTrackerLimited(trackerItemId: String, limit: Int): Flow<List<CompletionLog>> =
        completionLogDao.getLogsForTrackerLimited(trackerItemId, limit)

    /** Counted by the database over every log, however few of them are on screen. */
    @OptIn(ExperimentalCoroutinesApi::class)
    fun observeStats(trackerItemId: String): Flow<LogStats> = combine(
        trackerItemDao.observeItem(trackerItemId).map { it?.reminderIntervalDays }.distinctUntilChanged(),
        completionLogDao.observeTotals(trackerItemId).distinctUntilChanged(),
        ::Pair
    ).flatMapLatest { (reminderDays, totals) ->
        val averageMs = if (totals.total >= 2 && totals.firstAt != null && totals.lastAt != null) {
            (totals.lastAt - totals.firstAt).toDouble() / (totals.total - 1)
        } else {
            null
        }
        val averageDays = averageMs?.let { (it / DAY_MS).roundToInt().coerceAtLeast(1) }
        // A log counts towards the streak when it came within one and a half times the
        // reminder interval, or the usual interval for a tracker without a reminder.
        val maxGap = (reminderDays ?: averageDays)?.let { (it * 1.5 * DAY_MS).toLong() } ?: Long.MAX_VALUE
        completionLogDao.observeStreak(trackerItemId, maxGap).map { streak ->
            val broken = totals.lastAt != null && clock() - totals.lastAt > maxGap
            LogStats(totals.total, if (broken) 0 else streak, averageDays)
        }
    }

    suspend fun getLogCountForTracker(trackerItemId: String): Int =
        completionLogDao.getLogCountForTracker(trackerItemId)

    suspend fun countLogsBeyond(limit: Int): Int = completionLogDao.countLogsBeyond(limit)

    // --- TrackerCategory ---

    fun getAllCategories(): Flow<List<TrackerCategory>> = trackerCategoryDao.getAllCategories()

    suspend fun getCategoryById(id: String): TrackerCategory? =
        trackerCategoryDao.getCategoryById(id)

    suspend fun getCategoryCount(): Int = trackerCategoryDao.getCategoryCount()

    /** Null if another category already has that name: first sync would merge the two. */
    suspend fun createCategory(name: String, iconName: String, colorHex: String): TrackerCategory? = write {
        val live = trackerCategoryDao.getAllCategoriesOnce()
        if (live.any { it.name.equals(name, ignoreCase = true) }) return@write null
        val now = clock()
        val category = TrackerCategory(
            id = UUID.randomUUID().toString(),
            name = name,
            iconName = iconName,
            colorHex = colorHex,
            sortOrder = (live.maxOfOrNull { it.sortOrder } ?: -1) + 1,
            createdAt = now,
            updatedAt = now
        )
        syncDao.upsertCategories(listOf(category))
        category
    }

    /** False if another category already has that name. */
    suspend fun updateCategory(id: String, name: String, iconName: String, colorHex: String): Boolean = write {
        val live = trackerCategoryDao.getAllCategoriesOnce()
        if (live.any { it.id != id && it.name.equals(name, ignoreCase = true) }) return@write false
        val current = live.firstOrNull { it.id == id } ?: return@write true
        syncDao.upsertCategories(
            listOf(current.copy(name = name, iconName = iconName, colorHex = colorHex).edited())
        )
        retryRejected(current.syncStatus)
        true
    }

    suspend fun reorderCategories(ids: List<String>) = write {
        syncDao.upsertCategories(
            trackerCategoryDao.getAllCategoriesOnce().mapNotNull { category ->
                val order = ids.indexOf(category.id).takeIf { it >= 0 && it != category.sortOrder }
                    ?: return@mapNotNull null
                category.copy(sortOrder = order).edited()
            }
        )
    }

    /** Moves its trackers, archived ones too, to [moveTrackersTo] first. Every tracker needs a category. */
    suspend fun deleteCategory(id: String, moveTrackersTo: String) = write {
        require(id != moveTrackersTo) { "Trackers can't move to the category being deleted" }
        requireNotNull(trackerCategoryDao.getCategoryById(moveTrackersTo)) { "No such category" }
        val category = trackerCategoryDao.getCategoryById(id) ?: return@write
        syncDao.upsertItems(
            syncDao.getItemsIn(id).map {
                it.copy(
                    categoryId = moveTrackersTo,
                    syncStatus = SyncStatus.PENDING,
                    updatedAt = editTime(it.updatedAt)
                )
            }
        )
        val time = editTime(category.updatedAt)
        syncDao.upsertCategories(listOf(category.copy(deletedAt = time, updatedAt = time, syncStatus = SyncStatus.PENDING)))
    }

    private fun TrackerCategory.edited() = copy(syncStatus = SyncStatus.PENDING, updatedAt = editTime(updatedAt))

    /** Adds the starter categories that are missing and returns live category ids by name. */
    suspend fun seedDefaultCategories(): Map<String, String> =
        write { DefaultCategories.seed(db, clock()) }

    // --- Data Management ---

    /**
     * One-shot snapshot of everything stored locally, for data export.
     * Includes archived items: a data-rights export must be complete.
     */
    suspend fun exportSnapshot(): Triple<List<TrackerCategory>, List<TrackerItem>, List<CompletionLog>> =
        db.withTransaction {
            DefaultCategories.fileUncategorized(db, clock())
            val items = trackerItemDao.getAllItemsOnce()
            val ids = items.mapTo(HashSet()) { it.id }
            Triple(
                trackerCategoryDao.getAllCategoriesOnce(),
                items,
                // A log can outlive its tracker: made on one phone while another deleted it.
                completionLogDao.getAllLogsOnce().filter { it.trackerItemId in ids }
            )
        }

    /** Adds what an export file has and this phone doesn't, all of it or nothing. */
    suspend fun importData(document: ExportDocument): ImportReport =
        write { BackupMerge(db, quota, clock()).merge(document) }

    /**
     * Deletes everything the user has. When the data belongs to an account this
     * leaves tombstones, so the deletion reaches the server and other devices
     * instead of the next sync bringing it all back.
     */
    suspend fun clearAllData() = write {
        if (syncDao.getState()?.ownerAuthId == null) {
            syncDao.deleteAllLogs()
            syncDao.deleteAllItems()
            syncDao.deleteAllCategories()
        } else {
            tombstoneLogs(syncDao.getAllLogs())
            tombstoneItems(syncDao.getAllItems())
            syncDao.upsertCategories(
                syncDao.getAllCategories().filter { it.deletedAt == null }.map {
                    val time = editTime(it.updatedAt)
                    it.copy(deletedAt = time, updatedAt = time, syncStatus = SyncStatus.PENDING)
                }
            )
        }
        DefaultCategories.seed(db, clock())
    }

    companion object {
        /** Bounds the server enforces on `reminder_interval_days`. */
        val REMINDER_DAYS = 1..3650
        private const val DAY_MS = 86_400_000L
    }
}
