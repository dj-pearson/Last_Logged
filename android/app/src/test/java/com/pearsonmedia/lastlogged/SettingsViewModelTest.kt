package com.pearsonmedia.lastlogged

import android.content.Context
import com.pearsonmedia.lastlogged.service.AccountService
import com.pearsonmedia.lastlogged.service.DeleteAccountResult
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.NotificationService
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.ui.components.CancellationStats
import io.mockk.verify
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.service.SignOutResult
import com.pearsonmedia.lastlogged.ui.settings.ClearPrompt
import com.pearsonmedia.lastlogged.service.SubscriptionStore
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.service.SupabaseService
import com.pearsonmedia.lastlogged.service.SyncProblem
import com.pearsonmedia.lastlogged.service.SyncService
import com.pearsonmedia.lastlogged.service.SyncUiState
import com.pearsonmedia.lastlogged.ui.settings.SettingsViewModel
import com.pearsonmedia.lastlogged.ui.settings.SignOutPrompt
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SettingsViewModelTest {

    private val notifications = mockk<NotificationService>(relaxed = true) { every { canNotify() } returns false }
    private val repository = mockk<TrackerRepository>(relaxed = true)
    private val tier = MutableStateFlow(SubscriptionTier.FREE)
    private val store = MutableStateFlow(SubscriptionStore.GOOGLE_PLAY)
    private val sync = MutableStateFlow(SyncUiState())
    private val syncService = mockk<SyncService>(relaxed = true) { every { uiState } returns sync
        coEvery { hasReadAccount() } returns true
    }
    private val account = mockk<AccountService>()
    private val scheduler = mockk<com.pearsonmedia.lastlogged.service.ReminderScheduler>(relaxed = true)
    private val context = mockk<Context>(relaxed = true) {
        every { getString(any()) } answers { "string-${firstArg<Int>()}" }
    }
    private val storage = mockk<SecureStorageService>(relaxed = true) {
        every { wallpaperColors } returns MutableStateFlow(false)
    }
    private val captured = mutableListOf<String>()
    private val errors = ErrorReporter { _, where -> captured += where }
    private lateinit var viewModel: SettingsViewModel
    private val state get() = viewModel.uiState.value

    private val signedIn = MutableStateFlow(true)

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        viewModel = SettingsViewModel(
            repository = repository,
            supabaseService = mockk<SupabaseService> {
                every { isSignedIn } returns signedIn
                every { currentUserEmail } returns MutableStateFlow("a@example.com")
            },
            accountService = account,
            syncService = syncService,
            revenueCatService = mockk<RevenueCatService> {
                every { tier } returns this@SettingsViewModelTest.tier
                every { store } returns this@SettingsViewModelTest.store
            },
            secureStorageService = storage,
            biometricService = mockk(relaxed = true) {
                every { isEnabled } returns MutableStateFlow(false)
            },
            reminderScheduler = scheduler,
            notificationService = notifications,
            errors = errors,
            context = context
        )
    }

    @After
    fun tearDown() = Dispatchers.resetMain()

    @Test
    fun `a purchase and a sync problem show without reopening the screen`() {
        assertFalse(state.isPremium)
        tier.value = SubscriptionTier.LIFETIME
        assertTrue(state.isPremium)
        sync.value = SyncUiState(problem = SyncProblem.NO_RESPONSE)
        assertEquals(SyncProblem.NO_RESPONSE, state.sync.problem)
    }

    @Test
    fun `Google Play is offered unless the subscription came from somewhere else`() {
        store.value = SubscriptionStore.APP_STORE
        assertTrue("on the free plan the last store means nothing", state.canManageInGooglePlay)
        tier.value = SubscriptionTier.PREMIUM
        assertFalse(state.canManageInGooglePlay)
        store.value = SubscriptionStore.GOOGLE_PLAY
        assertTrue(state.canManageInGooglePlay)
    }

    @Test
    fun `reminder settings reschedule and say when Android blocks them`() {
        viewModel.toggleReminders(true)
        verify(exactly = 1) { scheduler.requestReschedule() }
        assertTrue(state.notificationsBlocked)
        viewModel.toggleReminders(false)
        assertFalse(state.notificationsBlocked)
        viewModel.setDefaultReminderTime(18, 30)
        verify(exactly = 3) { scheduler.requestReschedule() }
        verify(exactly = 3) { syncService.onLocalChange() }
        assertEquals(18 to 30, state.defaultReminderHour to state.defaultReminderMinute)
    }

    @Test
    fun `the cancellation text is counted from the database`() {
        coEvery { repository.getActiveItemCount() } returns 8
        coEvery { repository.countLogsBeyond(10) } returns 41
        viewModel.explainCancellation()
        assertEquals(CancellationStats(8, 41), state.cancellation)
        viewModel.closeCancellation()
        assertNull(state.cancellation)
    }

    @Test
    fun `sign-out asks first, and asks again before losing changes`() {
        coEvery { account.signOut(false) } returns SignOutResult.UnsyncedChanges(3)
        coEvery { account.signOut(true) } returns SignOutResult.SignedOut
        viewModel.confirmSignOut()
        coVerify(exactly = 0) { account.signOut(any()) }

        viewModel.askToSignOut()
        assertEquals(SignOutPrompt.Confirm, state.signOutPrompt)
        viewModel.confirmSignOut()
        assertEquals(SignOutPrompt.LoseChanges(3), state.signOutPrompt)
        coVerify(exactly = 0) { account.signOut(true) }
        viewModel.confirmSignOut()
        assertNull(state.signOutPrompt)
        coVerify(exactly = 1) { account.signOut(true) }
    }

    @Test
    fun `deletion needs the word and reports every failure in the dialog`() {
        viewModel.showDeleteConfirmation()
        viewModel.updateDeleteConfirmText("delete")
        viewModel.deleteAccount()
        coVerify(exactly = 0) { account.deleteAccount() }

        viewModel.updateDeleteConfirmText("DELETE ")
        val messages = DeleteAccountResult.entries.filter { it != DeleteAccountResult.DELETED }.map { failure ->
            coEvery { account.deleteAccount() } returns failure
            viewModel.deleteAccount()
            assertTrue(state.showDeleteConfirmation)
            assertFalse(state.accountDeleted)
            assertFalse(state.isDeletingAccount)
            state.deleteError
        }
        assertEquals("each failure has its own message", 4, messages.toSet().size)

        coEvery { account.deleteAccount() } returns DeleteAccountResult.DELETED
        viewModel.deleteAccount()
        assertTrue(state.accountDeleted)
        assertFalse(state.showDeleteConfirmation)
        assertNull(state.deleteError)
    }

    @Test
    fun `clearing says how much goes and waits for a yes`() {
        coEvery { repository.exportSnapshot() } returns
            Triple(emptyList(), List(3) { mockk() }, List(40) { mockk() })
        viewModel.askToClear()
        assertEquals(ClearPrompt(trackers = 3, entries = 40, syncs = true), state.clearPrompt)
        coVerify(exactly = 0) { repository.clearAllData() }
        viewModel.dismissClear()
        assertNull(state.clearPrompt)

        viewModel.askToClear()
        viewModel.clearAllData()
        assertNull(state.clearPrompt)
        assertFalse(state.isClearing)
        coVerify(exactly = 1) { repository.clearAllData() }
    }

    @Test
    fun `an account that can't be read first isn't cleared`() {
        coEvery { syncService.hasReadAccount() } returns false
        viewModel.clearAllData()
        coVerify(exactly = 0) { repository.clearAllData() }
        assertEquals("string-${R.string.error_clear_data_unsynced}", state.error)
        assertFalse(state.isClearing)
        assertTrue("not a fault to report", captured.isEmpty())
    }

    @Test
    fun `clearing after the session expired still says it reaches other devices`() {
        coEvery { repository.exportSnapshot() } returns Triple(emptyList(), emptyList(), emptyList())
        signedIn.value = false
        viewModel.askToClear()
        assertEquals(false, state.clearPrompt?.syncs)
        sync.value = SyncUiState(sessionExpired = true)
        viewModel.askToClear()
        assertEquals(true, state.clearPrompt?.syncs)
    }

    @Test
    fun `a failed clear is reported and shown once`() {
        coEvery { repository.clearAllData() } throws IllegalStateException("disk full")
        viewModel.clearAllData()
        assertTrue(state.error != null)
        assertEquals(listOf("database"), captured)
        viewModel.dismissError()
        assertNull(state.error)
    }
}
