package com.pearsonmedia.lastlogged.data.repository

import androidx.room.withTransaction
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import java.util.UUID

/** Creates categories the app supplies itself, never a second copy of one that exists. */
object DefaultCategories {

    /** Where trackers from old installs that had no category are filed. */
    const val GENERAL = "General"

    /** Adds any starter category that's missing and returns every live category id by name. */
    suspend fun seed(db: AppDatabase, now: Long = System.currentTimeMillis()): Map<String, String> =
        db.withTransaction {
            val live = db.syncDao().getAllCategories().filter { it.deletedAt == null }
            val missing = CategoryTemplates.defaultCategories.mapIndexedNotNull { index, template ->
                if (live.any { it.name.equals(template.name, ignoreCase = true) }) return@mapIndexedNotNull null
                TrackerCategory(
                    id = UUID.randomUUID().toString(),
                    name = template.name,
                    iconName = template.iconName,
                    colorHex = template.colorHex,
                    sortOrder = index,
                    isDefault = true,
                    createdAt = now,
                    updatedAt = now
                )
            }
            db.syncDao().upsertCategories(missing)
            (live + missing).associate { it.name to it.id }
        }

    /** The server and the export file both require a category on every tracker. */
    suspend fun fileUncategorized(db: AppDatabase, now: Long = System.currentTimeMillis()) = db.withTransaction {
        val items = db.syncDao().getItemsWithoutCategory()
        if (items.isEmpty()) return@withTransaction
        val general = generalCategoryId(db, now)
        db.syncDao().upsertItems(
            items.map {
                it.copy(
                    categoryId = general,
                    syncStatus = SyncStatus.PENDING,
                    updatedAt = maxOf(now, it.updatedAt + 1)
                )
            }
        )
    }

    /** The server refuses a tracker without a category, so this is the fallback. */
    suspend fun generalCategoryId(db: AppDatabase, now: Long = System.currentTimeMillis()): String =
        db.withTransaction {
            val live = db.syncDao().getAllCategories().filter { it.deletedAt == null }
            live.firstOrNull { it.name.equals(GENERAL, ignoreCase = true) }?.id
                ?: TrackerCategory(
                    id = UUID.randomUUID().toString(),
                    name = GENERAL,
                    sortOrder = (live.maxOfOrNull { it.sortOrder } ?: -1) + 1,
                    isDefault = true,
                    createdAt = now,
                    updatedAt = now
                ).also { db.syncDao().upsertCategories(listOf(it)) }.id
        }
}
