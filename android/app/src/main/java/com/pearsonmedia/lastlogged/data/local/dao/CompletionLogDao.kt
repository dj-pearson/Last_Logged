package com.pearsonmedia.lastlogged.data.local.dao

import androidx.room.Dao
import androidx.room.Query
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import kotlinx.coroutines.flow.Flow

data class LogTotals(val total: Int, val firstAt: Long?, val lastAt: Long?)

/** Screen-facing reads. Deleted rows are hidden here; writes go through `TrackerRepository`. */
@Dao
interface CompletionLogDao {

    @Query("SELECT * FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL ORDER BY completed_at DESC")
    fun getLogsForTracker(trackerItemId: String): Flow<List<CompletionLog>>

    @Query("SELECT * FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL ORDER BY completed_at DESC LIMIT :limit")
    fun getLogsForTrackerLimited(trackerItemId: String, limit: Int): Flow<List<CompletionLog>>

    @Query(
        "SELECT COUNT(*) AS total, MIN(completed_at) AS firstAt, MAX(completed_at) AS lastAt " +
            "FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL"
    )
    fun observeTotals(trackerItemId: String): Flow<LogTotals>

    /**
     * How many of the newest entries follow each other with no gap longer than
     * [maxGapMs]. Counts everything from the last entry that came after a longer gap.
     * No window functions: SQLite has them only from Android 11.
     */
    @Query(
        "SELECT COUNT(*) FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL " +
            "AND completed_at >= COALESCE((" +
            "SELECT MAX(log.completed_at) FROM completion_logs log " +
            "WHERE log.tracker_item_id = :trackerItemId AND log.deleted_at IS NULL AND log.completed_at - (" +
            "SELECT MAX(earlier.completed_at) FROM completion_logs earlier " +
            "WHERE earlier.tracker_item_id = :trackerItemId AND earlier.deleted_at IS NULL " +
            "AND earlier.completed_at < log.completed_at) > :maxGapMs" +
            "), completed_at)"
    )
    fun observeStreak(trackerItemId: String, maxGapMs: Long): Flow<Int>

    @Query("SELECT * FROM completion_logs WHERE id = :id AND deleted_at IS NULL")
    suspend fun getLogById(id: String): CompletionLog?

    @Query("SELECT COUNT(*) FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL")
    suspend fun getLogCountForTracker(trackerItemId: String): Int

    /** Live entries of active trackers beyond the newest [limit] of each. */
    @Query(
        "SELECT COALESCE(SUM(MAX(entries - :limit, 0)), 0) FROM (" +
            "SELECT COUNT(*) AS entries FROM completion_logs log " +
            "JOIN tracker_items item ON item.id = log.tracker_item_id " +
            "WHERE log.deleted_at IS NULL AND item.deleted_at IS NULL AND item.is_archived = 0 " +
            "GROUP BY log.tracker_item_id)"
    )
    suspend fun countLogsBeyond(limit: Int): Int

    /** One-shot snapshot for data export. */
    @Query("SELECT * FROM completion_logs WHERE deleted_at IS NULL ORDER BY completed_at DESC")
    suspend fun getAllLogsOnce(): List<CompletionLog>
}
