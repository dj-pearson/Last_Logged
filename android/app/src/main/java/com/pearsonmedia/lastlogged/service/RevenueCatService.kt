package com.pearsonmedia.lastlogged.service

import android.app.Activity
import android.content.Context
import com.pearsonmedia.lastlogged.BuildConfig
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.repository.TrackerQuota
import com.pearsonmedia.lastlogged.util.AppLog
import com.revenuecat.purchases.CustomerInfo
import com.revenuecat.purchases.LogLevel
import com.revenuecat.purchases.Offering
import com.revenuecat.purchases.Offerings
import com.revenuecat.purchases.PackageType
import com.revenuecat.purchases.PurchaseParams
import com.revenuecat.purchases.Purchases
import com.revenuecat.purchases.PurchasesConfiguration
import com.revenuecat.purchases.PurchasesError
import com.revenuecat.purchases.PurchasesErrorCode
import com.revenuecat.purchases.Store
import com.revenuecat.purchases.interfaces.LogInCallback
import com.revenuecat.purchases.interfaces.PurchaseCallback
import com.revenuecat.purchases.interfaces.ReceiveCustomerInfoCallback
import com.revenuecat.purchases.interfaces.ReceiveOfferingsCallback
import com.revenuecat.purchases.interfaces.UpdatedCustomerInfoListener
import com.revenuecat.purchases.models.Period
import com.revenuecat.purchases.models.StoreProduct
import com.revenuecat.purchases.models.StoreTransaction
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject
import javax.inject.Singleton

enum class SubscriptionTier { FREE, PREMIUM, LIFETIME }

/** Where a subscription was bought, which is the only place it can be changed or cancelled. */
enum class SubscriptionStore { GOOGLE_PLAY, APP_STORE, OTHER }

/** The Free column of docs/platform-contract.md. */
object FreeTierLimits {
    const val MAX_TRACKERS = 5
    const val MAX_HISTORY_PER_ITEM = 10
}

enum class PlanPeriod { MONTHLY, ANNUAL, LIFETIME, OTHER }

data class PackageInfo(
    val identifier: String,
    val productId: String,
    val period: PlanPeriod,
    val title: String,
    val price: String,
    val description: String,
    /** The annual price spread over its months, formatted by the store. */
    val pricePerMonth: String? = null,
    /** Set only when Google Play says this customer can still have it. */
    val intro: IntroOffer? = null
)

enum class PeriodUnit { DAY, WEEK, MONTH, YEAR }

data class OfferPeriod(val count: Int, val unit: PeriodUnit)

sealed interface IntroOffer {
    val period: OfferPeriod

    data class FreeTrial(override val period: OfferPeriod) : IntroOffer

    /** [price] is charged for each [period], [cycles] times. */
    data class LowerPrice(val price: String, override val period: OfferPeriod, val cycles: Int) : IntroOffer
}

sealed interface PlansState {
    data object Loading : PlansState

    /** The store couldn't be reached or has nothing to sell. No prices are shown. */
    data object Unavailable : PlansState

    data class Ready(val plans: List<PackageInfo>) : PlansState {
        /** The annual plan if there is one, whatever its package happens to be called. */
        val preselected: PackageInfo
            get() = plans.firstOrNull { it.period == PlanPeriod.ANNUAL } ?: plans.first()
    }
}

/** How a purchase or restore ended. Cancelling is not reported. */
enum class PurchaseOutcome { PURCHASED, PENDING, RESTORED, NOTHING_TO_RESTORE }

