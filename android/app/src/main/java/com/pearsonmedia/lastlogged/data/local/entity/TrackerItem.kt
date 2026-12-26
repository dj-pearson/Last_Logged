package com.pearsonmedia.lastlogged.data.local.entity

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "tracker_items")
data class TrackerItem(
    @PrimaryKey
    val id: String,

    val name: String,

    /**
     * The server requires a category. This stays nullable locally so a row from
     * an older install still opens; `SyncEngine` files it before the first push.
     */
    @ColumnInfo(name = "category_id")
    val categoryId: String? = null,

    /** Null means the user wants no reminder. */
    @ColumnInfo(name = "reminder_interval_days")
    val reminderIntervalDays: Int? = 30,

    /** Always the greatest `completed_at` of the tracker's live logs. */
    @ColumnInfo(name = "last_completed_at")
    val lastCompletedAt: Long? = null,

    @ColumnInfo(name = "created_at")
    val createdAt: Long = System.currentTimeMillis(),

    @ColumnInfo(name = "sort_order")
    val sortOrder: Int = 0,

    /** An SF Symbol name, because iOS draws it as is. See `TrackerIcons`. */
    @ColumnInfo(name = "icon_name")
    val iconName: String = "checkmark.circle",

    @ColumnInfo(name = "is_archived")
    val isArchived: Boolean = false,

    @ColumnInfo(name = "sync_status")
    val syncStatus: SyncStatus = SyncStatus.PENDING,

    /** When the user made the edit. `client_updated_at` on the server. */
    @ColumnInfo(name = "updated_at")
    val updatedAt: Long = System.currentTimeMillis(),

    /** Tombstone: a deleted row stays until the server has been told. */
    @ColumnInfo(name = "deleted_at")
    val deletedAt: Long? = null
)
