package com.pearsonmedia.lastlogged.data.local.dao

import androidx.room.Dao
import androidx.room.Query
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import kotlinx.coroutines.flow.Flow

/** Screen-facing reads. Deleted rows are hidden here; writes go through `TrackerRepository`. */
@Dao
interface TrackerCategoryDao {

    @Query("SELECT * FROM tracker_categories WHERE deleted_at IS NULL ORDER BY sort_order ASC")
    fun getAllCategories(): Flow<List<TrackerCategory>>

    @Query("SELECT * FROM tracker_categories WHERE id = :id AND deleted_at IS NULL")
    suspend fun getCategoryById(id: String): TrackerCategory?

    @Query("SELECT COUNT(*) FROM tracker_categories WHERE deleted_at IS NULL")
    suspend fun getCategoryCount(): Int

    /** One-shot snapshot for data export. */
    @Query("SELECT * FROM tracker_categories WHERE deleted_at IS NULL ORDER BY sort_order ASC")
    suspend fun getAllCategoriesOnce(): List<TrackerCategory>
}
