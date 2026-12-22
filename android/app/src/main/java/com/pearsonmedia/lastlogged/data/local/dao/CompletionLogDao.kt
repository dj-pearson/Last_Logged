package com.pearsonmedia.lastlogged.data.local.dao

import androidx.room.Dao
import androidx.room.Query
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import kotlinx.coroutines.flow.Flow

/** Screen-facing reads. Deleted rows are hidden here; writes go through `TrackerRepository`. */
@Dao
interface CompletionLogDao {

    @Query("SELECT * FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL ORDER BY completed_at DESC")
    fun getLogsForTracker(trackerItemId: String): Flow<List<CompletionLog>>

    @Query("SELECT * FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL ORDER BY completed_at DESC LIMIT :limit")
    fun getLogsForTrackerLimited(trackerItemId: String, limit: Int): Flow<List<CompletionLog>>

    @Query("SELECT * FROM completion_logs WHERE id = :id AND deleted_at IS NULL")
    suspend fun getLogById(id: String): CompletionLog?

    @Query("SELECT COUNT(*) FROM completion_logs WHERE tracker_item_id = :trackerItemId AND deleted_at IS NULL")
    suspend fun getLogCountForTracker(trackerItemId: String): Int

    /** One-shot snapshot for data export. */
    @Query("SELECT * FROM completion_logs WHERE deleted_at IS NULL ORDER BY completed_at DESC")
    suspend fun getAllLogsOnce(): List<CompletionLog>
}
