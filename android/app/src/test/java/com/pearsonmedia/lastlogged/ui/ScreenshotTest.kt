package com.pearsonmedia.lastlogged.ui

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.captureRoboImage
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.pearsonmedia.lastlogged.AppFixture
import com.pearsonmedia.lastlogged.repoFile
import com.pearsonmedia.lastlogged.service.PlansState
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.ui.settings.ImportDialog
import com.pearsonmedia.lastlogged.ui.settings.ImportPrompt
import com.pearsonmedia.lastlogged.util.ExportDocument
import com.pearsonmedia.lastlogged.ui.archived.ArchivedScreen
import com.pearsonmedia.lastlogged.ui.auth.AuthMode
import com.pearsonmedia.lastlogged.ui.auth.AuthScreen
import com.pearsonmedia.lastlogged.ui.categories.CategoriesScreen
import com.pearsonmedia.lastlogged.ui.components.AppLock
import com.pearsonmedia.lastlogged.ui.components.IconPicker
import com.pearsonmedia.lastlogged.ui.components.PaywallScreen
import com.pearsonmedia.lastlogged.ui.detail.TrackerDetailScreen
import com.pearsonmedia.lastlogged.ui.home.AddTrackerScreen
import com.pearsonmedia.lastlogged.ui.home.HomeNavigation
import com.pearsonmedia.lastlogged.ui.home.HomeScreen
import com.pearsonmedia.lastlogged.ui.home.HomeSort
import com.pearsonmedia.lastlogged.ui.home.HomeView
import com.pearsonmedia.lastlogged.ui.onboarding.OnboardingScreen
import com.pearsonmedia.lastlogged.ui.settings.SettingsNavigation
import com.pearsonmedia.lastlogged.ui.settings.SettingsScreen
import com.pearsonmedia.lastlogged.ui.templates.TemplatesScreen
import com.pearsonmedia.lastlogged.ui.theme.LastLoggedTheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.pearsonmedia.lastlogged.data.local.entity.CompletionLog
import com.pearsonmedia.lastlogged.ui.components.LogForm
import com.pearsonmedia.lastlogged.ui.licenses.LicensesScreen
import com.pearsonmedia.lastlogged.ui.navigation.HomeWithDetail
import com.pearsonmedia.lastlogged.ui.settings.ClearDataDialog
import com.pearsonmedia.lastlogged.ui.settings.ClearPrompt
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.util.Locale
import java.util.TimeZone

/**
 * Each main screen with real data, compared with the images in src/test/screenshots by
 * verifyRoborazziDebug. After a change you meant, look at what recordRoborazziDebug writes
 * and commit it. -PscreenshotScale=1.0 with it gives full-size images.
 */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = PHONE)
class ScreenshotTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val app = AppFixture()
    private val zone = TimeZone.getDefault()
    private val locale = Locale.getDefault()

    @Before
    fun setUp() {
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
        Locale.setDefault(Locale.US)
    }

    @After
    fun tearDown() {
        app.close()
        TimeZone.setDefault(zone)
        Locale.setDefault(locale)
    }

    private val options = RoborazziOptions(
        recordOptions = RoborazziOptions.RecordOptions(
            resizeScale = System.getProperty("screenshotScale")?.toDouble() ?: 0.5
        ),
        // Room for antialiasing to differ between machines, not for a moved element.
        compareOptions = RoborazziOptions.CompareOptions(changeThreshold = 0.005f)
    )

    private fun show(content: @Composable () -> Unit) {
        compose.setContent {
            LastLoggedTheme {
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background, content = content)
            }
        }
        settle()
    }

    /** Room answers from its own thread, which the test clock doesn't wait for. */
    private fun settle() {
        repeat(5) {
            Thread.sleep(60)
            compose.waitForIdle()
        }
    }

    private fun shoot(name: String) =
        compose.onRoot().captureRoboImage("src/test/screenshots/$name.png", options)

    /** The whole screen with its dialogs and sheets, which are windows of their own. */
    private fun shootWindows(name: String) = captureScreenRoboImage("src/test/screenshots/$name.png", options)

    private fun showHome() {
        app.seedHousehold()
        val viewModel = app.home()
        show { HomeScreen(HomeNavigation(), viewModel = viewModel) }
    }

    private fun showDetail(tracker: String = "Oil Change") {
        val viewModel = app.detail(app.seedHousehold().getValue(tracker).id)
        show { TrackerDetailScreen({}, {}, {}, {}, viewModel) }
    }

    private fun showForm() {
        val viewModel = app.form(app.seedHousehold().getValue("Haircut").id)
        show { AddTrackerScreen({}, {}, viewModel = viewModel) }
    }

    private fun showSettings(plan: RevenueCatService = app.plan) {
        app.signIn("sam@example.com")
        val viewModel = app.settings(plan)
        show { SettingsScreen(SettingsNavigation(), viewModel) }
    }

    private fun showPaywall(plans: PlansState = AppFixture.examplePlans) {
        val viewModel = app.paywall(plans)
        show { PaywallScreen({}, viewModel = viewModel) }
    }

    private fun showOnboarding() {
        val viewModel = app.onboarding()
        show { OnboardingScreen({}, viewModel) }
    }

    private fun showEmpty() {
        val viewModel = app.home()
        show { HomeScreen(HomeNavigation(), viewModel = viewModel) }
    }

    @Test fun home() { showHome(); shoot("home_light") }

    @Test @Config(qualifiers = "+night") fun homeDark() { showHome(); shoot("home_dark") }

    @Test fun homeLargeText() { largeText(); showHome(); shoot("home_large_text") }

    @Test fun homeMyOrder() {
        app.seedHousehold()
        val viewModel = app.home().apply { setView(HomeView(HomeSort.CUSTOM)) }
        show { HomeScreen(HomeNavigation(), viewModel = viewModel) }
        shoot("home_my_order")
    }

    @Test fun detail() { showDetail(); shoot("detail_light") }

    @Test @Config(qualifiers = "+night") fun detailDark() { showDetail(); shoot("detail_dark") }

    @Test fun detailLargeText() { largeText(); showDetail(); shoot("detail_large_text") }

    @Test fun form() { showForm(); shoot("form_light") }

    @Test @Config(qualifiers = "+night") fun formDark() { showForm(); shoot("form_dark") }

    @Test fun formLargeText() { largeText(); showForm(); shoot("form_large_text") }

    @Test fun settings() { showSettings(); shoot("settings_light") }

    @Test @Config(qualifiers = "+night") fun signUpDark() {
        val viewModel = app.auth().apply {
            setMode(AuthMode.SIGN_UP)
            updateEmail("sam@example.com")
            updatePassword("short")
        }
        show { AuthScreen({}, viewModel) }
        shoot("sign_up_dark")
    }

    @Test fun resetPasswordLargeText() {
        largeText()
        val viewModel = app.auth().apply { setMode(AuthMode.FORGOT_PASSWORD) }
        show { AuthScreen({}, viewModel) }
        shoot("reset_password_large_text")
    }

    @Test fun settingsEnd() {
        showSettings()
        compose.onNodeWithText("Version").performScrollTo()
        shoot("settings_end")
    }

    /** Google Play can't change a subscription that was bought on an iPhone. */
    @Test fun settingsBoughtInTheAppStore() {
        app.storage.setSubscriptionTier("premium")
        app.storage.setString("subscription_store", "APP_STORE")
        showSettings(RevenueCatService(app.context, app.storage).apply { configure("") })
        compose.onNodeWithText("Manage in Google Play").assertDoesNotExist()
        shoot("settings_app_store")
    }

    @Test @Config(qualifiers = "+night") fun settingsDark() { showSettings(); shoot("settings_dark") }

    @Test fun settingsLargeText() { largeText(); showSettings(); shoot("settings_large_text") }

    @Test fun paywall() { showPaywall(); shoot("paywall_light") }

    @Test @Config(qualifiers = "+night") fun paywallDark() { showPaywall(); shoot("paywall_dark") }

    @Test fun paywallLargeText() { largeText(); showPaywall(); shoot("paywall_large_text") }

    @Test fun paywallTrial() { showPaywall(AppFixture.trialPlans); shoot("paywall_trial") }

    @Test fun onboarding() { showOnboarding(); shoot("onboarding_light") }

    @Test @Config(qualifiers = "+night") fun onboardingDark() { showOnboarding(); shoot("onboarding_dark") }

    @Test fun onboardingLargeText() { largeText(); showOnboarding(); shoot("onboarding_large_text") }

    @Test fun onboardingTemplates() {
        showOnboarding()
        compose.onNodeWithText("Continue").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("HVAC Filter").performClick()
        shoot("onboarding_templates")
    }

    @Test fun empty() { showEmpty(); shoot("empty_light") }

    @Test @Config(qualifiers = "+night") fun emptyDark() { showEmpty(); shoot("empty_dark") }

    @Test fun categories() {
        app.seedHousehold()
        val viewModel = app.categories()
        show { CategoriesScreen({}, viewModel) }
        shoot("categories_light")
    }

    @Test fun archived() {
        val item = app.seedHousehold().getValue("Tire Rotation")
        kotlinx.coroutines.runBlocking { app.repository.archiveItem(item.id) }
        val viewModel = app.archived()
        show { ArchivedScreen({}, {}, {}, viewModel) }
        shoot("archived_light")
    }

    @Test fun templates() {
        val viewModel = app.templates()
        show { TemplatesScreen({}, {}, viewModel) }
        shoot("templates_light")
    }

    @Test fun signIn() {
        val viewModel = app.auth()
        show { AuthScreen({}, viewModel) }
        shoot("sign_in_light")
    }

    @Test fun iconPicker() {
        show { IconPicker("scissors", {}) }
        shoot("icon_picker_light")
    }

    @Test @Config(qualifiers = "+night") fun lock() {
        show { AppLock(isLocked = true, lastResult = null, onUnlock = {}, onLeave = {}) { } }
        shootWindows("lock_dark")
    }

    @Test fun licenses() { show { LicensesScreen({}) }; shoot("licenses_light") }

    @Test fun logForm() {
        show {
            LogForm(
                "Oil Change",
                CompletionLog(
                    id = "log", trackerItemId = "oil", completedAt = app.now - 94 * AppFixture.DAY,
                    notes = "5W-30 full synthetic, 48,210 miles"
                ),
                onDelete = {}
            ) { _, _ -> }
        }
        shoot("log_form_light")
    }

    @Test fun clearData() {
        show { ClearDataDialog(ClearPrompt(9, 34, syncs = true), {}, {}, {}) }
        shootWindows("clear_data_light")
    }

    @Test fun importData() {
        val document = ExportDocument.read(repoFile("LastLoggedTests/data-file-sample.json").readText())
        show { ImportDialog(ImportPrompt(document, 3, 3), {}, {}) }
        shootWindows("import_data_light")
    }

    @Test @Config(qualifiers = TABLET) fun homeTablet() { showListAndDetail(); shoot("home_tablet") }

    @Test @Config(qualifiers = "w1280dp-h800dp-land-night-240dpi") fun homeTabletDark() { showListAndDetail(); shoot("home_tablet_dark") }

    @Test @Config(qualifiers = TABLET) fun settingsTablet() { showSettings(); shoot("settings_tablet") }

    @Test @Config(qualifiers = LANDSCAPE) fun homeLandscape() { showHome(); shoot("home_landscape") }

    @Test @Config(qualifiers = LANDSCAPE) fun detailLandscape() { showDetail(); shoot("detail_landscape") }

    @Test @Config(qualifiers = LANDSCAPE) fun paywallLandscape() { showPaywall(); shoot("paywall_landscape") }

    @Test @Config(qualifiers = LANDSCAPE) fun onboardingLandscape() {
        largeText()
        showOnboarding()
        shoot("onboarding_landscape_large_text")
    }

    /** The two panes a wide window gets, with a tap on the list opening the second one. */
    private fun showListAndDetail() {
        app.seedHousehold()
        val home = app.home()
        show {
            var openId by remember { mutableStateOf<String?>(null) }
            HomeWithDetail(
                openId,
                { openId = it },
                {},
                detail = { id ->
                    val detail = remember(id) { app.detail(id) }
                    TrackerDetailScreen(null, {}, {}, {}, detail)
                }
            ) { open, selected -> HomeScreen(HomeNavigation(toDetail = open), selectedId = selected, viewModel = home) }
        }
        compose.onNodeWithContentDescription("Oil Change.", substring = true).performClick()
        settle()
    }

    private fun largeText() = RuntimeEnvironment.setFontScale(2f)
}

/** 1080 by 2340 pixels, the size of a current mid-range phone. */
private const val PHONE = "w411dp-h891dp-420dpi"
private const val LANDSCAPE = "w891dp-h411dp-land-420dpi"
private const val TABLET = "w1280dp-h800dp-land-240dpi"
