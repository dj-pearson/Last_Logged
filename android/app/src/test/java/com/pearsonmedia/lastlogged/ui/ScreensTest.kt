package com.pearsonmedia.lastlogged.ui

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.activity.ComponentActivity
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.service.PackageInfo
import com.pearsonmedia.lastlogged.service.PlanPeriod
import com.pearsonmedia.lastlogged.service.PlansState
import com.pearsonmedia.lastlogged.service.PurchaseOutcome
import com.pearsonmedia.lastlogged.service.SyncProblem
import com.pearsonmedia.lastlogged.service.SyncUiState
import com.pearsonmedia.lastlogged.ui.components.PaywallScreen
import com.pearsonmedia.lastlogged.ui.components.PaywallViewModel
import com.pearsonmedia.lastlogged.ui.settings.DeleteAccountDialog
import com.pearsonmedia.lastlogged.ui.settings.SyncStatusRow
import com.pearsonmedia.lastlogged.ui.theme.LastLoggedTheme
import io.mockk.every
import io.mockk.mockk
import io.mockk.verify
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** The real composables, driven through their semantics. */
@RunWith(AndroidJUnit4::class)
class ScreensTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val plans = MutableStateFlow<PlansState>(PlansState.Loading)
    private val outcome = MutableStateFlow<PurchaseOutcome?>(null)
    private val paywall = mockk<PaywallViewModel>(relaxed = true) {
        every { plans } returns this@ScreensTest.plans
        every { outcome } returns this@ScreensTest.outcome
        every { isLoading } returns MutableStateFlow(false)
        every { error } returns MutableStateFlow(null)
        every { consumeOutcome() } answers { this@ScreensTest.outcome.value = null }
    }
    private val ready = PlansState.Ready(
        listOf(
            PackageInfo("m", "premium_monthly", PlanPeriod.MONTHLY, "Monthly plan", "3,49 EUR", "Billed monthly"),
            PackageInfo("a", "premium_annual", PlanPeriod.ANNUAL, "Annual plan", "24,99 EUR", "Billed yearly")
        )
    )

    @Test
    @Config(qualifiers = TALL)
    fun paywallShowsNoPriceUntilTheStoreAnswers() {
        // The carousel never rests, so waiting for idle would never end.
        compose.mainClock.autoAdvance = false
        compose.setContent { LastLoggedTheme { PaywallScreen(onDismiss = {}, viewModel = paywall) } }
        compose.onNodeWithText("Subscribe").assertIsNotEnabled()
        compose.onAllNodesWithText("$", substring = true).assertCountEquals(0)

        plans.value = PlansState.Unavailable
        compose.mainClock.advanceTimeBy(500)
        compose.onNodeWithText("Subscribe").assertIsNotEnabled()
        compose.onNodeWithText("Retry").performClick()
        verify { paywall.retryPlans() }

        plans.value = ready
        compose.mainClock.advanceTimeBy(500)
        compose.onNodeWithText("24,99 EUR", substring = true).assertExists()
        compose.onNodeWithText("Subscribe").assertIsEnabled().performClick()
        verify { paywall.purchase(any(), "a") }
    }

    @Test
    @Config(qualifiers = TALL)
    fun paywallClosesOnSuccessAndExplainsAPendingPayment() {
        plans.value = ready
        var dismissed = 0
        // The carousel never rests, so waiting for idle would never end.
        compose.mainClock.autoAdvance = false
        compose.setContent { LastLoggedTheme { PaywallScreen(onDismiss = { dismissed++ }, viewModel = paywall) } }

        outcome.value = PurchaseOutcome.PENDING
        compose.mainClock.advanceTimeBy(500)
        compose.onNodeWithText("Payment is still processing").assertIsDisplayed()
        assertEquals(0, dismissed)
        compose.onNodeWithText("OK").performClick()

        outcome.value = PurchaseOutcome.PURCHASED
        compose.mainClock.advanceTimeBy(500)
        assertEquals(1, dismissed)
    }

    @Test
    fun syncRowSaysWhatIsWrongAndOffersRetry() {
        var sync by mutableStateOf(SyncUiState(problem = SyncProblem.NO_RESPONSE))
        var retries = 0
        compose.setContent { LastLoggedTheme { SyncStatusRow(sync) { retries++ } } }
        compose.onNodeWithText("Couldn't reach the server").assertIsDisplayed()
        compose.onNodeWithText("Not synced yet").assertIsDisplayed()
        compose.onNodeWithText("Retry").performClick()
        assertEquals(1, retries)

        sync = SyncUiState(rejectedCount = 2, lastSyncedAt = System.currentTimeMillis())
        compose.onNodeWithText("2 changes couldn't be saved to your account").assertIsDisplayed()

        sync = SyncUiState(isOffline = true)
        compose.onNodeWithText("Offline", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Retry").assertDoesNotExist()

        sync = SyncUiState(lastSyncedAt = System.currentTimeMillis())
        compose.onNodeWithText("Everything is synced").assertIsDisplayed()
    }

    @Test
    fun deleteDialogMentionsThePlaySubscriptionAndShowsTheError() {
        var typed by mutableStateOf("")
        var deletes = 0
        compose.setContent {
            LastLoggedTheme {
                DeleteAccountDialog(typed, false, "The server said no", {}, {}, { deletes++ }, {})
            }
        }
        compose.onNodeWithText("Google Play subscription", substring = true).assertExists()
        compose.onNodeWithText("The server said no").assertExists()
        compose.onNodeWithText("Delete").assertIsNotEnabled()
        typed = "DELETE"
        compose.onNodeWithText("Delete").assertIsEnabled().performClick()
        assertEquals(1, deletes)
    }

    private companion object {
        /** Shows the whole paywall without scrolling. A dialog with a text field never settles at this size. */
        const val TALL = "w411dp-h2000dp"
    }
}
