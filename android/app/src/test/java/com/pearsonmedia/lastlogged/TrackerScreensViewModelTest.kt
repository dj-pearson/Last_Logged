package com.pearsonmedia.lastlogged

import androidx.lifecycle.SavedStateHandle
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.NotificationService
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.sync.inMemoryDatabase
import com.pearsonmedia.lastlogged.ui.components.LogRecorder
import com.pearsonmedia.lastlogged.ui.detail.DetailUiState
import com.pearsonmedia.lastlogged.ui.detail.TrackerDetailViewModel
import com.pearsonmedia.lastlogged.ui.home.AddTrackerViewModel
import com.pearsonmedia.lastlogged.ui.home.SaveState
import com.pearsonmedia.lastlogged.ui.onboarding.OnboardingViewModel
import com.pearsonmedia.lastlogged.ui.onboarding.SetupState
import com.pearsonmedia.lastlogged.ui.templates.TemplatePicker
import com.pearsonmedia.lastlogged.ui.templates.TemplatesViewModel
import com.pearsonmedia.lastlogged.ui.widget.WidgetLayout
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import io.mockk.every
import io.mockk.mockk
import io.mockk.verify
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
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** The ViewModels behind detail, add, templates and setup, on a real database and plan check. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class TrackerScreensViewModelTest {

    private val db = inMemoryDatabase()
    private val plan = RevenueCatService(mockk(relaxed = true), mockk(relaxed = true))
    private val repository = TrackerRepository(db, mockk(relaxed = true), plan) { }
    private val storage = mockk<SecureStorageService>(relaxed = true)
    private val notifications = mockk<NotificationService>(relaxed = true)
    private val templates = CategoryTemplates.all

    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() {
        Dispatchers.resetMain()
        db.close()
    }

    private suspend fun <T> Flow<T>.await(match: (T) -> Boolean): T = withTimeout(5_000) { first(match) }

    private fun detail(id: String) = TrackerDetailViewModel(
        SavedStateHandle(mapOf("trackerId" to id)), repository, plan,
        LogRecorder(repository, mockk(relaxed = true), mockk(relaxed = true), ErrorReporter.None), ErrorReporter.None
    )

    @Test
    fun `free history stops at ten, premium pages to the end`() = runBlocking {
        val item = repository.createItem("Filter", null, 30, "air")
        val now = System.currentTimeMillis()
        repeat(120) { repository.logCompletionAt(item.id, now - it * 1_000L) }
        val viewModel = detail(item.id)

        val free = viewModel.uiState.await { it.logs.isNotEmpty() && it.stats.total == 120 }
        assertEquals(FreeTierLimits.MAX_HISTORY_PER_ITEM, free.logs.size)
        assertEquals(110, free.hiddenEntries)
        assertFalse(free.hasOlder)

        plan.updateTier(SubscriptionTier.PREMIUM)
        var state: DetailUiState = viewModel.uiState.await { it.logs.size == 50 }
        assertEquals(0, state.hiddenEntries)
        assertTrue(state.hasOlder)
        for (size in listOf(100, 120)) {
            val collecting = viewModel.uiState
            viewModel.loadOlder()
            state = collecting.await { it.logs.size == size }
        }
        assertFalse(state.hasOlder)
        assertEquals(now - 119_000, state.logs.last().completedAt)
    }

    @Test
    fun `detail follows edits, logs, undo and deletion`() = runBlocking {
        val item = repository.createItem("Filter", null, 30, "air")
        val viewModel = detail(item.id)
        viewModel.uiState.await { it.item?.name == "Filter" && it.category?.name == "General" }
        repository.updateItem(item.copy(name = "Air filter"))
        viewModel.uiState.await { it.item?.name == "Air filter" }
        viewModel.log(System.currentTimeMillis() - 5_000, "  Brand X  ")
        val logged = viewModel.uiState.await { it.logs.size == 1 && it.item?.lastCompletedAt != null }
        assertEquals("Brand X", logged.logs.single().notes)
        viewModel.undoOffer.await { it != null }
        viewModel.undo()
        viewModel.uiState.await { it.logs.isEmpty() && it.item?.lastCompletedAt == null && it.stats.total == 0 }
        assertFalse(viewModel.uiState.value.isMissing)
        repository.deleteItem(item.id)
        assertTrue(viewModel.uiState.await { it.item == null && !it.isLoading }.isMissing)
    }

    @Test
    fun `an unknown tracker is missing, not loading forever`() = runBlocking {
        assertTrue(detail("nope").uiState.await { !it.isLoading }.isMissing)
    }

    @Test
    fun `saving reports the limit instead of leaving`() = runBlocking {
        repeat(5) { repository.createItem("Tracker $it", null, 30, "air") }
        val viewModel = AddTrackerViewModel(SavedStateHandle(), repository, ErrorReporter.None)
        viewModel.form.await { it != null }
        viewModel.update { it.copy(name = "Sixth") }
        viewModel.save()
        viewModel.saveState.await { it == SaveState.LIMIT_REACHED }
        viewModel.onLimitShown()
        plan.updateTier(SubscriptionTier.PREMIUM)
        viewModel.save()
        viewModel.save()
        viewModel.saveState.await { it == SaveState.SAVED }
        assertEquals("tapped twice, saved once", 6, repository.getActiveItemCount())
    }

    @Test
    fun `templates from Home respect the limit and mark what's there`() = runBlocking {
        repeat(3) { repository.createItem("Tracker $it", null, 30, "air") }
        repository.createItem(templates[0].template.name.uppercase(), null, 30, "air")
        val viewModel = TemplatesViewModel(TemplatePicker(repository, plan))
        assertEquals(setOf(templates[0]), viewModel.added.await { it.isNotEmpty() })
        viewModel.toggle(templates[1])
        viewModel.selected.await { it.size == 1 }
        viewModel.toggle(templates[2])
        viewModel.saveState.await { it == SaveState.LIMIT_REACHED }
        assertEquals(setOf(templates[1]), viewModel.selected.value)
        viewModel.onLimitShown()
        viewModel.add()
        viewModel.saveState.await { it == SaveState.SAVED }
        assertEquals(5, repository.getActiveItemCount())
    }

    private fun setup() =
        OnboardingViewModel(TemplatePicker(repository, plan), plan, notifications, storage, mockk(relaxed = true))

    private suspend fun OnboardingViewModel.pick(count: Int) = templates.take(count).forEachIndexed { index, choice ->
        toggle(choice)
        selected.await { it.size == index + 1 }
    }

    @Test
    fun `setup saves before it leaves, and two taps add nothing twice`() = runBlocking {
        every { storage.setOnboardingCompleted(true) } answers {
            assertEquals("trackers first", 5, runBlocking { repository.getActiveItemCount() })
        }
        val viewModel = setup()
        assertTrue(viewModel.hasLimit)
        viewModel.pick(5)
        viewModel.toggle(templates[5])
        viewModel.limitReached.await { it }
        viewModel.finish()
        viewModel.finish()
        viewModel.state.await { it == SetupState.DONE }
        viewModel.finish()
        assertEquals(5, repository.getActiveItemCount())
        verify(exactly = 1) { storage.setOnboardingCompleted(true) }
    }

    @Test
    fun `setup interrupted after saving can run again`() = runBlocking {
        // The app dies between writing the trackers and marking setup as done.
        every { storage.setOnboardingCompleted(true) } throws IllegalStateException("killed")
        setup().apply { pick(5); finish(); state.await { it == SetupState.FAILED } }
        assertEquals(5, repository.getActiveItemCount())

        every { storage.setOnboardingCompleted(true) } returns Unit
        val again = setup()
        assertEquals(5, again.added.await { it.isNotEmpty() }.size)
        again.finish()
        again.state.await { it == SetupState.DONE }
        assertEquals(5, repository.getActiveItemCount())
        assertEquals(CategoryTemplates.defaultCategories.size, repository.getCategoryCount())
    }

    @Test
    fun `skipping setup leaves categories and no trackers`() = runBlocking {
        setup().apply { finish(); state.await { it == SetupState.DONE } }
        assertEquals(0, repository.getActiveItemCount())
        assertEquals(CategoryTemplates.defaultCategories.size, repository.getCategoryCount())
    }

    @Test
    fun `only the small widget is free`() {
        assertEquals(listOf(1, 3, 5), WidgetLayout.entries.map { it.trackers })
        assertEquals(listOf(true, false, false), WidgetLayout.entries.map { it.isIncluded(isPremium = false) })
        assertTrue(WidgetLayout.entries.all { it.isIncluded(isPremium = true) })
        assertEquals(WidgetLayout.MEDIUM, WidgetLayout.of(DpSize(250.dp, 120.dp)))
        assertEquals("smaller than any", WidgetLayout.SMALL, WidgetLayout.of(DpSize(80.dp, 80.dp)))
    }
}
