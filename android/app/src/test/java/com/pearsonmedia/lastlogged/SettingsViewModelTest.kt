package com.pearsonmedia.lastlogged

import android.content.Context
import com.pearsonmedia.lastlogged.service.AccountService
import com.pearsonmedia.lastlogged.service.DeleteAccountResult
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.service.SignOutResult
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

    private val tier = MutableStateFlow(SubscriptionTier.FREE)
    private val sync = MutableStateFlow(SyncUiState())
    private val account = mockk<AccountService>()
    private val context = mockk<Context>(relaxed = true) {
        every { getString(any()) } answers { "string-${firstArg<Int>()}" }
    }
    private lateinit var viewModel: SettingsViewModel
    private val state get() = viewModel.uiState.value

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        viewModel = SettingsViewModel(
            repository = mockk(relaxed = true),
            supabaseService = mockk<SupabaseService> {
                every { isSignedIn } returns MutableStateFlow(true)
                every { currentUserEmail } returns MutableStateFlow("a@example.com")
            },
            accountService = account,
            syncService = mockk<SyncService>(relaxed = true) { every { uiState } returns sync },
            revenueCatService = mockk<RevenueCatService> { every { tier } returns this@SettingsViewModelTest.tier },
            secureStorageService = mockk(relaxed = true),
            biometricService = mockk(relaxed = true),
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
}
