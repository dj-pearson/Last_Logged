package com.pearsonmedia.lastlogged.sync

import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.sync.CompletionLogRow
import com.pearsonmedia.lastlogged.data.sync.SyncJson
import com.pearsonmedia.lastlogged.data.sync.SyncTables
import com.pearsonmedia.lastlogged.data.sync.TrackerCategoryRow
import com.pearsonmedia.lastlogged.data.sync.TrackerItemRow
import com.pearsonmedia.lastlogged.data.sync.toEntity
import com.pearsonmedia.lastlogged.data.sync.toRow
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the app sends, checked against supabase/migrations. */
class WireFormatTest {

    private val category = TrackerCategory(id = "c", name = "Home", createdAt = 1_000, updatedAt = 2_000)
    private val item = TrackerItem(
        id = "i", name = "Filter", categoryId = "c", reminderIntervalDays = null, createdAt = 1_000, updatedAt = 2_001
    )
    private val log = CompletionLog(id = "l", trackerItemId = "i", completedAt = 5, createdAt = 6, updatedAt = 7)

    private val categoryJson =
        SyncJson.encodeToJsonElement(TrackerCategoryRow.serializer(), category.toRow("u")).jsonObject
    private val itemJson = SyncJson.encodeToJsonElement(TrackerItemRow.serializer(), item.toRow("u")).jsonObject
    private val logJson = SyncJson.encodeToJsonElement(CompletionLogRow.serializer(), log.toRow("u")).jsonObject

    private fun checkAgainstSchema(table: String, json: JsonObject) {
        val columns = MigrationColumns.of(table)
        assertEquals("unknown columns in $table", emptySet<String>(), json.keys - columns.keys)
        for (column in columns.values.filter { it.notNull }) {
            val value = json[column.name]
            assertTrue(
                "$table.${column.name} is NOT NULL but sent as $value",
                if (column.name in json) value !is JsonNull else column.hasDefault
            )
        }
        assertTrue("$table must name its owner", "user_id" in json)
        assertTrue("the server owns updated_at", "updated_at" !in json)
    }

    @Test
    fun `categories match the schema`() = checkAgainstSchema(SyncTables.CATEGORIES, categoryJson)

    @Test
    fun `trackers match the schema`() = checkAgainstSchema(SyncTables.TRACKERS, itemJson)

    @Test
    fun `logs match the schema`() = checkAgainstSchema(SyncTables.LOGS, logJson)

    @Test
    fun `nulls are sent explicitly so they can clear a value`() {
        for (key in listOf("reminder_interval_days", "last_completed_at", "deleted_at")) {
            assertEquals(key, JsonNull, itemJson[key])
        }
        assertEquals(JsonNull, logJson["notes"])
        assertEquals(JsonNull, logJson["deleted_at"])
        assertEquals(JsonNull, categoryJson["deleted_at"])
        assertTrue(MigrationColumns.of(SyncTables.TRACKERS).getValue("reminder_interval_days").notNull.not())
    }

    @Test
    fun `edit time is sent as client_updated_at in UTC`() {
        assertEquals("1970-01-01T00:00:02.001Z", itemJson.text("client_updated_at"))
    }

    @Test
    fun `reads what PostgREST returns, including columns it doesn't know`() {
        val row = SyncJson.decodeFromString(
            TrackerItemRow.serializer(),
            """{"id":"i","user_id":"u","name":"Filter","category_id":"c","reminder_interval_days":null,
               "last_completed_at":"2026-03-24T10:00:00+00:00","created_at":"2026-01-01T00:00:00.123456+00:00",
               "sort_order":2,"icon_name":"air","is_archived":true,"sync_status":"synced",
               "updated_at":"2026-04-01T00:00:00.5+00:00","client_updated_at":"2026-03-31T00:00:00.25+00:00",
               "deleted_at":null}"""
        ).toEntity()
        assertEquals(null, row.reminderIntervalDays)
        assertEquals(1_774_346_400_000, row.lastCompletedAt)
        assertEquals(1_767_225_600_123, row.createdAt)
        assertEquals(1_774_915_200_250, row.updatedAt)
        assertTrue(row.isArchived)
    }
}
