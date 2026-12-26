package com.pearsonmedia.lastlogged.ui

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.withResumed
import androidx.navigation.compose.rememberNavController
import com.pearsonmedia.lastlogged.service.AnalyticsService
import com.pearsonmedia.lastlogged.service.AuthenticationResult
import com.pearsonmedia.lastlogged.service.BiometricService
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.service.SyncService
import com.pearsonmedia.lastlogged.ui.components.AppLock
import com.pearsonmedia.lastlogged.ui.navigation.AppNavHost
import com.pearsonmedia.lastlogged.ui.navigation.NavRoutes
import com.pearsonmedia.lastlogged.ui.theme.LastLoggedTheme
import com.pearsonmedia.lastlogged.util.DeepLinks
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

@AndroidEntryPoint
class MainActivity : FragmentActivity() {

    @Inject lateinit var biometricService: BiometricService
    @Inject lateinit var syncService: SyncService
    @Inject lateinit var secureStorageService: SecureStorageService
    @Inject lateinit var analyticsService: AnalyticsService

    /**
     * Where the last link, widget tap or notification wants to go. Compose state, so
     * one that arrives while the app is open navigates too.
     */
    private var pendingDeepLink by mutableStateOf<DeepLinks.Target?>(null)
    private var lockResult by mutableStateOf<AuthenticationResult?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()
        super.onCreate(savedInstanceState)
        // A recreated activity still has the intent it was started with. Following it
        // again would throw away wherever the user has gone since.
        if (savedInstanceState == null) follow(intent)
        setSecure(biometricService.isEnabled.value)
        enableEdgeToEdge()
        setContent {
            val wallpaperColors by secureStorageService.wallpaperColors.collectAsState()
            LastLoggedTheme(dynamicColor = wallpaperColors) {
                val lockEnabled by biometricService.isEnabled.collectAsState()
                val isLocked by biometricService.isLocked.collectAsState()
                LaunchedEffect(lockEnabled) { setSecure(lockEnabled) }
                // Asks once by itself. After a cancel it's up to the button.
                LaunchedEffect(isLocked) { if (isLocked) withResumed { unlock() } }

                AppLock(isLocked, lockResult, onUnlock = ::unlock, onLeave = { moveTaskToBack(true) }) {
                    Surface(
                        modifier = Modifier.fillMaxSize(),
                        color = MaterialTheme.colorScheme.background
                    ) {
                        val navController = rememberNavController()
                        // Read once: a changed start destination would rebuild the graph.
                        val startDest = remember {
                            if (secureStorageService.getOnboardingCompleted()) {
                                NavRoutes.Home.route
                            } else {
                                NavRoutes.Onboarding.route
                            }
                        }
                        AppNavHost(
                            navController = navController,
                            startDestination = startDest,
                            deepLink = pendingDeepLink,
                            onDeepLinkHandled = { pendingDeepLink = null }
                        )
                    }
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        biometricService.onReturn()
    }

    override fun onResume() {
        super.onResume()
        syncService.syncOnForeground()
    }

    override fun onStop() {
        super.onStop()
        biometricService.onLeave()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        follow(intent)
    }

    private fun follow(intent: Intent) {
        // Reopened from Recents: Android sends the old link again, long after it was tapped.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        DeepLinks.parse(intent)?.let { pendingDeepLink = it }
        if (intent.getBooleanExtra(DeepLinks.EXTRA_FROM_WIDGET, false)) analyticsService.trackWidgetTapped()
    }

    private fun unlock() {
        lockResult = null
        biometricService.unlock(this) { lockResult = it }
    }

    /** Blanks the app in Recents and blocks screenshots. */
    private fun setSecure(secure: Boolean) {
        if (secure) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}
