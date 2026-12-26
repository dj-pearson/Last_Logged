package com.pearsonmedia.lastlogged.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.AppFixture
import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.repository.DefaultCategories
import com.pearsonmedia.lastlogged.data.repository.TrackerLimitException
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.service.WidgetUpdater
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import io.mockk.clearMocks
import io.mockk.mockk
import io.mockk.coVerify
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** History, archive, order and categories, on real Room. */
@RunWith(AndroidJUnit4::class)
class TrackerRepositoryEditsTest {

    private val app = AppFixture()
    private val widget = mockk<WidgetUpdater>(relaxed = true)
    private var changes = 0
    private val repository = TrackerRepository(app.db, widget, app.plan, app.events) { changes++ }
    private val day = AppFixture.DAY
    private val now = System.currentTimeMillis() - 1_000

    @After
    fun tearDown() = app.close()

    private suspend fun lastCompleted(id: String) = repository.getItemById(id)!!.lastCompletedAt

    /** [edit] must reach the sync and the widget. */
    private suspend fun <T> assertAnnounced(edit: suspend () -> T): T {
        changes = 0
        clearMocks(widget, answers = false)
        val result = edit()
        assertEquals("one sync request", 1, changes)
        coVerify(exactly = 1) { widget.refresh() }
        return result
    }

    @Test
    fun `editing and deleting entries recomputes the last completion`() = runBlocking {
        val item = repository.createItem("Filter", null, 30, "fan.fill")
        val older = repository.logCompletionAt(item.id, now - 10 * day)
        val newer = repository.logCompletionAt(item.id, now - 2 * day, "Brand X")
        assertEquals(newer.completedAt, lastCompleted(item.id))

        // The newest entry moves behind the other one.
        assertAnnounced { repository.updateLog(newer.id, now - 20 * day, "Brand Y") }
        assertEquals(older.completedAt, lastCompleted(item.id))
        val edited = repository.getLogsForTracker(item.id).first().single { it.id == newer.id }
        assertEquals("Brand Y", edited.notes)
        assertEquals(SyncStatus.PENDING, edited.syncStatus)
        assertTrue(edited.updatedAt > newer.updatedAt)

        assertAnnounced { repository.deleteLog(older.id) }
        assertEquals(now - 20 * day, lastCompleted(item.id))
        assertAnnounced { repository.restoreLog(older.id) }
        assertEquals(older.completedAt, lastCompleted(item.id))
        assertEquals(2, repository.getLogCountForTracker(item.id))
        assertThrows(Exception::class.java) {
            runBlocking { repository.updateLog(older.id, System.currentTimeMillis() + 2 * day, null) }
        }
        assertEquals("nothing was half saved", older.completedAt, lastCompleted(item.id))
    }

    @Test
    fun `an entry from a fast clock can be given a note, but not another future time`() = runBlocking {
        val item = repository.createItem("Filter", null, 30, "fan.fill")
        val log = repository.logCompletion(item.id)
        val ahead = System.currentTimeMillis() + day
        app.db.syncDao().upsertLogs(listOf(log.copy(completedAt = ahead)))
        repository.updateLog(log.id, ahead, "Brand X")
        assertEquals("Brand X", app.db.syncDao().getLog(log.id)!!.notes)
        assertThrows(Exception::class.java) { runBlocking { repository.updateLog(log.id, ahead + 1, null) } }
        Unit
    }

    @Test
    fun `a tracker saved with a category deleted meanwhile lands in General`() = runBlocking {
        val (first, second) = repository.getAllCategories().first()
        val item = repository.createItem("Filter", first.id, 30, "fan.fill")
        repository.deleteCategory(first.id, second.id)
        repository.updateItem(repository.getItemById(item.id)!!.copy(name = "Filters", categoryId = first.id))
        val saved = repository.getItemById(item.id)!!
        assertEquals("Filters", saved.name)
        assertEquals(DefaultCategories.GENERAL, repository.getCategoryById(saved.categoryId!!)?.name)
    }

    @Test
    fun `an archived tracker comes back with its history, or goes for good`() = runBlocking {
        val item = repository.createItem("Filter", null, 30, "fan.fill")
        repository.logCompletionAt(item.id, now - 2 * day)
        assertAnnounced { repository.archiveItem(item.id) }
        assertEquals(listOf(item.id), repository.getArchivedItems().first().map { it.id })
        assertTrue(repository.getActiveItems().first().isEmpty())

        assertAnnounced { repository.unarchiveItem(item.id) }
        assertEquals(1, repository.getLogCountForTracker(item.id))
        assertTrue(repository.getArchivedItems().first().isEmpty())

        repository.archiveItem(item.id)
        assertAnnounced { repository.deleteItem(item.id) }
        assertTrue(repository.getArchivedItems().first().isEmpty())
        assertEquals(0, repository.getLogCountForTracker(item.id))
    }

