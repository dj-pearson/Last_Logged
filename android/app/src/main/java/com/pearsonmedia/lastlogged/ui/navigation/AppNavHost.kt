package com.pearsonmedia.lastlogged.ui.navigation

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.navArgument
import com.pearsonmedia.lastlogged.ui.auth.AuthScreen
import com.pearsonmedia.lastlogged.ui.components.PaywallReason
import com.pearsonmedia.lastlogged.ui.components.PaywallScreen
import com.pearsonmedia.lastlogged.ui.detail.TrackerDetailScreen
import com.pearsonmedia.lastlogged.ui.home.AddTrackerScreen
import com.pearsonmedia.lastlogged.ui.home.HomeScreen
import com.pearsonmedia.lastlogged.ui.templates.TemplatesScreen
import com.pearsonmedia.lastlogged.ui.onboarding.OnboardingScreen
import com.pearsonmedia.lastlogged.ui.settings.SettingsScreen
import com.pearsonmedia.lastlogged.util.DeepLinks

@Composable
fun AppNavHost(
    navController: NavHostController,
    startDestination: String = NavRoutes.Home.route,
    deepLink: DeepLinks.Target? = null,
    onDeepLinkHandled: () -> Unit = {}
) {
    // Routed here rather than through NavHost's own deepLinks so the target is
    // validated by DeepLinks.parse first: an unrecognised or malformed link
    // resolves to null upstream and simply leaves the user on the start
    // destination instead of navigating to a bogus route.
    LaunchedEffect(deepLink) {
        if (deepLink != null) {
            navController.open(deepLink)
            onDeepLinkHandled()
        }
    }

    val showPlans = { from: String -> navController.navigate(NavRoutes.Paywall.createRoute(from)) }

    NavHost(
        navController = navController,
        startDestination = startDestination
    ) {
        composable(NavRoutes.Onboarding.route) {
            OnboardingScreen(
                onComplete = {
                    navController.navigate(NavRoutes.Paywall.createRoute(NavRoutes.Paywall.FROM_ONBOARDING)) {
                        popUpTo(NavRoutes.Onboarding.route) { inclusive = true }
                    }
                }
            )
        }

        composable(
            route = NavRoutes.Paywall.route,
            arguments = listOf(
                navArgument("from") {
                    type = NavType.StringType
                    defaultValue = NavRoutes.Paywall.FROM_SETTINGS
                }
            )
        ) { entry ->
            val from = entry.arguments?.getString("from")
            PaywallScreen(
                reason = if (from == NavRoutes.Paywall.FROM_LIMIT) {
                    PaywallReason.TRACKER_LIMIT
                } else {
                    PaywallReason.BROWSING
                },
                offerFreePlan = from == NavRoutes.Paywall.FROM_ONBOARDING,
                onDismiss = {
                    // Reachable from two places now: onboarding (nothing to pop —
                    // onboarding removes itself) and Settings (pop back to it).
                    if (!navController.popBackStack()) {
                        navController.navigate(NavRoutes.Home.route) {
                            popUpTo(NavRoutes.Paywall.route) { inclusive = true }
                        }
                    }
                }
            )
        }

        composable(NavRoutes.Home.route) { entry ->
            val overdueOnly by entry.savedStateHandle.getStateFlow(OVERDUE_ONLY, false).collectAsState()
            HomeScreen(
                onNavigateToSettings = { navController.navigate(NavRoutes.Settings.route) },
                onNavigateToAddTracker = { navController.navigate(NavRoutes.AddTracker.route) },
                onNavigateToDetail = { trackerId ->
                    navController.navigate(NavRoutes.TrackerDetail.createRoute(trackerId))
                },
                onNavigateToTemplates = { navController.navigate(NavRoutes.Templates.route) },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_LIMIT) },
                onNavigateToAuth = { navController.navigate(NavRoutes.Auth.route) },
                overdueOnly = overdueOnly,
                onShowAll = { entry.savedStateHandle[OVERDUE_ONLY] = false }
            )
        }

        composable(NavRoutes.Settings.route) {
            SettingsScreen(
                onNavigateBack = { navController.popBackStack() },
                onNavigateToAuth = { navController.navigate(NavRoutes.Auth.route) },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_SETTINGS) },
                onAccountDeleted = {
                    navController.navigate(NavRoutes.Onboarding.route) {
                        popUpTo(navController.graph.id) { inclusive = true }
                    }
                }
            )
        }

        composable(NavRoutes.Auth.route) {
            AuthScreen(
                onNavigateBack = { navController.popBackStack() }
            )
        }

        composable(NavRoutes.Templates.route) {
            TemplatesScreen(
                onNavigateBack = { navController.popBackStack() },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_LIMIT) }
            )
        }

        composable(NavRoutes.AddTracker.route) {
            AddTrackerScreen(
                onNavigateBack = { navController.popBackStack() },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_LIMIT) },
                editingTrackerId = null
            )
        }

        composable(
            route = NavRoutes.EditTracker.route,
            arguments = listOf(navArgument("trackerId") { type = NavType.StringType })
        ) { backStackEntry ->
            val trackerId = backStackEntry.arguments?.getString("trackerId") ?: return@composable
            AddTrackerScreen(
                onNavigateBack = { navController.popBackStack() },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_LIMIT) },
                editingTrackerId = trackerId
            )
        }

        composable(
            route = NavRoutes.TrackerDetail.route,
            arguments = listOf(navArgument("trackerId") { type = NavType.StringType })
        ) { backStackEntry ->
            val trackerId = backStackEntry.arguments?.getString("trackerId") ?: return@composable
            // The ViewModel reads the id from the same argument.
            TrackerDetailScreen(
                onNavigateBack = { if (!navController.popBackStack()) navController.goHome() },
                onNavigateHome = { navController.goHome() },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_SETTINGS) },
                onNavigateToEdit = {
                    navController.navigate(NavRoutes.EditTracker.createRoute(trackerId))
                }
            )
        }
    }
}

private const val OVERDUE_ONLY = "overdue_only"

private fun NavHostController.goHome() {
    if (!popBackStack(NavRoutes.Home.route, inclusive = false)) {
        navigate(NavRoutes.Home.route) { popUpTo(graph.id) { inclusive = true } }
    }
}

/** Links wait their turn: until setup is finished there's nothing to open. */
private fun NavHostController.open(target: DeepLinks.Target) {
    if (currentDestination?.route == NavRoutes.Onboarding.route) return
    when (target) {
        DeepLinks.Target.Home -> goHome()
        DeepLinks.Target.Overdue -> {
            goHome()
            getBackStackEntry(NavRoutes.Home.route).savedStateHandle[OVERDUE_ONLY] = true
        }
        DeepLinks.Target.Premium -> navigate(NavRoutes.Paywall.createRoute(NavRoutes.Paywall.FROM_SETTINGS))
        is DeepLinks.Target.TrackerDetail -> {
            val isOpen = currentDestination?.route == NavRoutes.TrackerDetail.route &&
                currentBackStackEntry?.arguments?.getString("trackerId") == target.trackerId
            if (!isOpen) navigate(NavRoutes.TrackerDetail.createRoute(target.trackerId))
        }
    }
}
