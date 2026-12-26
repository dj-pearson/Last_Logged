package com.pearsonmedia.lastlogged.data.local.dao

import androidx.room.Dao
import androidx.room.Query
import androidx.room.Upsert
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.SyncState
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import kotlinx.coroutines.flow.Flow

/**
 * Queries used by sync and account handling. Unlike the screen-facing DAOs these
 * see tombstoned rows.
 */
@Dao
interface SyncDao {

    // --- Ownership and cursor ---

    @Query("SELECT * FROM sync_state WHERE id = 0")
    suspend fun getState(): SyncState?

    @Query("SELECT * FROM sync_state WHERE id = 0")
    fun observeState(): Flow<SyncState?>

    @Upsert
    suspend fun saveState(state: SyncState)

    @Query("DELETE FROM sync_state")
    suspend fun deleteState()

    // --- Counts ---

    @Query(
        "SELECT (SELECT COUNT(*) FROM tracker_categories WHERE sync_status != 'SYNCED') + " +
            "(SELECT COUNT(*) FROM tracker_items WHERE sync_status != 'SYNCED') + " +
            "(SELECT COUNT(*) FROM completion_logs WHERE sync_status != 'SYNCED')"
    )
    suspend fun countUnsynced(): Int

    @Query(
        "SELECT (SELECT COUNT(*) FROM tracker_categories WHERE sync_status = :status) + " +
            "(SELECT COUNT(*) FROM tracker_items WHERE sync_status = :status) + " +
            "(SELECT COUNT(*) FROM completion_logs WHERE sync_status = :status)"
    )
    fun observeCount(status: SyncStatus): Flow<Int>

    // --- Categories ---

    @Query("SELECT * FROM tracker_categories WHERE id = :id")
    suspend fun getCategory(id: String): TrackerCategory?

    @Query("SELECT * FROM tracker_categories")
    suspend fun getAllCategories(): List<TrackerCategory>

    @Query("SELECT * FROM tracker_categories WHERE sync_status = 'PENDING' ORDER BY id")
    suspend fun getPendingCategories(): List<TrackerCategory>

    @Upsert
    suspend fun upsertCategories(rows: List<TrackerCategory>)

    /** Skips the row if it was edited again after the pushed snapshot was taken. */
    @Query(
        "UPDATE tracker_categories SET sync_status = :status " +
            "WHERE id = :id AND updated_at = :pushedVersion AND sync_status = 'PENDING'"
    )
    suspend fun setCategoryStatus(id: String, pushedVersion: Long, status: SyncStatus): Int

    @Query("DELETE FROM tracker_categories WHERE id = :id")
    suspend fun hardDeleteCategory(id: String)

    // --- Trackers ---

    @Query("SELECT * FROM tracker_items WHERE id = :id")
    suspend fun getItem(id: String): TrackerItem?

    @Query("SELECT * FROM tracker_items")
    suspend fun getAllItems(): List<TrackerItem>

    @Query("SELECT * FROM tracker_items WHERE sync_status = 'PENDING' ORDER BY id")
    suspend fun getPendingItems(): List<TrackerItem>

    @Query("SELECT * FROM tracker_items WHERE category_id = :categoryId AND deleted_at IS NULL")
    suspend fun getItemsIn(categoryId: String): List<TrackerItem>

    @Query("SELECT * FROM tracker_items WHERE category_id IS NULL")
    suspend fun getItemsWithoutCategory(): List<TrackerItem>

    @Upsert
    suspend fun upsertItems(rows: List<TrackerItem>)

    /** Skips the row if it was edited again after the pushed snapshot was taken. */
    @Query(
        "UPDATE tracker_items SET sync_status = :status " +
            "WHERE id = :id AND updated_at = :pushedVersion AND sync_status = 'PENDING'"
    )
    suspend fun setItemStatus(id: String, pushedVersion: Long, status: SyncStatus): Int

    @Query("UPDATE tracker_items SET category_id = :to WHERE category_id = :from")
    suspend fun repointItems(from: String, to: String)

    @Query("DELETE FROM tracker_items WHERE id = :id")
    suspend fun hardDeleteItem(id: String)

    /**
     * Makes `last_completed_at` the greatest live log again. A tracker that has no
     * log rows at all keeps what it had: that is a server value whose history has
     * not arrived, not a tracker that was never logged.
     */
    @Query(
        "UPDATE tracker_items SET last_completed_at = " +
            "(SELECT MAX(completed_at) FROM completion_logs WHERE tracker_item_id = :itemId AND deleted_at IS NULL) " +
            "WHERE id = :itemId AND EXISTS (SELECT 1 FROM completion_logs WHERE tracker_item_id = :itemId)"
    )
    suspend fun recomputeLastCompleted(itemId: String)

    // --- Logs ---

    @Query("SELECT * FROM completion_logs WHERE id = :id")
    suspend fun getLog(id: String): CompletionLog?

    @Query("SELECT * FROM completion_logs WHERE tracker_item_id = :itemId")
    suspend fun getLogsOf(itemId: String): List<CompletionLog>

    @Query("SELECT * FROM completion_logs")
    suspend fun getAllLogs(): List<CompletionLog>

    @Query("SELECT * FROM completion_logs WHERE sync_status = 'PENDING' ORDER BY id")
    suspend fun getPendingLogs(): List<CompletionLog>

    @Query("SELECT COUNT(*) FROM completion_logs WHERE tracker_item_id = :itemId AND deleted_at IS NULL")
    suspend fun countLiveLogs(itemId: String): Int

    @Upsert
    suspend fun upsertLogs(rows: List<CompletionLog>)

    /** Skips the row if it was edited again after the pushed snapshot was taken. */
    @Query(
        "UPDATE completion_logs SET sync_status = :status " +
            "WHERE id = :id AND updated_at = :pushedVersion AND sync_status = 'PENDING'"
    )
    suspend fun setLogStatus(id: String, pushedVersion: Long, status: SyncStatus): Int

    @Query("DELETE FROM completion_logs WHERE id = :id")
    suspend fun hardDeleteLog(id: String)

    // --- Whole database ---

    @Query("UPDATE tracker_categories SET sync_status = 'PENDING' WHERE sync_status != 'PENDING' AND (:all OR sync_status = 'REJECTED')")
    suspend fun requeueCategories(all: Boolean)

    @Query("UPDATE tracker_items SET sync_status = 'PENDING' WHERE sync_status != 'PENDING' AND (:all OR sync_status = 'REJECTED')")
    suspend fun requeueItems(all: Boolean)

    @Query("UPDATE completion_logs SET sync_status = 'PENDING' WHERE sync_status != 'PENDING' AND (:all OR sync_status = 'REJECTED')")
    suspend fun requeueLogs(all: Boolean)

    @Query("DELETE FROM completion_logs")
    suspend fun deleteAllLogs()

    @Query("DELETE FROM tracker_items")
    suspend fun deleteAllItems()

    @Query("DELETE FROM tracker_categories")
    suspend fun deleteAllCategories()
}
