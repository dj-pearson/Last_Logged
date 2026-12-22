package com.pearsonmedia.lastlogged

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.AnalyticsService
import com.pearsonmedia.lastlogged.service.CrashReportingService
import com.pearsonmedia.lastlogged.service.PurchaseOutcome
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.ui.components.PaywallViewModel
import com.pearsonmedia.lastlogged.ui.onboarding.OnboardingViewModel
import com.pearsonmedia.lastlogged.ui.templates.TemplatePicker
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import com.pearsonmedia.lastlogged.util.TemplateChoice
import kotlinx.coroutines.withTimeout
import io.mockk.Runs
import io.mockk.every
import io.mockk.just
import io.mockk.spyk
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Before
import org.junit.runner.RunWith
import com.pearsonmedia.lastlogged.service.SecureStorageService
import io.mockk.Called
import io.mockk.mockk
import io.mockk.verify
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Covers payload construction and the disabled-by-default path. The HTTP send
 * is deliberately not exercised — `trackEvent` is fire-and-forget, and a blank
 * `TELEMETRYDECK_APP_ID` (the unit-test default) short-circuits before any
 * network or storage work happens.
 */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class AnalyticsServiceTest {

    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() = Dispatchers.resetMain()

    private val secureStorage: SecureStorageService = mockk(relaxed = true)

    private fun service() = AnalyticsService(mockk(relaxed = true), secureStorage)

    private fun sha256(value: String): String =
        MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray())
            .joinToString("") { "%02x".format(it) }

    @Test
    fun `payload matches the TelemetryDeck signal shape`() {
        val json = JSONArray(service().buildPayload("item_logged", emptyMap(), "user-hash"))

        assertEquals(1, json.length())
        val signal = json.getJSONObject(0)
        assertEquals("item_logged", signal.getString("type"))
        assertEquals("user-hash", signal.getString("clientUser"))
        assertTrue(signal.has("appID"))
        assertTrue(signal.has("payload"))
    }

    @Test
    fun `properties are carried in the payload object`() {
        val json = JSONArray(
            service().buildPayload(
                "app_error",
                mapOf("context" to "sync", "error" to "timeout"),
                "user-hash"
            )
        )

        val payload = json.getJSONObject(0).getJSONObject("payload")
        assertEquals("sync", payload.getString("context"))
        assertEquals("timeout", payload.getString("error"))
    }

    @Test
    fun `empty properties still produce a valid payload object`() {
        val json = JSONArray(service().buildPayload("item_created", emptyMap(), "u"))

        assertEquals(0, json.getJSONObject(0).getJSONObject("payload").length())
    }

    @Test
    fun `tracking is a complete no-op when the app id is blank`() {
        val svc = service()

        svc.trackEvent("item_logged")
        svc.trackError("sync", IllegalStateException("boom"))
        svc.trackItemCreated()

        Thread.sleep(50)
        // No anonymous id is minted and nothing is persisted.
        verify { secureStorage wasNot Called }
    }

    @Test
    fun `nothing is sent while usage statistics are off`() {
        var shares = false
        every { secureStorage.getShareUsageStatistics() } answers { shares }
        every { secureStorage.getString(any(), any()) } returns "anonymous"
        val bodies = CopyOnWriteArrayList<String>()
        val service = service().apply {
            appId = "app"
            post = { bodies += it }
        }
        service.trackItemLogged()
        service.trackError("sync", IllegalStateException())
        Thread.sleep(100)
        assertEquals(emptyList<String>(), bodies.toList())
        verify(exactly = 0) { secureStorage.setString(any(), any()) }

        shares = true
        service.trackItemLogged()
        runBlocking { withTimeout(5_000) { while (bodies.isEmpty()) delay(10) } }
        assertEquals("item_logged", JSONArray(bodies.single()).getJSONObject(0).getString("type"))
    }

    @Test
    fun `configure does not throw when unconfigured`() {
        service().configure()
    }

    @Test
    fun `the raw user id is never what goes on the wire`() {
        val rawUserId = "8f14e45f-ea8f-4b2c-9a1b-000000000001"
        val hashed = sha256(rawUserId)

        val body = service().buildPayload("item_logged", emptyMap(), hashed)

        assertFalse("raw user id must never be sent", body.contains(rawUserId))
        assertTrue(body.contains(hashed))
        assertEquals(64, hashed.length)
    }

    @Test
    fun `identify tolerates null and blank without throwing`() {
        val svc = service()

        svc.identify(null)
        svc.identify("")
        svc.identify("   ")

        verify { secureStorage wasNot Called }
    }

    @Test
    fun `an error sends its type and where, never its message`() {
        val service = spyk(service())
        val sent = CopyOnWriteArrayList<Pair<String, Map<String, String>>>()
        every { service.trackEvent(any(), any()) } answers { sent += firstArg<String>() to secondArg() }
        CrashReportingService(mockk(), service).capture(
            java.io.IOException("/data/user/0/HVAC Filter.json of sam@example.com"), "database"
        )
        service.trackSyncConflict()
        assertEquals(
            listOf(
                "app_error" to mapOf("context" to "database", "error" to "IOException"),
                "sync_conflict" to emptyMap()
            ),
            sent
        )
    }

    @Test
    fun `each action sends the event iOS sends for it, once`() {
        val service = spyk(service())
        val sent = CopyOnWriteArrayList<String>()
        every { service.trackEvent(capture(sent), any()) } just Runs

        val app = AppFixture()
        try {
            val repository = TrackerRepository(app.db, mockk(relaxed = true), app.plan, service) { }
            fun event(name: String, action: () -> Unit) {
                sent.clear()
                action()
                assertEquals(listOf(name), sent)
            }
            event("item_created") { runBlocking { repository.createItem("Filter", null, 30, "fan.fill") } }
            event("item_logged") {
                runBlocking { repository.logCompletion(repository.getActiveItems().first().single().id) }
            }

            val outcome = MutableStateFlow<PurchaseOutcome?>(null)
            val billing = mockk<RevenueCatService>(relaxed = true) {
                every { plans } returns MutableStateFlow(AppFixture.trialPlans)
                every { this@mockk.outcome } returns outcome
            }
            lateinit var paywall: PaywallViewModel
            event("paywall_presented") { paywall = PaywallViewModel(billing, service) }
            paywall.purchase(mockk(), "m")
            event("paywall_converted") { outcome.value = PurchaseOutcome.PURCHASED }
            outcome.value = null
            paywall.purchase(mockk(), "a")
            sent.clear()
            outcome.value = PurchaseOutcome.PURCHASED
            assertEquals("the annual plan starts with a trial", listOf("paywall_converted", "trial_started"), sent)
            event("paywall_dismissed") { paywall.trackDismissed() }

            val onboarding = OnboardingViewModel(
                TemplatePicker(repository, app.plan), app.plan, app.notifications, app.storage, service
            )
            val (first, second) = CategoryTemplates.all.filter { it.category == "Car Care" }
            fun pick(choice: TemplateChoice) {
                onboarding.toggle(choice)
                runBlocking { withTimeout(5_000) { onboarding.selected.first { choice in it } } }
            }
            event("starter_picked") {
                pick(first)
                // Sent just after the selection changes, maybe on Room's thread.
                runBlocking { withTimeout(5_000) { while (sent.isEmpty()) delay(10) } }
            }
            event("starter_picked") {
                pick(second)
                runBlocking { withTimeout(5_000) { while (sent.isEmpty()) delay(10) } }
            }
            // Unpicking one isn't a pick.
            sent.clear()
            onboarding.toggle(second)
            runBlocking { withTimeout(5_000) { onboarding.selected.first { second !in it } } }
            Thread.sleep(100)
            assertEquals(emptyList<String>(), sent.toList())

            event("widget_tapped") { service.trackWidgetTapped() }
            event("account_deleted") { service.trackAccountDeleted() }
            event("sync_conflict") { service.trackSyncConflict() }
        } finally {
            app.close()
        }
    }
}
