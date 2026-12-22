package com.pearsonmedia.lastlogged.data

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.local.AppDatabase
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Builds the old database from its exported schema, then lets Room migrate and validate it. */
@RunWith(AndroidJUnit4::class)
class MigrationTest {

    private val context = ApplicationProvider.getApplicationContext<Context>()

    private fun createVersion(version: Int): SQLiteDatabase {
        val schema = Json.parseToJsonElement(
            File("schemas/${AppDatabase::class.java.name}/$version.json").readText()
        ).jsonObject.getValue("database").jsonObject
        val db = context.openOrCreateDatabase(NAME, Context.MODE_PRIVATE, null)
        schema.getValue("entities").jsonArray.map { it.jsonObject }.forEach { entity ->
            val table = entity.getValue("tableName").jsonPrimitive.content
            val statements = listOf(entity.getValue("createSql")) +
                entity["indices"]?.jsonArray.orEmpty().map { it.jsonObject.getValue("createSql") }
            statements.forEach { db.execSQL(it.jsonPrimitive.content.replace("\${TABLE_NAME}", table)) }
        }
        schema.getValue("setupQueries").jsonArray.forEach { db.execSQL(it.jsonPrimitive.content) }
        db.version = version
        return db
    }

    @Test
    fun `version 1 data survives and is queued for upload`() = runBlocking {
        createVersion(1).use { db ->
            db.execSQL(
                "INSERT INTO tracker_categories (id, name, icon_name, color_hex, sort_order, is_default) " +
                    "VALUES ('c', 'Home', 'home', '#1A8A7A', 3, 1)"
            )
            db.execSQL(
                "INSERT INTO tracker_items (id, name, category_id, reminder_interval_days, last_completed_at, " +
                    "created_at, sort_order, icon_name, is_archived, sync_status, updated_at) " +
                    "VALUES ('i', 'Filter', 'c', 90, 500, 100, 4, 'air', 1, 'SYNCED', 200)"
            )
            db.execSQL("INSERT INTO completion_logs (id, tracker_item_id, completed_at, notes) VALUES ('l', 'i', 500, 'x')")
        }

        val room = Room.databaseBuilder(context, AppDatabase::class.java, NAME)
            .addMigrations(*AppDatabase.MIGRATIONS)
            .allowMainThreadQueries()
            .build()
        try {
            val dao = room.syncDao()
            val item = dao.getAllItems().single()
            assertEquals("Filter", item.name)
            assertEquals(90, item.reminderIntervalDays)
            assertEquals(500L, item.lastCompletedAt)
            assertEquals(100L, item.createdAt)
            assertEquals(200L, item.updatedAt)
            assertTrue(item.isArchived)
            assertEquals(SyncStatus.PENDING, item.syncStatus)

            val log = dao.getAllLogs().single()
            assertEquals("x", log.notes)
            assertEquals(500L, log.updatedAt)
            assertEquals(SyncStatus.PENDING, log.syncStatus)
            assertNull(log.deletedAt)

            assertEquals("Home", dao.getAllCategories().single().name)
            assertNull(dao.getState())
        } finally {
            room.close()
            context.deleteDatabase(NAME)
        }
    }

    @Test
    fun `version 2 gets the index that serves history in date order`() = runBlocking {
        createVersion(2).close()
        val room = Room.databaseBuilder(context, AppDatabase::class.java, NAME)
            .addMigrations(*AppDatabase.MIGRATIONS)
            .allowMainThreadQueries()
            .build()
        try {
            val indexes = mutableListOf<String>()
            // Opening validates the whole schema against version 3.
            room.openHelper.writableDatabase
                .query("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'completion_logs'")
                .use { while (it.moveToNext()) indexes += it.getString(0) }
            assertTrue(indexes.toString(), "index_completion_logs_tracker_item_id_completed_at" in indexes)
            assertTrue(indexes.toString(), "index_completion_logs_tracker_item_id" !in indexes)
        } finally {
            room.close()
            context.deleteDatabase(NAME)
        }
    }

    private companion object {
        const val NAME = "migration-test.db"
    }
}
