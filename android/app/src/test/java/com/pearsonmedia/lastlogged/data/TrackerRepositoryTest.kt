package com.pearsonmedia.lastlogged.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.local.entity.SyncState
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.sync.inMemoryDatabase
import io.mockk.mockk
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TrackerRepositoryTest {

    private val db = inMemoryDatabase()
    private var notified = 0
    private val repository = TrackerRepository(db, mockk(relaxed = true)) { notified++ }

    @After
    fun close() = db.close()

    private suspend fun assertNotifies(what: String, action: suspend () -> Unit) {
        val before = notified
        action()
        assertEquals("$what should request a sync once", before + 1, notified)
    }

    @Test
    fun `every kind of edit asks for a sync`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        assertEquals(1, notified)
        assertNotifies("edit") { repository.updateItem(item.copy(name = "Air filter")) }
        assertNotifies("log") { repository.logCompletion(item.id) }
        val log = repository.getLogsForTracker(item.id).first().single()
        assertNotifies("undo") { repository.deleteLog(log.id) }
        assertNotifies("archive") { repository.archiveItem(item.id) }
        assertNotifies("delete") { repository.deleteItem(item.id) }
        assertNotifies("clear") { repository.clearAllData() }
    }

    @Test
    fun `a tracker always has a category`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        val category = repository.getAllCategories().first().single()
        assertEquals("General", category.name)
        assertEquals(category.id, item.categoryId)
    }

    @Test
    fun `undo falls back to the log before it`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        repository.logCompletionAt(item.id, 100)
        val last = repository.logCompletionAt(item.id, 200)
        repository.deleteLog(last.id)
        assertEquals(100L, repository.getItemById(item.id)!!.lastCompletedAt)
        assertNotNull("kept as a tombstone", db.syncDao().getAllLogs().single { it.id == last.id }.deletedAt)
    }

    @Test
    fun `an edit is always newer than the version it replaces`() = runBlocking {
        val item = repository.createItem("Filter", null, 90, "air")
        repository.clock = { item.updatedAt - 60_000 } // the phone's clock went back
        repository.updateItem(item.copy(name = "Air filter"))
        val edited = repository.getItemById(item.id)!!
        assertTrue(edited.updatedAt > item.updatedAt)
        assertEquals(SyncStatus.PENDING, edited.syncStatus)
    }

    @Test
    fun `clearing leaves tombstones only when there is an account to tell`() = runBlocking {
        repository.createItem("Filter", null, 90, "air")
        repository.clearAllData()
        assertTrue(db.syncDao().getAllItems().isEmpty())

        val item = repository.createItem("Filter", null, 90, "air")
        db.syncDao().saveState(SyncState(ownerAuthId = "a"))
        repository.clearAllData()
        assertNull(repository.getItemById(item.id))
        assertNotNull(db.syncDao().getAllItems().single().deletedAt)
    }

    @Test
    fun `seeding categories twice adds nothing`() = runBlocking {
        val first = repository.seedDefaultCategories()
        assertEquals(first, repository.seedDefaultCategories())
        assertEquals(first.size, repository.getCategoryCount())
    }
}