@Singleton
class RevenueCatService @Inject constructor(
    @ApplicationContext private val context: Context,
    private val secureStorageService: SecureStorageService,
    private val errors: ErrorReporter = ErrorReporter.None
) : TrackerQuota {
    companion object {
        private const val TAG = "RevenueCatService"
        private const val PLACEHOLDER_KEY = "placeholder-key"
        const val PRODUCT_MONTHLY = "premium_monthly"
        const val PRODUCT_ANNUAL = "premium_annual"
        const val PRODUCT_LIFETIME = "lifetime"
        const val ENTITLEMENT_ID = "premium"
        private const val KEY_STORE = "subscription_store"
    }

    private val _tier = MutableStateFlow(SubscriptionTier.FREE)
    val tier: StateFlow<SubscriptionTier> = _tier.asStateFlow()

    private val _isPremium = MutableStateFlow(false)
    val isPremium: StateFlow<Boolean> = _isPremium.asStateFlow()

    private val _store = MutableStateFlow(SubscriptionStore.GOOGLE_PLAY)

    /** Means something only while [tier] is [SubscriptionTier.PREMIUM]. */
    val store: StateFlow<SubscriptionStore> = _store.asStateFlow()

    private val _plans = MutableStateFlow<PlansState>(PlansState.Loading)
    val plans: StateFlow<PlansState> = _plans.asStateFlow()

    private val _isLoading = MutableStateFlow(false)
    val isLoading: StateFlow<Boolean> = _isLoading.asStateFlow()

    private val _error = MutableStateFlow<String?>(null)
    val error: StateFlow<String?> = _error.asStateFlow()

    private val _outcome = MutableStateFlow<PurchaseOutcome?>(null)
    val outcome: StateFlow<PurchaseOutcome?> = _outcome.asStateFlow()

    private var configured = false
    private var currentOffering: Offering? = null

    fun configure(apiKey: String = BuildConfig.REVENUECAT_API_KEY) {
        loadCachedState()
        if (apiKey.isBlank() || apiKey == PLACEHOLDER_KEY) {
            AppLog.w(TAG, "No RevenueCat API key; purchases are off in this build")
            _plans.value = PlansState.Unavailable
            return
        }
        if (configured) return

        Purchases.logLevel = if (BuildConfig.DEBUG) LogLevel.DEBUG else LogLevel.WARN
        Purchases.configure(PurchasesConfiguration.Builder(context, apiKey).build())
        configured = true
        // Renewals, refunds and purchases on other devices arrive here.
        Purchases.sharedInstance.updatedCustomerInfoListener =
            UpdatedCustomerInfoListener { applyCustomerInfo(it) }

        refreshSubscriptionStatus()
        loadPlans()
    }

    /** Ties purchases to the account. Safe to call again for the same user. */
    fun identifyUser(authId: String) {
        if (!configured) return
        val appUserId = authId.lowercase()
        if (Purchases.sharedInstance.appUserID == appUserId) return
        Purchases.sharedInstance.logIn(appUserId, object : LogInCallback {
            override fun onReceived(customerInfo: CustomerInfo, created: Boolean) =
                applyCustomerInfo(customerInfo)

            override fun onError(error: PurchasesError) {
                AppLog.w(TAG, "RevenueCat logIn failed: ${error.code}")
            }
        })
    }

    /** Premium belongs to the account, so it leaves this phone with it. */
    fun onSignOut() {
        updateTier(SubscriptionTier.FREE)
        if (!configured || Purchases.sharedInstance.isAnonymous) return
        Purchases.sharedInstance.logOut(object : ReceiveCustomerInfoCallback {
            override fun onReceived(customerInfo: CustomerInfo) = applyCustomerInfo(customerInfo)
            override fun onError(error: PurchasesError) {
                AppLog.w(TAG, "RevenueCat logOut failed: ${error.code}")
            }
        })
    }

    private fun loadCachedState() {
        _tier.value = when (secureStorageService.getSubscriptionTier()) {
            "premium" -> SubscriptionTier.PREMIUM
            "lifetime" -> SubscriptionTier.LIFETIME
            else -> SubscriptionTier.FREE
        }
        _isPremium.value = _tier.value != SubscriptionTier.FREE
        _store.value = SubscriptionStore.entries.firstOrNull { it.name == secureStorageService.getString(KEY_STORE) }
            ?: SubscriptionStore.GOOGLE_PLAY
    }

    fun refreshSubscriptionStatus() {
        if (!configured) return
        Purchases.sharedInstance.getCustomerInfo(object : ReceiveCustomerInfoCallback {
            override fun onReceived(customerInfo: CustomerInfo) = applyCustomerInfo(customerInfo)
            override fun onError(error: PurchasesError) {
                AppLog.w(TAG, "getCustomerInfo failed: ${error.code}")
            }
        })
    }

    /** Also the paywall's Retry. */
    fun loadPlans() {
        if (!configured) {
            _plans.value = PlansState.Unavailable
            return
        }
        _plans.value = PlansState.Loading
        Purchases.sharedInstance.getOfferings(object : ReceiveOfferingsCallback {
            override fun onReceived(offerings: Offerings) {
                val packages = offerings.current?.availablePackages.orEmpty()
                currentOffering = offerings.current
                _plans.value = if (packages.isEmpty()) {
                    PlansState.Unavailable
                } else {
                    PlansState.Ready(
                        packages.map { pkg ->
                            PackageInfo(
                                identifier = pkg.identifier,
                                productId = pkg.product.id,
                                period = periodOf(pkg.packageType, pkg.product.id),
                                title = pkg.product.title,
                                price = pkg.product.price.formatted,
                                description = pkg.product.description,
                                pricePerMonth = pkg.product.pricePerMonth()?.formatted
                                    .takeIf { periodOf(pkg.packageType, pkg.product.id) == PlanPeriod.ANNUAL },
                                intro = introOf(pkg.product)
                            )
                        }
                    )
                }
            }

            override fun onError(error: PurchasesError) {
                AppLog.w(TAG, "getOfferings failed: ${error.code}")
                _plans.value = PlansState.Unavailable
            }
        })
    }

    /** Custom packages have no type, so fall back to the product. Play appends ":base-plan". */
    private fun periodOf(type: PackageType, productId: String): PlanPeriod = when (type) {
        PackageType.MONTHLY -> PlanPeriod.MONTHLY
        PackageType.ANNUAL -> PlanPeriod.ANNUAL
        PackageType.LIFETIME -> PlanPeriod.LIFETIME
        else -> when (productId.substringBefore(':')) {
            PRODUCT_MONTHLY -> PlanPeriod.MONTHLY
            PRODUCT_ANNUAL -> PlanPeriod.ANNUAL
            PRODUCT_LIFETIME -> PlanPeriod.LIFETIME
            else -> PlanPeriod.OTHER
        }
    }

    /**
     * What a purchase of this product would really start with. Google Play returns only
     * offers the customer is eligible for, and `defaultOption` is the one a purchase uses.
     */
    private fun introOf(product: StoreProduct): IntroOffer? {
        val option = product.defaultOption ?: return null
        option.freePhase?.let { phase ->
            return phase.billingPeriod.toOfferPeriod()?.let { IntroOffer.FreeTrial(it) }
        }
        val phase = option.introPhase ?: return null
        val period = phase.billingPeriod.toOfferPeriod() ?: return null
        return IntroOffer.LowerPrice(phase.price.formatted, period, phase.billingCycleCount ?: 1)
    }

    private fun Period.toOfferPeriod(): OfferPeriod? = when (unit) {
        Period.Unit.DAY -> OfferPeriod(value, PeriodUnit.DAY)
        Period.Unit.WEEK -> OfferPeriod(value, PeriodUnit.WEEK)
        Period.Unit.MONTH -> OfferPeriod(value, PeriodUnit.MONTH)
        Period.Unit.YEAR -> OfferPeriod(value, PeriodUnit.YEAR)
        Period.Unit.UNKNOWN -> null
    }

    fun purchase(activity: Activity, packageIdentifier: String) {
        if (_isLoading.value) return
        if (!configured) {
            _error.value = context.getString(R.string.purchases_unavailable)
            return
        }
        val pkg = currentOffering?.availablePackages?.firstOrNull { it.identifier == packageIdentifier }
        if (pkg == null) {
            _error.value = context.getString(R.string.plan_unavailable)
            return
        }
        begin()
        Purchases.sharedInstance.purchase(
            PurchaseParams.Builder(activity, pkg).build(),
            object : PurchaseCallback {
                override fun onCompleted(storeTransaction: StoreTransaction, customerInfo: CustomerInfo) {
                    applyCustomerInfo(customerInfo)
                    // Paid but not entitled yet means the store is still confirming it.
                    finish(if (_isPremium.value) PurchaseOutcome.PURCHASED else PurchaseOutcome.PENDING)
                }

                override fun onError(error: PurchasesError, userCancelled: Boolean) = when {
                    userCancelled -> finish(null)
                    error.code == PurchasesErrorCode.PaymentPendingError -> finish(PurchaseOutcome.PENDING)
                    else -> fail(error)
                }
            }
        )
    }

    fun restorePurchases() {
        if (_isLoading.value) return
        if (!configured) {
            _error.value = context.getString(R.string.purchases_unavailable)
            return
        }
        begin()
        Purchases.sharedInstance.restorePurchases(object : ReceiveCustomerInfoCallback {
            override fun onReceived(customerInfo: CustomerInfo) {
                applyCustomerInfo(customerInfo)
                finish(if (_isPremium.value) PurchaseOutcome.RESTORED else PurchaseOutcome.NOTHING_TO_RESTORE)
            }

            override fun onError(error: PurchasesError) = fail(error)
        })
    }

    private fun begin() {
        _isLoading.value = true
        _error.value = null
        _outcome.value = null
    }

    private fun finish(outcome: PurchaseOutcome?) {
        _isLoading.value = false
        _outcome.value = outcome
    }

    private fun fail(error: PurchasesError) {
        _isLoading.value = false
        _error.value = error.message
        // Only the code: the message can hold what the store said about the customer.
        if (error.code != PurchasesErrorCode.NetworkError) {
            errors.capture(IllegalStateException("RevenueCat ${error.code}"), "billing")
        }
    }

    private fun applyCustomerInfo(info: CustomerInfo) {
        val entitlement = info.entitlements.active[ENTITLEMENT_ID]
        if (entitlement != null) {
            _store.value = when (entitlement.store) {
                Store.PLAY_STORE -> SubscriptionStore.GOOGLE_PLAY
                Store.APP_STORE, Store.MAC_APP_STORE -> SubscriptionStore.APP_STORE
                else -> SubscriptionStore.OTHER
            }
            secureStorageService.setString(KEY_STORE, _store.value.name)
        }
        updateTier(
            when {
                entitlement == null -> SubscriptionTier.FREE
                entitlement.productIdentifier == PRODUCT_LIFETIME -> SubscriptionTier.LIFETIME
                else -> SubscriptionTier.PREMIUM
            }
        )
    }

    fun updateTier(newTier: SubscriptionTier) {
        _tier.value = newTier
        _isPremium.value = newTier != SubscriptionTier.FREE
        secureStorageService.setIsPremium(newTier != SubscriptionTier.FREE)
        secureStorageService.setSubscriptionTier(
            when (newTier) {
                SubscriptionTier.FREE -> "free"
                SubscriptionTier.PREMIUM -> "premium"
                SubscriptionTier.LIFETIME -> "lifetime"
            }
        )
    }

    override fun canCreateTracker(activeTrackers: Int): Boolean =
        _isPremium.value || activeTrackers < FreeTierLimits.MAX_TRACKERS

    fun dismissError() {
        _error.value = null
    }

    fun consumeOutcome() {
        _outcome.value = null
    }
}
