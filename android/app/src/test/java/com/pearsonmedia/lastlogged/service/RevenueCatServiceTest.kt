package com.pearsonmedia.lastlogged.service

import android.app.Activity
import android.content.Context
import com.pearsonmedia.lastlogged.ui.components.PaywallViewModel
import com.revenuecat.purchases.CustomerInfo
import com.revenuecat.purchases.EntitlementInfo
import com.revenuecat.purchases.LogLevel
import com.revenuecat.purchases.Offering
import com.revenuecat.purchases.Offerings
import com.revenuecat.purchases.Package
import com.revenuecat.purchases.PackageType
import com.revenuecat.purchases.PurchaseParams
import com.revenuecat.purchases.Purchases
import com.revenuecat.purchases.PurchasesConfiguration
import com.revenuecat.purchases.PurchasesError
import com.revenuecat.purchases.PurchasesErrorCode
import com.revenuecat.purchases.Store
import com.revenuecat.purchases.interfaces.PurchaseCallback
import com.revenuecat.purchases.interfaces.ReceiveCustomerInfoCallback
import com.revenuecat.purchases.interfaces.ReceiveOfferingsCallback
import com.revenuecat.purchases.interfaces.UpdatedCustomerInfoListener
import com.revenuecat.purchases.models.Period
import com.revenuecat.purchases.models.PricingPhase
import com.revenuecat.purchases.models.SubscriptionOption
import io.mockk.every
import io.mockk.just
import io.mockk.mockk
import io.mockk.mockkConstructor
import io.mockk.mockkObject
import io.mockk.Runs
import io.mockk.slot
import io.mockk.unmockkAll
import io.mockk.verify
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class RevenueCatServiceTest {

    private val storage = mockk<SecureStorageService>(relaxed = true) {
        every { getSubscriptionTier() } returns "free"
    }
    private val context = mockk<Context>(relaxed = true) { every { getString(any()) } returns "message" }
    private val purchases = mockk<Purchases>(relaxed = true)
    private val listener = slot<UpdatedCustomerInfoListener>()
    private val captured = mutableListOf<Pair<String, String>>()
    private val service = RevenueCatService(context, storage) { e, where -> captured += where to e.message.orEmpty() }
    private val analytics = mockk<AnalyticsService>(relaxed = true)
    private val activity = mockk<Activity>(relaxed = true)
    private val networkError = PurchasesError(PurchasesErrorCode.NetworkError)

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        mockkObject(Purchases.Companion)
        every { Purchases.logLevel = any<LogLevel>() } just Runs
        every { Purchases.configure(any()) } returns purchases
        every { Purchases.sharedInstance } returns purchases
        every { purchases.updatedCustomerInfoListener = capture(listener) } just Runs
        mockkConstructor(PurchasesConfiguration.Builder::class)
        every { anyConstructed<PurchasesConfiguration.Builder>().build() } returns mockk()
        mockkConstructor(PurchaseParams.Builder::class)
        every { anyConstructed<PurchaseParams.Builder>().build() } returns mockk()
    }

    @After
    fun tearDown() {
        unmockkAll()
        Dispatchers.resetMain()
    }

    private fun customer(product: String?, store: Store = Store.PLAY_STORE): CustomerInfo = mockk {
        every { entitlements.active } returns product?.let {
            mapOf("premium" to mockk<EntitlementInfo> {
                every { productIdentifier } returns it
                every { this@mockk.store } returns store
            })
        }.orEmpty()
    }

    private fun pkg(id: String, type: PackageType, productId: String, amount: String, option: SubscriptionOption? = null, perMonth: String? = null): Package = mockk {
        every { identifier } returns id
        every { packageType } returns type
        every { presentedOfferingContext } returns mockk(relaxed = true)
        every { product } returns mockk {
            every { this@mockk.id } returns productId
            every { title } returns "Title $productId"
            every { description } returns ""
            every { purchasingData } returns mockk(relaxed = true)
            every { price.formatted } returns amount
            every { defaultOption } returns option
            every { pricePerMonth(any()) } returns perMonth?.let { mockk { every { formatted } returns it } }
        }
    }

    private fun offer(vararg packages: Package) {
        val offerings = mockk<Offerings> {
            every { current } returns mockk<Offering> { every { availablePackages } returns packages.toList() }
        }
        every { purchases.getOfferings(any()) } answers {
            firstArg<ReceiveOfferingsCallback>().onReceived(offerings)
        }
    }

    private fun offerUsual() = offer(
        pkg("\$rc_monthly", PackageType.MONTHLY, "premium_monthly:base", "3,49 EUR"),
        pkg("\$rc_annual", PackageType.ANNUAL, "premium_annual:base", "24,99 EUR")
    )

    private fun onPurchase(reply: PurchaseCallback.() -> Unit) =
        every { purchases.purchase(any(), any()) } answers { secondArg<PurchaseCallback>().reply() }

    @Test
    fun `without a key purchases are off and nothing is configured`() {
        for (key in listOf("", "placeholder-key")) {
            service.configure(key)
            assertEquals(PlansState.Unavailable, service.plans.value)
        }
        service.purchase(activity, "\$rc_annual")
        assertNotNull(service.error.value)
        service.identifyUser("alice")
        service.onSignOut()
        verify(exactly = 0) { Purchases.configure(any()) }
    }

    @Test
    fun `it knows which store a subscription came from, also offline`() {
        service.configure("key")
        assertEquals(SubscriptionStore.GOOGLE_PLAY, service.store.value)
        for ((from, expected) in mapOf(
            Store.APP_STORE to SubscriptionStore.APP_STORE,
            Store.PROMOTIONAL to SubscriptionStore.OTHER,
            Store.PLAY_STORE to SubscriptionStore.GOOGLE_PLAY
        )) {
            listener.captured.onReceived(customer("premium_annual", from))
            assertEquals(expected, service.store.value)
            verify { storage.setString("subscription_store", expected.name) }
        }
        every { storage.getString("subscription_store") } returns "APP_STORE"
        val restarted = RevenueCatService(context, storage)
        restarted.configure("")
        assertEquals(SubscriptionStore.APP_STORE, restarted.store.value)
    }

    @Test
    fun `plans show the store's prices and preselect annual`() {
        assertEquals(PlansState.Loading, service.plans.value)
        offerUsual()
        service.configure("key")
        val ready = service.plans.value as PlansState.Ready
        assertEquals(listOf("3,49 EUR", "24,99 EUR"), ready.plans.map { it.price })
        assertEquals("\$rc_annual", ready.preselected.identifier)
    }

    @Test
    fun `custom packages are recognised by product`() {
        offer(
            pkg("one", PackageType.CUSTOM, "lifetime", "49"),
            pkg("two", PackageType.CUSTOM, "premium_annual:yearly", "25")
        )
        service.configure("key")
        assertEquals("two", (service.plans.value as PlansState.Ready).preselected.identifier)
    }

    @Test
    fun `no plans or no connection shows no prices, and Retry recovers`() {
        offer()
        service.configure("key")
        assertEquals(PlansState.Unavailable, service.plans.value)
        every { purchases.getOfferings(any()) } answers {
            firstArg<ReceiveOfferingsCallback>().onError(networkError)
        }
        service.loadPlans()
        assertEquals(PlansState.Unavailable, service.plans.value)
        offerUsual()
        service.loadPlans()
        assertTrue(service.plans.value is PlansState.Ready)
    }

    @Test
    fun `a purchase unlocks premium and is reported once`() {
        offerUsual()
        service.configure("key")
        val viewModel = PaywallViewModel(service, analytics)
        onPurchase { onCompleted(mockk(), customer("premium_annual")) }
        viewModel.purchase(activity, "\$rc_annual")
        assertTrue(service.isPremium.value)
        assertEquals(SubscriptionTier.PREMIUM, service.tier.value)
        assertEquals(PurchaseOutcome.PURCHASED, viewModel.outcome.value)
        assertFalse(viewModel.isLoading.value)
        verify(exactly = 1) { analytics.trackPaywallConverted() }
        verify { storage.setSubscriptionTier("premium") }

        // Opening the paywall again must not replay it.
        PaywallViewModel(service, analytics)
        verify(exactly = 1) { analytics.trackPaywallConverted() }
        assertNull(service.outcome.value)
    }

    @Test
    fun `cancelling is silent, a real failure isn't, and neither counts as a sale`() {
        offerUsual()
        service.configure("key")
        val viewModel = PaywallViewModel(service, analytics)
        onPurchase { onError(PurchasesError(PurchasesErrorCode.PurchaseCancelledError), true) }
        viewModel.purchase(activity, "\$rc_annual")
        assertNull(viewModel.error.value)
        assertNull(viewModel.outcome.value)

        onPurchase { onError(networkError, false) }
        viewModel.purchase(activity, "\$rc_annual")
        assertEquals(networkError.message, viewModel.error.value)
        assertFalse(service.isPremium.value)
        verify(exactly = 0) { analytics.trackPaywallConverted() }
        assertTrue("cancelling or being offline isn't a fault", captured.isEmpty())

        onPurchase { onError(PurchasesError(PurchasesErrorCode.StoreProblemError, "card of Sam"), false) }
        viewModel.purchase(activity, "\$rc_annual")
        assertEquals("the code only", listOf("billing" to "RevenueCat StoreProblemError"), captured)
    }

    @Test
    fun `a pending payment waits, then the listener turns premium on`() {
        offerUsual()
        service.configure("key")
        onPurchase { onError(PurchasesError(PurchasesErrorCode.PaymentPendingError), false) }
        service.purchase(activity, "\$rc_monthly")
        assertEquals(PurchaseOutcome.PENDING, service.outcome.value)
        assertFalse(service.isPremium.value)
        assertNull(service.error.value)

        listener.captured.onReceived(customer("premium_monthly"))
        assertTrue(service.isPremium.value)
        listener.captured.onReceived(customer(null))
        assertFalse("a refund takes it away", service.isPremium.value)
    }

    @Test
    fun `restore says what it found`() {
        service.configure("key")
        for ((product, outcome) in listOf(null to PurchaseOutcome.NOTHING_TO_RESTORE, "lifetime" to PurchaseOutcome.RESTORED)) {
            every { purchases.restorePurchases(any()) } answers {
                firstArg<ReceiveCustomerInfoCallback>().onReceived(customer(product))
            }
            service.restorePurchases()
            assertEquals(outcome, service.outcome.value)
        }
        assertEquals(SubscriptionTier.LIFETIME, service.tier.value)
    }

    @Test
    fun `purchases follow the account`() {
        every { purchases.appUserID } returns "\$RCAnonymousID:1"
        every { purchases.isAnonymous } returns false
        service.configure("key")
        service.identifyUser("AAAA-1")
        verify(exactly = 1) { purchases.logIn("aaaa-1", any()) }
        every { purchases.appUserID } returns "aaaa-1"
        service.identifyUser("aaaa-1")
        verify(exactly = 1) { purchases.logIn(any(), any()) }

        listener.captured.onReceived(customer("premium_annual"))
        service.onSignOut()
        assertFalse(service.isPremium.value)
        verify { purchases.logOut(any()) }
    }

    private fun phase(amount: String, period: String, cycles: Int): PricingPhase = mockk {
        every { price.formatted } returns amount
        every { billingPeriod } returns Period.create(period)
        every { billingCycleCount } returns cycles
    }

    @Test
    fun `trials and lower prices come only from an offer the store makes`() {
        val trial = mockk<SubscriptionOption> {
            every { freePhase } returns phase("Free", "P1W", 1)
            every { introPhase } returns null
        }
        val lower = mockk<SubscriptionOption> {
            every { freePhase } returns null
            every { introPhase } returns phase("0,99 EUR", "P1M", 3)
        }
        val plain = mockk<SubscriptionOption> {
            every { freePhase } returns null
            every { introPhase } returns null
        }
        offer(
            pkg("a", PackageType.ANNUAL, "premium_annual", "24,99 EUR", trial, perMonth = "2,08 EUR"),
            pkg("m", PackageType.MONTHLY, "premium_monthly", "3,99 EUR", lower, perMonth = "3,99 EUR"),
            pkg("n", PackageType.MONTHLY, "premium_monthly", "3,99 EUR", plain)
        )
        service.configure("key")
        val plans = (service.plans.value as PlansState.Ready).plans.associateBy { it.identifier }
        assertEquals(IntroOffer.FreeTrial(OfferPeriod(1, PeriodUnit.WEEK)), plans.getValue("a").intro)
        assertEquals("2,08 EUR", plans.getValue("a").pricePerMonth)
        assertEquals(
            IntroOffer.LowerPrice("0,99 EUR", OfferPeriod(1, PeriodUnit.MONTH), 3), plans.getValue("m").intro
        )
        assertNull("a monthly plan has no monthly equivalent", plans.getValue("m").pricePerMonth)
        assertNull(plans.getValue("n").intro)
    }

    @Test
    fun `free limits follow the contract`() {
        assertTrue(service.canCreateTracker(4))
        assertFalse(service.canCreateTracker(5))
        service.updateTier(SubscriptionTier.LIFETIME)
        assertTrue(service.canCreateTracker(500))
    }
}
