package com.pearsonmedia.lastlogged

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.ui.home.HomeData
import com.pearsonmedia.lastlogged.ui.home.HomeSort
import com.pearsonmedia.lastlogged.ui.home.HomeView
import com.pearsonmedia.lastlogged.ui.home.HomeViewModel
import io.mockk.every
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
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

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class HomeViewModelTest {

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

    private suspend fun HomeViewModel.awaitCount(count: Int) =
        data.await { it is HomeData.Ready && it.items.size == count } as HomeData.Ready

    @Test
    fun `add opens the paywall at the free limit and the form after upgrading`() = runBlocking {
        val viewModel = app.home()
        repeat(FreeTierLimits.MAX_TRACKERS - 1) { app.repository.createItem("Tracker $it", null, 30, "air") }
        viewModel.awaitCount(4)
        assertTrue(viewModel.canAddTracker())
        app.repository.createItem("Fifth", null, 30, "air")
        viewModel.awaitCount(5)
        assertFalse(viewModel.canAddTracker())
        app.plan.updateTier(SubscriptionTier.PREMIUM)
        assertTrue(viewModel.canAddTracker())

        // After a downgrade nothing is lost, but there's no room for more.
        app.repository.createItem("Sixth", null, 30, "air")
        app.plan.updateTier(SubscriptionTier.FREE)
        viewModel.awaitCount(6)
        assertFalse(viewModel.canAddTracker())
    }

    @Test
    fun `undo takes back a log, and a failed log says so and is reported`() = runBlocking {
        val viewModel = app.home()
        val item = app.repository.createItem("Filter", null, 30, "air")
        viewModel.logCompletion(item)
        assertTrue(viewModel.undoOffer.await { it != null }!!.isLog)
        viewModel.undo()
        app.repository.observeItem(item.id).await { it?.lastCompletedAt == null }
        assertNull(viewModel.undoOffer.value)

        viewModel.logCompletion(item, completedAt = System.currentTimeMillis() + 60_000)
        assertEquals(app.context.getString(R.string.error_log_failed), viewModel.error.await { it != null })
        assertNull(viewModel.undoOffer.value)
        assertEquals(listOf("database"), app.captured.map { it.first })
        viewModel.dismissError()
        assertNull(viewModel.error.value)
    }

    @Test
    fun `archiving can be undone, even with no room left on the free plan`() = runBlocking {
        val viewModel = app.home()
        val item = app.repository.createItem("First", null, 30, "air")
        viewModel.archiveItem(item)
        assertEquals("First archived", viewModel.undoOffer.await { it != null }!!.message)
        assertTrue(app.repository.getItemById(item.id)!!.isArchived)
        repeat(5) { app.repository.createItem("Tracker $it", null, 30, "air") }
        viewModel.undo()
        assertFalse(app.repository.observeItem(item.id).await { it?.isArchived == false }!!.isArchived)
    }

    @Test
    fun `an old message leaving the screen keeps the newer undo`() = runBlocking {
        val viewModel = app.home()
        val item = app.repository.createItem("Filter", null, 30, "air")
        viewModel.logCompletion(item)
        val first = viewModel.undoOffer.await { it != null }!!
        viewModel.archiveItem(item)
        val second = viewModel.undoOffer.await { it !== first }!!
        viewModel.onUndoExpired(first)
        assertEquals(second, viewModel.undoOffer.value)
        viewModel.onUndoExpired(second)
        assertNull(viewModel.undoOffer.value)
    }

    @Test
    fun `sort and filters are still there after a restart`() {
        val view = HomeView(HomeSort.NAME, overdueOnly = true, categoryId = "car")
        app.home().setView(view)
        val reopened = app.home()
        assertEquals(view, reopened.view.value)
        reopened.showOverdue()
        assertEquals(HomeView(HomeSort.NAME, overdueOnly = true), app.home().view.value)
        reopened.setView(HomeView())
        assertEquals(HomeView(), app.home().view.value)
    }

    @Test
    fun `moving a tracker keeps the new order`() = runBlocking {
        val viewModel = app.home()
        val items = List(3) { app.repository.createItem("Tracker $it", null, 30, "air") }
        viewModel.awaitCount(3)
        viewModel.move(items[2], by = -2)
        val names = viewModel.data.await { data ->
            data is HomeData.Ready && data.items.minByOrNull { it.sortOrder }?.name == "Tracker 2"
        } as HomeData.Ready
        assertEquals(listOf("Tracker 2", "Tracker 0", "Tracker 1"), names.items.sortedBy { it.sortOrder }.map { it.name })
    }

    @Test
    fun `a list that can't be read is an error, not an empty list`() = runBlocking {
        app.db.close()
        val viewModel = app.home()
        assertEquals(HomeData.Failed, viewModel.data.await { it != HomeData.Loading })
        assertEquals("database", app.captured.single().first)
    }

    @Test
    fun `notifications are explained once there is a reminder`() = runBlocking {
        every { app.notifications.shouldAskForPermission() } returns true
        val viewModel = app.home()
        app.repository.createItem("No reminder", null, null, "air")
        viewModel.awaitCount(1)
        assertFalse(viewModel.askForNotifications.value)
        app.repository.createItem("Reminder", null, 30, "air")
        viewModel.askForNotifications.await { it }
        viewModel.onNotificationsAnswered()
        assertFalse(viewModel.askForNotifications.await { !it })
    }
}
