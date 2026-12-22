package com.pearsonmedia.lastlogged.ui

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Text
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.AppFixture
import com.pearsonmedia.lastlogged.ui.archived.ArchivedScreen
import com.pearsonmedia.lastlogged.ui.auth.AuthScreen
import com.pearsonmedia.lastlogged.ui.categories.CategoriesScreen
import com.pearsonmedia.lastlogged.ui.components.AppLock
import com.pearsonmedia.lastlogged.ui.components.IconPicker
import com.pearsonmedia.lastlogged.ui.components.LogForm
import com.pearsonmedia.lastlogged.ui.components.PaywallScreen
import com.pearsonmedia.lastlogged.ui.detail.TrackerDetailScreen
import com.pearsonmedia.lastlogged.ui.home.AddTrackerScreen
import com.pearsonmedia.lastlogged.ui.home.HomeNavigation
import com.pearsonmedia.lastlogged.ui.home.HomeScreen
import com.pearsonmedia.lastlogged.ui.licenses.LicensesScreen
import com.pearsonmedia.lastlogged.ui.onboarding.OnboardingScreen
import com.pearsonmedia.lastlogged.ui.settings.SettingsNavigation
import com.pearsonmedia.lastlogged.ui.settings.SettingsScreen
import com.pearsonmedia.lastlogged.ui.templates.TemplatesScreen
import com.pearsonmedia.lastlogged.ui.theme.LastLoggedTheme
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Google's accessibility checks (labels, touch targets, contrast, duplicate descriptions) on
 * every screen, then what TalkBack can do with a tracker, then the largest text on the
 * smallest supported screens.
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h891dp-420dpi")
class AccessibilityTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val app = AppFixture()

    @After
    fun tearDown() = app.close()

    private fun show(content: @Composable () -> Unit) {
        compose.setContent {
            LastLoggedTheme {
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background, content = content)
            }
        }
        settle()
    }

    private fun settle() = repeat(5) {
        Thread.sleep(60)
        compose.waitForIdle()
    }

    private fun problems(content: @Composable () -> Unit): List<String> {
        show(content)
        return accessibilityProblems(compose.activity.window.decorView)
    }

    private fun check(content: @Composable () -> Unit) {
        val problems = problems(content)
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    private fun checkHome() {
        app.seedHousehold()
        val viewModel = app.home()
        check { HomeScreen(HomeNavigation(), viewModel = viewModel) }
    }

    /** Proof that a pass here means something. */
    @Test
    fun theChecksFindPaleTextAndAnUnlabeledButton() {
        val found = problems {
            Column {
                Text("Pale", color = Color(0xFFD0D0D0))
                Box(Modifier.size(48.dp).clickable { })
            }
        }.joinToString()
        assertTrue(found, "SpeakableTextPresentCheck" in found && "TextContrastCheck" in found)
    }

    @Test fun home() = checkHome()

    @Test @Config(qualifiers = "+night") fun homeDark() = checkHome()

    @Test fun emptyHome() {
        val viewModel = app.home()
        check { HomeScreen(HomeNavigation(), viewModel = viewModel) }
    }

    private fun checkDetail() {
        val viewModel = app.detail(app.seedHousehold().getValue("Oil Change").id)
        check { TrackerDetailScreen({}, {}, {}, {}, viewModel) }
    }

    @Test fun detail() = checkDetail()

    @Test @Config(qualifiers = "+night") fun detailDark() = checkDetail()

    @Test fun form() {
        val viewModel = app.form(app.seedHousehold().getValue("Haircut").id)
        check { AddTrackerScreen({}, {}, viewModel = viewModel) }
    }

    @Test fun iconPicker() = check { IconPicker("scissors", {}) }

    @Test fun logForm() = check { LogForm("Oil Change") { _, _ -> } }

    @Test fun settings() {
        app.signIn("sam@example.com")
        val viewModel = app.settings()
        check { SettingsScreen(SettingsNavigation(), viewModel) }
    }

    @Test fun paywall() {
        val viewModel = app.paywall()
        check { PaywallScreen({}, viewModel = viewModel) }
    }

    @Test fun onboarding() {
        val viewModel = app.onboarding()
        check { OnboardingScreen({}, viewModel) }
    }

    @Test fun templates() {
        val viewModel = app.templates()
        check { TemplatesScreen({}, {}, viewModel) }
    }

    @Test fun signIn() {
        val viewModel = app.auth()
        // The title and the button say the same thing on purpose; one of them isn't a control.
        val problems = problems { AuthScreen({}, viewModel) }.filterNot { "DuplicateSpeakableTextCheck" in it }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    @Test fun categories() {
        val viewModel = app.categories()
        check { CategoriesScreen({}, viewModel) }
    }

    @Test fun archived() {
        val item = app.seedHousehold().getValue("Haircut")
        runBlocking { app.repository.archiveItem(item.id) }
        val viewModel = app.archived()
        check { ArchivedScreen({}, {}, {}, viewModel) }
    }

    @Test fun licenses() = check { LicensesScreen({}) }

    @Test fun lock() = check { AppLock(isLocked = true, lastResult = null, onUnlock = {}, onLeave = {}) { } }

    @Test
    fun aRowIsOneSentenceWithEveryActionTalkBackNeeds() {
        app.seedHousehold()
        val viewModel = app.home()
        var edited: String? = null
        show { HomeScreen(HomeNavigation(toEdit = { edited = it }), viewModel = viewModel) }
        val row = compose.onNodeWithContentDescription("Oil Change. Last logged: 3 months ago. 4 days overdue.")
        val actions = row.fetchSemanticsNode().config[SemanticsActions.CustomActions]
        assertEquals(listOf("Log now", "Log with a date or note", "Edit", "Archive"), actions.map { it.label })
        compose.runOnIdle { actions.single { it.label == "Edit" }.action() }
        assertTrue(edited != null)

        compose.runOnIdle { actions.single { it.label == "Archive" }.action() }
        settle()
        compose.onNodeWithText("Oil Change archived").assertIsDisplayed()
        compose.onNodeWithText("Undo").performClick()
        settle()
        row.assertIsDisplayed()
        assertEquals(9, runBlocking { app.repository.getActiveItems().first() }.size)
    }

    @Test
    fun theVisibleMenuHoldsTheSameActions() {
        app.seedHousehold()
        val viewModel = app.home()
        show { HomeScreen(HomeNavigation(), viewModel = viewModel) }
        compose.onNodeWithContentDescription("Log Oil Change now").assertIsDisplayed()
        compose.onNodeWithContentDescription("More actions for Oil Change").performClick()
        for (action in listOf("Log with a date or note", "Edit", "Archive")) {
            compose.onNodeWithText(action).assertIsDisplayed()
        }
    }

    @Test
    fun headingsSelectionAndLiveRegionsAreMarked() {
        app.seedHousehold()
        val viewModel = app.home()
        show { HomeScreen(HomeNavigation(), viewModel = viewModel) }
        compose.onNodeWithText("4 trackers are due").assert(isHeading())
        compose.onNodeWithText("Due").performClick()
        compose.onNodeWithText("Due").assertIsSelected()
        compose.onNode(hasContentDescription("Haircut.", substring = true)).assertDoesNotExist()
        compose.onNodeWithContentDescription("Log Oil Change now").performClick()
        settle()
        // Material's Snackbar is the live region that announces it.
        compose.onNode(hasText("Logged!")).assertExists()
        compose.onNode(SemanticsMatcher("live region") { it.config.getOrNull(SemanticsProperties.LiveRegion) != null })
            .assertExists()
    }

    @Test
    fun leavingAChangedFormAsksFirst() {
        val viewModel = app.form(app.seedHousehold().getValue("Haircut").id)
        var left = 0
        show { AddTrackerScreen({ left++ }, {}, viewModel = viewModel) }
        compose.onNodeWithText("Haircut").performTextClearance()
        compose.onNode(hasSetTextAction() and hasText("Name")).performTextInput("Trim")
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithText("Discard your changes?").assertIsDisplayed()
        compose.onNodeWithText("Keep editing").performClick()
        assertEquals(0, left)
        compose.onNodeWithContentDescription("Close").performClick()
        compose.onNodeWithText("Discard").performClick()
        assertEquals(1, left)
    }

    /** At 200 percent on a small phone and on its side, the last thing on each screen can be reached. */
    @Test @Config(qualifiers = "w320dp-h568dp-xhdpi") fun largeTextOnASmallPhone() = reachTheEnds()

    @Test @Config(qualifiers = "w568dp-h320dp-land-xhdpi") fun largeTextInLandscape() = reachTheEnds()

    private fun reachTheEnds() {
        RuntimeEnvironment.setFontScale(2f)
        val trackers = app.seedHousehold()
        app.signIn("sam@example.com")
        val home = app.home()
        val detail = app.detail(trackers.getValue("Oil Change").id)
        val form = app.form(trackers.getValue("Haircut").id)
        val settings = app.settings()
        val paywall = app.paywall()
        val signIn = app.auth()
        val screens: List<Pair<String, @Composable () -> Unit>> = listOf(
            "Log Water the Ficus now" to { HomeScreen(HomeNavigation(), viewModel = home) },
            "Mon, Dec 8" to { TrackerDetailScreen({}, {}, {}, {}, detail) },
            "Months" to { AddTrackerScreen({}, {}, viewModel = form) },
            "Open source licenses" to { SettingsScreen(SettingsNavigation(), settings) },
            "Privacy" to { PaywallScreen({}, viewModel = paywall) },
            "Forgot password?" to { AuthScreen({}, signIn) }
        )
        var index by mutableIntStateOf(0)
        show { screens[index].second() }
        screens.forEachIndexed { i, (last, _) ->
            index = i
            settle()
            val target = hasText(last, substring = true) or hasContentDescription(last)
            if (i < 2) {
                val lists = compose.onAllNodes(hasScrollAction() and SemanticsMatcher("lists rows") {
                    SemanticsActions.ScrollToIndex in it.config && SemanticsActions.ScrollBy in it.config &&
                        SemanticsProperties.VerticalScrollAxisRange in it.config
                })
                lists[0].performScrollToNode(target)
            } else {
                compose.onNode(target).performScrollTo()
            }
            compose.onNode(target).assertIsDisplayed()
        }
        assertTrue(compose.onAllNodesWithText("sam@example.com").fetchSemanticsNodes().isEmpty())
    }
}
