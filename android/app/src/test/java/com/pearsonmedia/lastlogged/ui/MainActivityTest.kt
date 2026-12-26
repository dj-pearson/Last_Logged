package com.pearsonmedia.lastlogged.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.LastLoggedApp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.util.DeepLinks
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** The app as Android starts it: the real activity, Hilt graph, database and navigation. */
@RunWith(AndroidJUnit4::class)
@Config(application = LastLoggedApp::class, qualifiers = "w411dp-h891dp-420dpi")
class MainActivityTest {

    @get:Rule
    val compose = createEmptyComposeRule()

    private val context = ApplicationProvider.getApplicationContext<Context>()

    private fun waitForText(id: Int) {
        val text = context.getString(id)
        compose.waitUntil(10_000) { runCatching { compose.onNodeWithText(text).assertIsDisplayed() }.isSuccess }
    }

    @Test
    fun setupLeadsHomeAndRotationKeepsTheScreen() {
        ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)).use { scenario ->
            waitForText(R.string.onboarding_welcome_headline)
            compose.onNodeWithText(context.getString(R.string.skip)).performClick()
            // Setup ends with the offer, which can be declined.
            waitForText(R.string.continue_with_free)
            compose.onNodeWithText(context.getString(R.string.continue_with_free)).performClick()
            waitForText(R.string.empty_state_title)
            compose.onNodeWithText(context.getString(R.string.empty_state_cta)).performClick()
            waitForText(R.string.add_tracker_title)
            scenario.recreate()
            waitForText(R.string.add_tracker_title)
        }
        // Started again, from a link this time.
        val link = Intent(Intent.ACTION_VIEW, Uri.parse(DeepLinks.PREMIUM_URI), context, MainActivity::class.java)
            .putExtra(DeepLinks.EXTRA_FROM_WIDGET, true)
        ActivityScenario.launch<MainActivity>(link).use { waitForText(R.string.paywall_title) }
        // Reopened from Recents, Android sends the same intent again.
        val again = Intent(link).addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)
        ActivityScenario.launch<MainActivity>(again).use { waitForText(R.string.empty_state_title) }
    }
}
