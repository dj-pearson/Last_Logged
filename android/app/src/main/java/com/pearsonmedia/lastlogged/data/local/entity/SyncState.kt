package com.pearsonmedia.lastlogged.data.local.entity

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

enum class SyncStatus {
    /** The server has this version. */
    SYNCED,

    /** Changed locally; goes out with the next push. */
    PENDING,

    /**
     * The server refused this version (bad value, not permitted). It is not sent
     * again until the user edits the row or taps Retry.
     */
    REJECTED
}

/**
 * Who this database belongs to and how far it has synced. A single row, kept in
 * the database rather than in preferences so it can never outlive the data it
 * describes.
 */
@Entity(tableName = "sync_state")
data class SyncState(
    @PrimaryKey
    val id: Int = 0,

    /** Supabase auth id of the account that owns every row here. Null while anonymous. */
    @ColumnInfo(name = "owner_auth_id")
    val ownerAuthId: String? = null,

    /** `public.users.id` for [ownerAuthId]; every synced row carries it. */
    @ColumnInfo(name = "remote_user_id")
    val remoteUserId: String? = null,

    /** Greatest server `updated_at` received, verbatim. Null until the first full pass. */
    val cursor: String? = null,

    @ColumnInfo(name = "last_synced_at")
    val lastSyncedAt: Long? = null
)
