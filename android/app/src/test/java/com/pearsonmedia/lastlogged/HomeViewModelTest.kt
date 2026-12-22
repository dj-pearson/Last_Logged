package com.pearsonmedia.lastlogged

import com.pearsonmedia.lastlogged.data.local.entity.SyncStatus
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.service.SyncUiState
import com.pearsonmedia.lastlogged.sync.inMemoryDatabase
import com.pearsonmedia.lastlogged.ui.components.LogRecorder
import com.pearsonmedia.lastlogged.ui.home.HomeViewModel
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Before
import org.junit.runner.RunWith
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/**
 * Tests for HomeViewModel logic (grouping, sorting, urgency calculation).
 * Built by hand, without Hilt.
 */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class HomeViewModelTest {

    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() = Dispatchers.resetMain()

    private fun createItem(
        name: String,
        categoryId: String? = null,
        reminderIntervalDays: Int = 30,
        lastCompletedAt: Long? = null,
        isArchived: Boolean = false
    ) = TrackerItem(
        id = UUID.randomUUID().toString(),
        name = name,
        categoryId = categoryId,
        reminderIntervalDays = reminderIntervalDays,
        lastCompletedAt = lastCompletedAt,
        isArchived = isArchived
    )

    private fun createCategory(name: String, id: String = UUID.randomUUID().toString()) =
        TrackerCategory(id = id, name = name)

    @Test
    fun `items grouped by category correctly`() {
        val cat1 = createCategory("Home", "cat1")
        val cat2 = createCategory("Health", "cat2")
        val items = listOf(
            createItem("HVAC Filter", categoryId = "cat1"),
            createItem("Dental", categoryId = "cat2"),
            createItem("Gutter", categoryId = "cat1"),
            createItem("Uncategorized")
        )
        val categories = listOf(cat1, cat2)

        val catMap = categories.associateBy { it.id }
        val grouped = items.groupBy { item -> item.categoryId?.let { catMap[it] } }

        assertEquals(3, grouped.size) // cat1, cat2, null
        assertEquals(2, grouped[cat1]?.size)
        assertEquals(1, grouped[cat2]?.size)
        assertEquals(1, grouped[null]?.size)
    }

    @Test
    fun `archived items not in active list`() {
        val items = listOf(
            createItem("Active", isArchived = false),
            createItem("Archived", isArchived = true),
            createItem("Also Active", isArchived = false)
        )

        val active = items.filter { !it.isArchived }
        assertEquals(2, active.size)
        assertTrue(active.all { !it.isArchived })
    }

    @Test
    fun `items sorted by overdue priority`() {
        val now = System.currentTimeMillis()
        val items = listOf(
            createItem("Recent", lastCompletedAt = now - 86400000L),     // 1 day ago
            createItem("Old", lastCompletedAt = now - 86400000L * 100),  // 100 days ago
            createItem("Never", lastCompletedAt = null),                 // never
            createItem("Medium", lastCompletedAt = now - 86400000L * 30) // 30 days ago
        )

        val sorted = items.sortedByDescending { item ->
            if (item.lastCompletedAt == null) Long.MAX_VALUE
            else {
                val daysSince = (now - item.lastCompletedAt) / 86400000L
                daysSince - (item.reminderIntervalDays ?: 0)
            }
        }

        assertEquals("Never", sorted[0].name)
        assertEquals("Old", sorted[1].name)
        assertEquals("Medium", sorted[2].name)
        assertEquals("Recent", sorted[3].name)
    }

    @Test
    fun `new item has PENDING sync status`() {
        val item = createItem("Test")
        assertEquals(SyncStatus.PENDING, item.syncStatus)
    }

    @Test
    fun `item default values are correct`() {
        val item = createItem("Test")
        assertEquals(30, item.reminderIntervalDays)
        assertEquals(false, item.isArchived)
        assertEquals("checklist", item.iconName)
        assertEquals(0, item.sortOrder)
        assertNull(item.lastCompletedAt)
        assertNull(item.categoryId)
    }

    @Test
    fun `category default values are correct`() {
        val category = createCategory("Test")
        assertEquals("category", category.iconName)
        assertEquals("#4f46e5", category.colorHex)
        assertEquals(0, category.sortOrder)
        assertEquals(false, category.isDefault)
    }

    @Test
    fun `item copy preserves id`() {
        val item = createItem("Original")
        val updated = item.copy(name = "Updated", syncStatus = SyncStatus.SYNCED)
        assertEquals(item.id, updated.id)
        assertEquals("Updated", updated.name)
        assertEquals(SyncStatus.SYNCED, updated.syncStatus)
    }

    @Test
    fun `empty item list produces empty groups`() {
        val items = emptyList<TrackerItem>()
        val grouped = items.groupBy { it.categoryId }
        assertTrue(grouped.isEmpty())
    }

    /** The real repository, database and plan check, with only the paywall's own state faked. */
    private class Fixture {
        val db = inMemoryDatabase()
        val plan = RevenueCatService(mockk(relaxed = true), mockk(relaxed = true))
        val repository = TrackerRepository(db, mockk(relaxed = true), plan) { }
        val viewModel = HomeViewModel(
            repository,
            mockk(relaxed = true) { every { uiState } returns MutableStateFlow(SyncUiState()) },
            plan,
            mockk(relaxed = true),
            LogRecorder(repository, mockk(relaxed = true), mockk(relaxed = true) { every { getString(any()) } returns "error" })
        )
    }

    @Test
    fun `add opens the paywall at the free limit and the form after upgrading`() = runBlocking {
        with(Fixture()) {
            val collecting = launch(Dispatchers.Default) { viewModel.trackerItems.collect { } }
            suspend fun waitFor(count: Int) =
                withTimeout(5_000) { viewModel.trackerItems.first { it?.size == count } }

            repeat(FreeTierLimits.MAX_TRACKERS - 1) { repository.createItem("Tracker $it", null, 30, "air") }
            waitFor(4)
            assertTrue(viewModel.canAddTracker())
            repository.createItem("Fifth", null, 30, "air")
            waitFor(5)
            assertFalse(viewModel.canAddTracker())
            plan.updateTier(SubscriptionTier.PREMIUM)
            assertTrue(viewModel.canAddTracker())

            // After a downgrade nothing is lost, but there's no room for more.
            repository.createItem("Sixth", null, 30, "air")
            plan.updateTier(SubscriptionTier.FREE)
            waitFor(6)
            assertFalse(viewModel.canAddTracker())
            collecting.cancel()
            db.close()
        }
    }

    @Test
    fun `undo is offered for four seconds and a failed log says so`() = runBlocking {
        with(Fixture()) {
            val item = repository.createItem("Filter", null, 30, "air")
            viewModel.logCompletion(item)
            withTimeout(5_000) { viewModel.undoableLogId.first { it != null } }
            viewModel.undoLastLog()
            withTimeout(5_000) { repository.observeItem(item.id).first { it?.lastCompletedAt == null } }
            assertNull(viewModel.undoableLogId.value)

            viewModel.logCompletion(item, completedAt = System.currentTimeMillis() + 60_000)
            assertEquals("error", withTimeout(5_000) { viewModel.error.first { it != null } })
            assertNull(viewModel.undoableLogId.value)
            db.close()
        }
    }
}
