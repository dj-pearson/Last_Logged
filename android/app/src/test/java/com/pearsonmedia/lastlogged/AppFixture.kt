package com.pearsonmedia.lastlogged

import android.content.Context
import androidx.lifecycle.SavedStateHandle
import androidx.test.core.app.ApplicationProvider
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.data.repository.DefaultCategories
import com.pearsonmedia.lastlogged.data.repository.TrackerEvents
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.AnalyticsService
import com.pearsonmedia.lastlogged.service.ErrorReporter
import com.pearsonmedia.lastlogged.service.IntroOffer
import com.pearsonmedia.lastlogged.service.NotificationService
import com.pearsonmedia.lastlogged.service.OfferPeriod
import com.pearsonmedia.lastlogged.service.PackageInfo
import com.pearsonmedia.lastlogged.service.PeriodUnit
import com.pearsonmedia.lastlogged.service.PlanPeriod
import com.pearsonmedia.lastlogged.service.PlansState
import com.pearsonmedia.lastlogged.service.PurchaseOutcome
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.service.SubscriptionTier
import com.pearsonmedia.lastlogged.service.SupabaseService
import com.pearsonmedia.lastlogged.service.SyncService
import com.pearsonmedia.lastlogged.service.SyncUiState
import com.pearsonmedia.lastlogged.sync.inMemoryDatabase
import com.pearsonmedia.lastlogged.ui.archived.ArchivedViewModel
import com.pearsonmedia.lastlogged.ui.auth.AuthViewModel
import com.pearsonmedia.lastlogged.ui.categories.CategoriesViewModel
import com.pearsonmedia.lastlogged.ui.components.LogRecorder
import com.pearsonmedia.lastlogged.ui.components.PaywallViewModel
import com.pearsonmedia.lastlogged.ui.detail.TrackerDetailViewModel
import com.pearsonmedia.lastlogged.ui.home.AddTrackerViewModel
import com.pearsonmedia.lastlogged.ui.home.HomeViewModel
import com.pearsonmedia.lastlogged.ui.onboarding.OnboardingViewModel
import com.pearsonmedia.lastlogged.ui.settings.SettingsViewModel
import com.pearsonmedia.lastlogged.ui.templates.TemplatePicker
import com.pearsonmedia.lastlogged.ui.templates.TemplatesViewModel
import com.pearsonmedia.lastlogged.util.AppClock
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import java.time.Instant

/**
 * The app without Hilt: real database, repository, storage, plan check and ViewModels. Only what
 * leaves the phone (Supabase, RevenueCat, Play, notifications) is a mock. The clock stands still
 * at [now].
 */
class AppFixture(val now: Long = Instant.parse("2026-12-14T09:30:00Z").toEpochMilli()) {

    val context: Context = ApplicationProvider.getApplicationContext()
    val db = inMemoryDatabase()
    val storage = SecureStorageService(context)
    val plan = RevenueCatService(mockk(relaxed = true), mockk(relaxed = true))
    val analytics = mockk<AnalyticsService>(relaxed = true)
    val captured = mutableListOf<Pair<String, Throwable>>()
    val errors = ErrorReporter { e, where -> captured += where to e }
    class CountedEvents : TrackerEvents {
        var created = 0
        var logged = 0
        override fun onItemCreated() { created++ }
        override fun onItemLogged() { logged++ }
    }
    val events = CountedEvents()
    var changes = 0
    val repository = TrackerRepository(db, mockk(relaxed = true), plan, events) { changes++ }
    val sync = MutableStateFlow(SyncUiState(lastSyncedAt = now - 5 * MINUTE))
    val syncService = mockk<SyncService>(relaxed = true) { every { uiState } returns sync }
    val notifications = mockk<NotificationService>(relaxed = true) {
        every { canNotify() } returns true
        every { shouldAskForPermission() } returns false
    }
    val email = MutableStateFlow<String?>(null)
    private val signedIn = MutableStateFlow(false)
    val supabase = mockk<SupabaseService>(relaxed = true) {
        every { isSignedIn } returns signedIn
        every { currentUserEmail } returns email
    }

    init {
        AppClock.source = { now }
        runBlocking { DefaultCategories.seed(db, now) }
    }

    fun signIn(address: String) {
        email.value = address
        signedIn.value = true
    }

    fun close() {
        AppClock.source = System::currentTimeMillis
        storage.clearAll()
        db.close()
    }

    fun recorder() = LogRecorder(repository, mockk(relaxed = true), context, errors)

    fun home() = HomeViewModel(repository, syncService, plan, notifications, recorder(), storage, errors)

