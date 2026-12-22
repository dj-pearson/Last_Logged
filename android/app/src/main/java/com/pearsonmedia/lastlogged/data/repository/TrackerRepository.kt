package com.pearsonmedia.lastlogged.data.repository

import androidx.room.withTransaction
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.service.WidgetUpdater
import kotlinx.coroutines.flow.Flow
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton

/**
 * The only place that writes user data outside of sync. Every write runs in a
 * transaction, stamps the row with a fresh edit time, marks it PENDING, then
 * refreshes widgets and tells sync.
 */
@Singleton
class TrackerRepository @Inject constructor(
    private val db: AppDatabase,
    private val widgetUpdater: WidgetUpdater,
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

    fun getItemsByCategory(categoryId: String): Flow<List<TrackerItem>> =
        trackerItemDao.getItemsByCategory(categoryId)

    suspend fun getItemById(id: String): TrackerItem? = trackerItemDao.getItemById(id)

    suspend fun getActiveItemCount(): Int = trackerItemDao.getActiveItemCount()

    suspend fun createItem(
        name: String,
        categoryId: String?,
        reminderIntervalDays: Int?,
        iconName: String
    ): TrackerItem = write {
        val now = clock()
        val item = TrackerItem(
            id = UUID.randomUUID().toString(),
            name = name,
            categoryId = categoryId ?: DefaultCategories.generalCategoryId(db, now),
            reminderIntervalDays = reminderIntervalDays?.coerceIn(REMINDER_DAYS),
            iconName = iconName,
            createdAt = now,
            updatedAt = now
        )
        syncDao.upsertItems(listOf(item))
        item
    }

    /** Applies the user-editable fields of [item] to the row as it is now. */
    suspend fun updateItem(item: TrackerItem) = write {
        val current = trackerItemDao.getItemById(item.id) ?: return@write
        syncDao.upsertItems(
            listOf(
                current.copy(
                    name = item.name,
                    categoryId = item.categoryId ?: DefaultCategories.generalCategoryId(db, clock()),
                    reminderIntervalDays = item.reminderIntervalDays?.coerceIn(REMINDER_DAYS),
                    sortOrder = item.sortOrder,
                    iconName = item.iconName,
                    isArchived = item.isArchived,
                    syncStatus = SyncStatus.PENDING,
                    updatedAt = editTime(current.updatedAt)
                )
            )
        )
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

    /** Deletes a tracker and its history. Tombstones stay until the server has them. */
    suspend fun deleteItem(id: String) = write {
        val current = trackerItemDao.getItemById(id) ?: return@write
        tombstoneItems(listOf(current))
        tombstoneLogs(syncDao.getAllLogs().filter { it.trackerItemId == id })
    }

    suspend fun logCompletion(trackerItemId: String, notes: String? = null): CompletionLog =
        logCompletionAt(trackerItemId, clock(), notes)

    suspend fun logCompletionAt(
        trackerItemId: String,
        completedAt: Long,
        notes: String? = null
    ): CompletionLog = write {
        val now = clock()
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

    suspend fun getLogCountForTracker(trackerItemId: String): Int =
        completionLogDao.getLogCountForTracker(trackerItemId)

    // --- TrackerCategory ---

    fun getAllCategories(): Flow<List<TrackerCategory>> = trackerCategoryDao.getAllCategories()

    suspend fun getCategoryById(id: String): TrackerCategory? =
        trackerCategoryDao.getCategoryById(id)

    suspend fun getCategoryCount(): Int = trackerCategoryDao.getCategoryCount()

    /** Adds the starter categories that are missing and returns live category ids by name. */
    suspend fun seedDefaultCategories(): Map<String, String> =
        write { DefaultCategories.seed(db, clock()) }

    // --- Data Management ---

    /**
     * One-shot snapshot of everything stored locally, for data export.
     * Includes archived items: a data-rights export must be complete.
     */
    suspend fun exportSnapshot(): Triple<List<TrackerCategory>, List<TrackerItem>, List<CompletionLog>> =
        Triple(
            trackerCategoryDao.getAllCategoriesOnce(),
            trackerItemDao.getAllItemsOnce(),
            completionLogDao.getAllLogsOnce()
        )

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
    }
}
