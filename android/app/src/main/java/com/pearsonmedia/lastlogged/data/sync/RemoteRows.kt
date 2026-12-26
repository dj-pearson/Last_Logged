package com.pearsonmedia.lastlogged.data.sync

import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.time.Instant
import java.time.OffsetDateTime

/** Tables that sync, in the order they're pulled and pushed. */
object SyncTables {
    const val CATEGORIES = "tracker_categories"
    const val TRACKERS = "tracker_items"
    const val LOGS = "completion_logs"
}

/**
 * Unknown columns are ignored so the server can add some. Nulls are written out,
 * because PostgREST leaves a column alone when its key is missing. Defaults are
 * not, which is what keeps the server-owned `updated_at` out of every push.
 */
internal val SyncJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = true
    encodeDefaults = false
}

/** What every synced row has. [updatedAt] is the server's clock and is only ever read. */
interface RemoteRow {
    val id: String
    val clientUpdatedAt: String?
    val updatedAt: String?

    /** The edit time conflicts are decided by. */
    val editedAt: Long get() = (clientUpdatedAt ?: updatedAt)?.let(::parseTimestamp) ?: 0L
}

@Serializable
data class TrackerCategoryRow(
    override val id: String,
    @SerialName("user_id") val userId: String,
    val name: String,
    @SerialName("icon_name") val iconName: String,
    @SerialName("color_hex") val colorHex: String,
    @SerialName("sort_order") val sortOrder: Int,
    @SerialName("is_default") val isDefault: Boolean,
    @SerialName("created_at") val createdAt: String,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault
    @SerialName("client_updated_at") override val clientUpdatedAt: String? = null,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault
    @SerialName("deleted_at") val deletedAt: String? = null,
    @SerialName("updated_at") override val updatedAt: String? = null
) : RemoteRow

@Serializable
data class TrackerItemRow(
    override val id: String,
    @SerialName("user_id") val userId: String,
    val name: String,
    @SerialName("category_id") val categoryId: String,
    @SerialName("reminder_interval_days") val reminderIntervalDays: Int?,
    @SerialName("last_completed_at") val lastCompletedAt: String?,
    @SerialName("created_at") val createdAt: String,
    @SerialName("sort_order") val sortOrder: Int,
    @SerialName("icon_name") val iconName: String,
    @SerialName("is_archived") val isArchived: Boolean,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault
    @SerialName("client_updated_at") override val clientUpdatedAt: String? = null,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault
    @SerialName("deleted_at") val deletedAt: String? = null,
    @SerialName("updated_at") override val updatedAt: String? = null
) : RemoteRow

@Serializable
data class CompletionLogRow(
    override val id: String,
    @SerialName("user_id") val userId: String,
    @SerialName("tracker_item_id") val trackerItemId: String,
    @SerialName("completed_at") val completedAt: String,
    val notes: String?,
    @SerialName("created_at") val createdAt: String,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault
    @SerialName("client_updated_at") override val clientUpdatedAt: String? = null,
    @OptIn(ExperimentalSerializationApi::class)
    @EncodeDefault
    @SerialName("deleted_at") val deletedAt: String? = null,
    @SerialName("updated_at") override val updatedAt: String? = null
) : RemoteRow

/** The two columns paging needs, readable even when the rest of the row isn't. */
@Serializable
internal data class PageKeyRow(
    val id: String,
    @SerialName("updated_at") val updatedAt: String
)

// PostgREST writes "+00:00"; Instant.parse accepts that only on newer runtimes.
internal fun parseInstant(value: String): Instant = OffsetDateTime.parse(value).toInstant()

internal fun parseTimestamp(value: String): Long = parseInstant(value).toEpochMilli()

internal fun formatTimestamp(epochMillis: Long): String = Instant.ofEpochMilli(epochMillis).toString()

internal fun TrackerCategory.toRow(userId: String) = TrackerCategoryRow(
    id = id,
    userId = userId,
    name = name,
    iconName = TrackerIcons.symbolFor(iconName),
    colorHex = colorHex,
    sortOrder = sortOrder,
    isDefault = isDefault,
    createdAt = formatTimestamp(createdAt),
    clientUpdatedAt = formatTimestamp(updatedAt),
    deletedAt = deletedAt?.let(::formatTimestamp)
)

internal fun TrackerItem.toRow(userId: String) = TrackerItemRow(
    id = id,
    userId = userId,
    name = name,
    categoryId = requireNotNull(categoryId) { "tracker $id has no category" },
    reminderIntervalDays = reminderIntervalDays,
    lastCompletedAt = lastCompletedAt?.let(::formatTimestamp),
    createdAt = formatTimestamp(createdAt),
    sortOrder = sortOrder,
    iconName = TrackerIcons.symbolFor(iconName),
    isArchived = isArchived,
    clientUpdatedAt = formatTimestamp(updatedAt),
    deletedAt = deletedAt?.let(::formatTimestamp)
)

internal fun CompletionLog.toRow(userId: String) = CompletionLogRow(
    id = id,
    userId = userId,
    trackerItemId = trackerItemId,
    completedAt = formatTimestamp(completedAt),
    notes = notes,
    createdAt = formatTimestamp(createdAt),
    clientUpdatedAt = formatTimestamp(updatedAt),
    deletedAt = deletedAt?.let(::formatTimestamp)
)

internal fun TrackerCategoryRow.toEntity() = TrackerCategory(
    id = id,
    name = name,
    iconName = iconName,
    colorHex = colorHex,
    sortOrder = sortOrder,
    isDefault = isDefault,
    createdAt = parseTimestamp(createdAt),
    updatedAt = editedAt,
    deletedAt = deletedAt?.let(::parseTimestamp),
    syncStatus = SyncStatus.SYNCED
)

internal fun TrackerItemRow.toEntity() = TrackerItem(
    id = id,
    name = name,
    categoryId = categoryId,
    reminderIntervalDays = reminderIntervalDays,
    lastCompletedAt = lastCompletedAt?.let(::parseTimestamp),
    createdAt = parseTimestamp(createdAt),
    sortOrder = sortOrder,
    iconName = iconName,
    isArchived = isArchived,
    syncStatus = SyncStatus.SYNCED,
    updatedAt = editedAt,
    deletedAt = deletedAt?.let(::parseTimestamp)
)

internal fun CompletionLogRow.toEntity() = CompletionLog(
    id = id,
    trackerItemId = trackerItemId,
    completedAt = parseTimestamp(completedAt),
    notes = notes,
    createdAt = parseTimestamp(createdAt),
    updatedAt = editedAt,
    deletedAt = deletedAt?.let(::parseTimestamp),
    syncStatus = SyncStatus.SYNCED
)
