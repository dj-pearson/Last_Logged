package com.pearsonmedia.lastlogged.data.local.entity

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey

@Entity(
    tableName = "completion_logs",
    foreignKeys = [
        ForeignKey(
            entity = TrackerItem::class,
            parentColumns = ["id"],
            childColumns = ["tracker_item_id"],
            onDelete = ForeignKey.CASCADE
        )
    ],
    // Both columns: history, totals and the streak all read one tracker by time.
    indices = [Index("tracker_item_id", "completed_at")]
)
data class CompletionLog(
    @PrimaryKey
    val id: String,

    @ColumnInfo(name = "tracker_item_id")
    val trackerItemId: String,

    @ColumnInfo(name = "completed_at")
    val completedAt: Long = System.currentTimeMillis(),

    val notes: String? = null,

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
