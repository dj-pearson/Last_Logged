package com.pearsonmedia.lastlogged.data.repository

import androidx.room.withTransaction
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.service.WidgetUpdater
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

    fun observeItem(id: String): Flow<TrackerItem?> = trackerItemDao.observeItem(id)

    suspend fun getItemById(id: String): TrackerItem? = trackerItemDao.getItemById(id)

    suspend fun getActiveItemCount(): Int = trackerItemDao.getActiveItemCount()

    suspend fun createItem(
        name: String,
        categoryId: String?,
        reminderIntervalDays: Int?,
        iconName: String
    ): TrackerItem = write { insertItem(name, categoryId, reminderIntervalDays, iconName) }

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
            categoryId = categoryId ?: DefaultCategories.generalCategoryId(db, now),
            reminderIntervalDays = reminderIntervalDays?.coerceIn(REMINDER_DAYS),
            iconName = iconName,
            sortOrder = trackerItemDao.nextSortOrder(),
            createdAt = now,
            updatedAt = now
        )
        syncDao.upsertItems(listOf(item))
        return item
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
    }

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
                    categoryId = item.categoryId ?: DefaultCategories.generalCategoryId(db, clock()),
                    reminderIntervalDays = item.reminderIntervalDays?.coerceIn(REMINDER_DAYS),
                    sortOrder = item.sortOrder,
                    iconName = item.iconName,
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

    /** Counts against the free limit like a new tracker. */
    suspend fun unarchiveItem(id: String) = write {
        val current = trackerItemDao.getItemById(id) ?: return@write
        if (!current.isArchived) return@write
        requireRoomForOneMore()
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
        tombstoneLogs(syncDao.getAllLogs().filter { it.trackerItemId == id })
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
        private const val DAY_MS = 86_400_000L
    }
}
