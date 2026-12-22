package com.pearsonmedia.lastlogged.data.local.dao

import androidx.room.Dao
import androidx.room.Query
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import kotlinx.coroutines.flow.Flow

/** Screen-facing reads. Deleted rows are hidden here; writes go through `TrackerRepository`. */
@Dao
interface TrackerItemDao {

    @Query("SELECT * FROM tracker_items WHERE is_archived = 0 AND deleted_at IS NULL ORDER BY sort_order ASC")
    fun getActiveItems(): Flow<List<TrackerItem>>

    @Query("SELECT * FROM tracker_items WHERE is_archived = 0 AND deleted_at IS NULL AND category_id = :categoryId ORDER BY sort_order ASC")
    fun getItemsByCategory(categoryId: String): Flow<List<TrackerItem>>

    @Query("SELECT * FROM tracker_items WHERE id = :id AND deleted_at IS NULL")
    suspend fun getItemById(id: String): TrackerItem?

    @Query("SELECT * FROM tracker_items WHERE id = :id AND deleted_at IS NULL")
    fun observeItem(id: String): Flow<TrackerItem?>

    @Query("SELECT * FROM tracker_items WHERE is_archived = 0 AND deleted_at IS NULL ORDER BY sort_order ASC")
    suspend fun getActiveItemsOnce(): List<TrackerItem>

    @Query("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM tracker_items WHERE deleted_at IS NULL")
    suspend fun nextSortOrder(): Int

    @Query("SELECT COUNT(*) FROM tracker_items WHERE is_archived = 0 AND deleted_at IS NULL")
    suspend fun getActiveItemCount(): Int

    /** One-shot snapshot for data export. Includes archived items — the user
     *  is entitled to everything the app stores, not just what is on screen. */
    @Query("SELECT * FROM tracker_items WHERE deleted_at IS NULL ORDER BY sort_order ASC")
    suspend fun getAllItemsOnce(): List<TrackerItem>
}