    fun detail(id: String) =
        TrackerDetailViewModel(SavedStateHandle(mapOf("trackerId" to id)), repository, plan, recorder(), errors)

    fun form(id: String? = null, state: SavedStateHandle = SavedStateHandle(mapOf("trackerId" to id))) =
        AddTrackerViewModel(state, repository, errors)

    fun archived() = ArchivedViewModel(repository, context, errors)

    fun categories() = CategoriesViewModel(repository, context, errors)

    fun settings(plan: RevenueCatService = this.plan) = SettingsViewModel(
        repository, supabase, mockk(relaxed = true), syncService, plan, storage,
        mockk(relaxed = true) {
            every { isEnabled } returns MutableStateFlow(false)
            every { isAvailable } returns true
        },
        mockk(relaxed = true), notifications, errors, context
    )

    fun onboarding() = OnboardingViewModel(TemplatePicker(repository, plan), plan, notifications, storage, analytics)

    fun templates() = TemplatesViewModel(TemplatePicker(repository, plan))

    fun auth() = AuthViewModel(supabase, mockk(relaxed = true), mockk(relaxed = true), context)

    /** What Google Play answers, at the list prices in docs/platform-contract.md. */
    fun paywall(plans: PlansState = examplePlans): PaywallViewModel {
        val service = mockk<RevenueCatService>(relaxed = true) {
            every { this@mockk.plans } returns MutableStateFlow(plans)
            every { isLoading } returns MutableStateFlow(false)
            every { error } returns MutableStateFlow(null)
            every { outcome } returns MutableStateFlow<PurchaseOutcome?>(null)
        }
        return PaywallViewModel(service, analytics)
    }

    /** A household a few months in: some things late, some soon, some fine, one never done. */
    fun seedHousehold(): Map<String, TrackerItem> = runBlocking {
        plan.updateTier(SubscriptionTier.PREMIUM)
        val categories = db.trackerCategoryDao().getAllCategoriesOnce().associate { it.name to it.id }
        suspend fun add(name: String, category: String, icon: String, every: Int?, vararg daysAgo: Int): TrackerItem {
            val item = repository.createItem(name, categories.getValue(category), every, icon)
            daysAgo.sortedDescending().forEach { repository.logCompletionAt(item.id, now - it * DAY - 75 * MINUTE) }
            return repository.getItemById(item.id)!!
        }
        val items = listOf(
            add("Oil Change", "Car Care", "oilcan.fill", 90, 94, 186, 275, 371),
            add("Haircut", "Personal Care", "scissors", 42, 38, 81, 120),
            add("HVAC Filter", "Home Maintenance", "fan.fill", 90, 61, 152),
            add("Dental Cleaning", "Health & Wellness", "heart.text.square.fill", 180, 203, 391),
            add("Call Parents", "Social & Family", "phone.fill", 7, 7, 12, 20, 26),
            add("Flea/Tick Treatment", "Pet Care", "pawprint.fill", 30, 11, 42, 71),
            add("Smoke Detector Batteries", "Home Maintenance", "flame.fill", 180),
            add("Water the Ficus", "Home Maintenance", "leaf.fill", null, 3, 9, 14, 22),
            add("Tire Rotation", "Car Care", "tire.fill", 180, 94, 275)
        )
        val oil = items.first()
        repository.getLogsForTracker(oil.id).first().let { logs ->
            repository.updateLog(logs[0].id, logs[0].completedAt, "5W-30 full synthetic, 48,210 miles")
            repository.updateLog(logs[2].id, logs[2].completedAt, "Changed the air filter too")
        }
        items.associateBy { it.name }
    }

    companion object {
        const val MINUTE = 60_000L
        const val DAY = 86_400_000L

        val examplePlans = PlansState.Ready(
            listOf(
                PackageInfo("a", "premium_annual", PlanPeriod.ANNUAL, "", "$24.99", "", "$2.08"),
                PackageInfo("m", "premium_monthly", PlanPeriod.MONTHLY, "", "$3.99", ""),
                PackageInfo("l", "lifetime", PlanPeriod.LIFETIME, "", "$59.99", "")
            )
        )

        /** The same with a free trial on the annual plan, which the app only shows when Play offers one. */
        val trialPlans = PlansState.Ready(
            examplePlans.plans.map {
                if (it.period != PlanPeriod.ANNUAL) it
                else it.copy(intro = IntroOffer.FreeTrial(OfferPeriod(7, PeriodUnit.DAY)))
            }
        )
    }
}
