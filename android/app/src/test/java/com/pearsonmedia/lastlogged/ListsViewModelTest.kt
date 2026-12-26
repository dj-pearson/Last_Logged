package com.pearsonmedia.lastlogged

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.ui.categories.CategoryDraft
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Archived trackers, categories and the history on the detail screen. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class ListsViewModelTest {

    private lateinit var app: AppFixture

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        app = AppFixture()
    }

    @After
    fun tearDown() {
        app.close()
        Dispatchers.resetMain()
    }

    private suspend fun <T> Flow<T>.await(match: (T) -> Boolean): T = withTimeout(5_000) { first(match) }

    @Test
    fun `restoring opens the plans when there's no room, and works after upgrading`() = runBlocking {
        val item = app.repository.createItem("First", null, 30, "fan.fill")
        app.repository.archiveItem(item.id)
        repeat(5) { app.repository.createItem("Tracker $it", null, 30, "fan.fill") }
        val viewModel = app.archived()
        assertEquals("First", viewModel.items.await { it?.size == 1 }!!.single().name)
        viewModel.restore(item)
        viewModel.limitReached.await { it }
        viewModel.onLimitShown()
        assertTrue("running into the limit isn't a fault", app.captured.isEmpty())

        app.plan.updateTier(SubscriptionTier.PREMIUM)
        viewModel.restore(item)
        assertEquals("First is back in your list", viewModel.message.await { it != null })
        viewModel.items.await { it?.isEmpty() == true }
        viewModel.onMessageShown()
        assertNull(viewModel.message.value)
    }

    @Test
    fun `deleting for good and failing both say so`() = runBlocking {
        val item = app.repository.createItem("First", null, 30, "fan.fill")
        app.repository.archiveItem(item.id)
        val viewModel = app.archived()
        viewModel.delete(item)
        assertEquals("First deleted", viewModel.message.await { it != null })
        assertNull(app.repository.observeItem(item.id).first())
        viewModel.onMessageShown()
        app.db.close()
        viewModel.restore(item)
        assertEquals(app.context.getString(R.string.error_restore_failed), viewModel.message.await { it != null })
        assertEquals("database", app.captured.single().first)
    }

    @Test
    fun `a category can't take a used name`() = runBlocking {
        val viewModel = app.categories()
        var saved = 0
        viewModel.rows.await { it != null }
        viewModel.save(CategoryDraft(null, " car care ", "car.fill", "#1A8A7A")) { saved++ }
        viewModel.nameTaken.await { it }
        assertEquals(0, saved)
        viewModel.onNameChanged()
        viewModel.save(CategoryDraft(null, "Garden", "leaf.fill", "#1A8A7A")) { saved++ }
        val garden = viewModel.rows.await { rows -> rows!!.any { it.category.name == "Garden" } }!!.last()
        assertEquals("Garden", garden.category.name)
        withTimeout(5_000) { while (saved == 0) delay(10) }

        app.repository.createItem("Mow", garden.category.id, 7, "leaf.fill")
        viewModel.rows.await { it!!.last().trackerCount == 1 }
        viewModel.move(garden.category, by = -1)
        val moved = viewModel.rows.await { it!!.last().category.name != "Garden" }!!
        assertEquals("Garden", moved[moved.size - 2].category.name)
        viewModel.delete(garden.category, moveTrackersTo = moved.last().category.id)
        viewModel.rows.await { rows -> rows!!.none { it.category.name == "Garden" } && rows.last().trackerCount == 1 }
        Unit
    }

    @Test
    fun `an entry can be edited and deleted, and the deletion undone`() = runBlocking {
        val item = app.seedHousehold().getValue("Haircut")
        val viewModel = app.detail(item.id)
        val logs = viewModel.uiState.await { it.logs.size == 3 }.logs
        viewModel.editEntry(logs[0], completedAt = null, notes = " Short sides ")
        val edited = viewModel.uiState.await { it.logs[0].notes != null }
        assertEquals("Short sides", edited.logs[0].notes)
        assertEquals("no new time keeps the old one", logs[0].completedAt, edited.logs[0].completedAt)

        viewModel.deleteEntry(logs[0])
        viewModel.uiState.await { it.logs.size == 2 && it.stats.total == 2 && it.item?.lastCompletedAt == logs[1].completedAt }
        val offer = viewModel.undoOffer.await { it != null }!!
        assertEquals("Entry deleted", offer.message)
        assertFalse(offer.isLog)
        viewModel.undo()
        viewModel.uiState.await { it.logs.size == 3 && it.item?.lastCompletedAt == logs[0].completedAt }
        Unit
    }

    @Test
    fun `an archived tracker can be restored from its own screen`() = runBlocking {
        val item = app.repository.createItem("Filter", null, 30, "fan.fill")
        val viewModel = app.detail(item.id)
        viewModel.uiState.await { it.item != null }
        viewModel.archive()
        viewModel.uiState.await { it.item?.isArchived == true }
        repeat(5) { app.repository.createItem("Tracker $it", null, 30, "fan.fill") }
        viewModel.restore()
        viewModel.limitReached.await { it }
        app.plan.updateTier(SubscriptionTier.PREMIUM)
        viewModel.restore()
        viewModel.uiState.await { it.item?.isArchived == false }
        Unit
    }

    @Test
    fun `a database that can't be read is a failure, not a missing tracker`() = runBlocking {
        app.db.close()
        val state = app.detail("any").uiState.await { !it.isLoading }
        assertTrue(state.failed)
        assertFalse(state.isMissing)
        assertEquals("database", app.captured.single().first)
    }
}