    @Test
    fun `restoring needs room, taking back an archive doesn't`() = runBlocking {
        val item = repository.createItem("First", null, 30, "fan.fill")
        repository.archiveItem(item.id)
        repeat(5) { repository.createItem("Tracker $it", null, 30, "fan.fill") }
        assertThrows(TrackerLimitException::class.java) { runBlocking { repository.unarchiveItem(item.id) } }
        repository.unarchiveItem(item.id, isUndo = true)
        assertEquals(6, repository.getActiveItemCount())
    }

    @Test
    fun `new trackers go last and a new order sticks`() = runBlocking {
        app.plan.updateTier(SubscriptionTier.PREMIUM)
        val items = List(4) { repository.createItem("Tracker $it", null, 30, "fan.fill") }
        suspend fun names() = repository.getActiveItems().first().sortedBy { it.sortOrder }.map { it.name.last() }.joinToString("")
        assertEquals("0123", names())
        assertAnnounced { repository.reorderItems(listOf(3, 1, 0, 2).map { items[it].id }) }
        assertEquals("3102", names())
        repository.createItem("Tracker 4", null, 30, "fan.fill")
        assertEquals("31024", names())
        repository.updateItem(items[1].copy(name = "Tracker 9"))
        assertEquals("only the name changed", 30, repository.getItemById(items[1].id)!!.reminderIntervalDays)
    }

    @Test
    fun `categories can be added, renamed, sorted and removed without losing trackers`() = runBlocking {
        val garden = assertNotNullAnd(assertAnnounced { repository.createCategory("Garden", "leaf.fill", "#1A8A7A") })
        assertNull("names are unique, whatever the case", repository.createCategory("garden", "leaf.fill", "#1A8A7A"))
        assertFalse(repository.updateCategory(garden.id, "Car Care", "leaf.fill", "#1A8A7A"))
        assertTrue(repository.updateCategory(garden.id, "Yard", "leaf.fill", "#E0699F"))

        val item = repository.createItem("Mow", garden.id, 7, "leaf.fill")
        val archived = repository.createItem("Rake", garden.id, 7, "leaf.fill")
        repository.archiveItem(archived.id)

        val order = repository.getAllCategories().first().sortedBy { it.sortOrder }.map { it.id }
        assertEquals("a new one goes last", garden.id, order.last())
        assertAnnounced { repository.reorderCategories(listOf(garden.id) + order.dropLast(1)) }
        val sorted = repository.getAllCategories().first().sortedBy { it.sortOrder }
        assertEquals("Yard", sorted.first().name)

        assertAnnounced { repository.deleteCategory(garden.id, moveTrackersTo = sorted[1].id) }
        assertEquals(sorted[1].id, repository.getItemById(item.id)!!.categoryId)
        assertEquals(sorted[1].id, repository.getItemById(archived.id)!!.categoryId)
        assertTrue(repository.getAllCategories().first().none { it.id == garden.id })
    }

    @Test
    fun `clearing puts the starter categories back`() = runBlocking {
        val item = repository.createItem("Filter", null, 30, "fan.fill")
        repository.logCompletion(item.id)
        repository.createCategory("Garden", "leaf.fill", "#1A8A7A")
        repository.clearAllData()
        assertEquals(0, repository.getActiveItemCount())
        assertEquals(0, repository.getLogCountForTracker(item.id))
        val names = repository.getAllCategories().first().map { it.name }.toSet() - DefaultCategories.GENERAL
        assertEquals(CategoryTemplates.defaultCategories.map { it.name }.toSet(), names)
    }

    @Test
    fun `each tracker and each log is announced once`() = runBlocking {
        val item = repository.createItem("Filter", null, 30, "fan.fill")
        repository.logCompletion(item.id)
        repository.logCompletionAt(item.id, now - day)
        assertEquals(1 to 2, app.events.created to app.events.logged)
        // Edits, undo and restore aren't new.
        repository.updateItem(item.copy(name = "Air filter"))
        val log = repository.getLogsForTracker(item.id).first().first()
        repository.updateLog(log.id, log.completedAt, "note")
        repository.deleteLog(log.id)
        repository.restoreLog(log.id)
        repository.archiveItem(item.id)
        repository.unarchiveItem(item.id)
        repository.addTemplates(CategoryTemplates.all.take(3))
        assertEquals(4 to 2, app.events.created to app.events.logged)
    }

    private fun <T : Any> assertNotNullAnd(value: T?): T {
        assertNotNull(value)
        return value!!
    }
}
