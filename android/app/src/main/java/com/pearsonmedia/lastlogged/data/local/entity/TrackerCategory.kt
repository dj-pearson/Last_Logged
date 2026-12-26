package com.pearsonmedia.lastlogged.data.local.entity

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "tracker_categories")
data class TrackerCategory(
    @PrimaryKey
    val id: String,

    val name: String,

    /** An SF Symbol name, because iOS draws it as is. See `TrackerIcons`. */
    @ColumnInfo(name = "icon_name")
    val iconName: String = "checkmark.circle",

    @ColumnInfo(name = "color_hex")
    val colorHex: String = "#1A8A7A",

    @ColumnInfo(name = "sort_order")
    val sortOrder: Int = 0,

    @ColumnInfo(name = "is_default")
    val isDefault: Boolean = false,

    @ColumnInfo(name = "created_at")
    val createdAt: Long = System.currentTimeMillis(),

    /** When the user made the edit. `client_updated_at` on the server. */
    @ColumnInfo(name = "updated_at")
    val updatedAt: Long = System.currentTimeMillis(),

    /** Tombstone: a deleted row stays until the server has been told. */
    @ColumnInfo(name = "deleted_at")
    val deletedAt: Long? = null,

    @ColumnInfo(name = "sync_status")
    val syncStatus: SyncStatus = SyncStatus.PENDING
)
