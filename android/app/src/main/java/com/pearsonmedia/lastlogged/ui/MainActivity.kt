package com.pearsonmedia.lastlogged.ui

import android.content.Intent
import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.navigation.compose.rememberNavController
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.BiometricService
import com.pearsonmedia.lastlogged.service.SecureStorageService
import com.pearsonmedia.lastlogged.service.SyncService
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

    /**
     * Deep link the app was launched (or re-launched) with. Held as Compose
     * state so `onNewIntent` — which fires when the activity is already alive,
     * e.g. a widget tap — re-triggers navigation instead of being ignored.
     */
    private var pendingDeepLink by mutableStateOf<DeepLinks.Target?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingDeepLink = DeepLinks.parse(intent?.data)
        enableEdgeToEdge()
        setContent {
            LastLoggedTheme {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background
                ) {
                    val isUnlocked by biometricService.isUnlocked.collectAsState()

                    // Lock on background, trigger sync on foreground
                    LifecycleHandler(
                        onResume = {
                            syncService.syncOnForeground()
                            if (biometricService.isEnabled && !biometricService.isUnlocked.value) {
                                biometricService.authenticate(
                                    activity = this@MainActivity,
                                    onSuccess = { },
                                    onFailure = { }
                                )
                            }
                        },
                        onStop = {
                            biometricService.lock()
                        }
                    )

                    if (biometricService.isEnabled && !isUnlocked) {
                        LockScreen(
                            onAuthenticate = {
                                biometricService.authenticate(
                                    activity = this@MainActivity,
                                    onSuccess = { },
                                    onFailure = { }
                                )
                            }
                        )
                    } else {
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

    /**
     * A widget tap on an already-running app delivers a new Intent rather than
     * recreating the activity, so the deep link must be picked up here too.
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        DeepLinks.parse(intent.data)?.let { pendingDeepLink = it }
    }
}

@Composable
private fun LockScreen(onAuthenticate: () -> Unit) {
    Box(
        modifier = Modifier.fillMaxSize(),
        contentAlignment = Alignment.Center
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                text = stringResource(R.string.app_name),
                style = MaterialTheme.typography.headlineLarge,
                fontWeight = FontWeight.Bold
            )
            Spacer(modifier = Modifier.height(8.dp))
            Text(
                text = stringResource(R.string.locked),
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(modifier = Modifier.height(24.dp))
            Button(onClick = onAuthenticate) {
                Text(stringResource(R.string.unlock))
            }
        }
    }
}

@Composable
private fun LifecycleHandler(
    onResume: () -> Unit = {},
    onStop: () -> Unit = {}
) {
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> onResume()
                Lifecycle.Event.ON_STOP -> onStop()
                else -> { }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
        }
    }
}
