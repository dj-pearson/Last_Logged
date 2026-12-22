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
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.runtime.remember
import androidx.compose.ui.test.performTextInput
import com.pearsonmedia.lastlogged.service.AuthenticationResult
import com.pearsonmedia.lastlogged.service.IntroOffer
import com.pearsonmedia.lastlogged.service.OfferPeriod
import com.pearsonmedia.lastlogged.service.PackageInfo
import com.pearsonmedia.lastlogged.service.PeriodUnit
import com.pearsonmedia.lastlogged.ui.components.AppLock
import com.pearsonmedia.lastlogged.ui.components.LogForm
import com.pearsonmedia.lastlogged.ui.components.PaywallReason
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
        // The loading spinner never rests, so waiting for idle would never end.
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
        // Once on the plan and once in the terms by the button, always with its period.
        compose.onAllNodesWithText("24,99 EUR", substring = true).assertCountEquals(2)
        compose.onAllNodesWithText("24,99 EUR per year", substring = true).assertCountEquals(2)
        compose.onNodeWithText("Renews automatically until you cancel", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Subscribe").assertIsEnabled().performClick()
        verify { paywall.purchase(any(), "a") }
    }

    @Test
    @Config(qualifiers = TALL)
    fun paywallClosesOnSuccessAndExplainsAPendingPayment() {
        plans.value = ready
        var dismissed = 0
        // The loading spinner never rests, so waiting for idle would never end.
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
    @Config(qualifiers = TALL)
    fun paywallStatesTheOfferOnlyForThePlanThatHasOne() {
        plans.value = PlansState.Ready(
            listOf(
                PackageInfo("m", "premium_monthly", PlanPeriod.MONTHLY, "", "3,49 EUR", ""),
                PackageInfo(
                    "a", "premium_annual", PlanPeriod.ANNUAL, "", "24,99 EUR", "", "2,08 EUR",
                    IntroOffer.FreeTrial(OfferPeriod(7, PeriodUnit.DAY))
                ),
                PackageInfo("l", "lifetime", PlanPeriod.LIFETIME, "", "59,99 EUR", "")
            )
        )
        compose.setContent {
            LastLoggedTheme { PaywallScreen({}, PaywallReason.TRACKER_LIMIT, viewModel = paywall) }
        }
        compose.onNodeWithText("free plan holds 5 active trackers", substring = true).assertIsDisplayed()
        compose.onNodeWithText("First 7 days free").assertExists()
        compose.onNodeWithText("Works out at 2,08 EUR a month").assertExists()
        compose.onNodeWithText("Start free trial").assertIsEnabled()
        compose.onNodeWithText("Free for 7 days, then 24,99 EUR per year.", substring = true).assertIsDisplayed()

        compose.onNodeWithText("Monthly").performClick()
        compose.onNodeWithText("Subscribe").assertIsEnabled()
        compose.onNodeWithText("Free for", substring = true).assertDoesNotExist()

        compose.onNodeWithText("Lifetime").performClick()
        compose.onNodeWithText("Buy lifetime access").assertIsEnabled().performClick()
        compose.onNodeWithText("never renews", substring = true).assertIsDisplayed()
        verify { paywall.purchase(any(), "l") }
        compose.onAllNodesWithText("thousands", substring = true, ignoreCase = true).assertCountEquals(0)
    }

    @Test
    fun theLogFormSavesNowUnlessTheTimeWasChanged() {
        var saved: Pair<Long?, String?>? = null
        compose.setContent { LastLoggedTheme { LogForm("Filter") { at, notes -> saved = at to notes } } }
        compose.onNodeWithText("0 / 2000").assertExists()
        compose.onNodeWithText("Notes (optional)").performTextInput("Brand X")
        compose.onNodeWithText("7 / 2000").assertExists()
        compose.onNodeWithText("Log completion").performClick()
        assertEquals(null to "Brand X", saved)
    }

    @Test
    fun theLockHidesTheAppButKeepsWhatWasTyped() {
        var locked by mutableStateOf(false)
        var result by mutableStateOf<AuthenticationResult?>(null)
        var unlocks = 0
        compose.setContent {
            LastLoggedTheme {
                AppLock(locked, result, { unlocks++ }, {}) {
                    var text by remember { mutableStateOf("") }
                    TextField(text, { text = it }, label = { Text("Form") })
                }
            }
        }
        compose.onNodeWithText("Form").performTextInput("half typed")
        locked = true
        compose.onNodeWithText("half typed").assertDoesNotExist()
        compose.onNodeWithText("Unlock").performClick()
        assertEquals(1, unlocks)
        result = AuthenticationResult.NothingEnrolled
        compose.onNodeWithText("no screen lock to check", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Open security settings").assertIsDisplayed()
        locked = false
        compose.onNodeWithText("half typed").assertIsDisplayed()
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
