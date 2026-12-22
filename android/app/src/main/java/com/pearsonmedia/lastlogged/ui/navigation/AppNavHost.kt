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
import com.pearsonmedia.lastlogged.ui.archived.ArchivedScreen
import com.pearsonmedia.lastlogged.ui.auth.AuthScreen
import com.pearsonmedia.lastlogged.ui.categories.CategoriesScreen
import com.pearsonmedia.lastlogged.ui.components.PaywallReason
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
            val showOverdue by entry.savedStateHandle.getStateFlow(SHOW_OVERDUE, false).collectAsState()
            val openId by entry.savedStateHandle.getStateFlow<String?>(OPEN_TRACKER, null).collectAsState()
            HomeWithDetail(
                openId = openId,
                onOpen = { entry.savedStateHandle[OPEN_TRACKER] = it },
                onOpenFullScreen = { navController.navigate(NavRoutes.TrackerDetail.createRoute(it)) },
                detail = { id ->
                    TrackerDetailScreen(
                        onNavigateBack = null,
                        onNavigateHome = { entry.savedStateHandle[OPEN_TRACKER] = null },
                        onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_SETTINGS) },
                        onNavigateToEdit = { navController.navigate(NavRoutes.EditTracker.createRoute(id)) }
                    )
                }
            ) { openDetail, selectedId ->
                HomeScreen(
                    navigation = HomeNavigation(
                        toSettings = { navController.navigate(NavRoutes.Settings.route) },
                        toAddTracker = { navController.navigate(NavRoutes.AddTracker.route) },
                        toEdit = { navController.navigate(NavRoutes.EditTracker.createRoute(it)) },
                        toDetail = openDetail,
                        toTemplates = { navController.navigate(NavRoutes.Templates.route) },
                        toCategories = { navController.navigate(NavRoutes.Categories.route) },
                        toArchived = { navController.navigate(NavRoutes.Archived.route) },
                        toPaywall = { showPlans(NavRoutes.Paywall.FROM_LIMIT) },
                        toAuth = { navController.navigate(NavRoutes.Auth.route) }
                    ),
                    showOverdue = showOverdue,
                    onOverdueShown = { entry.savedStateHandle[SHOW_OVERDUE] = false },
                    selectedId = selectedId
                )
            }
        }

        composable(NavRoutes.Settings.route) {
            SettingsScreen(
                SettingsNavigation(
                    back = { navController.popBackStack() },
                    toAuth = { navController.navigate(NavRoutes.Auth.route) },
                    toPaywall = { showPlans(NavRoutes.Paywall.FROM_SETTINGS) },
                    toCategories = { navController.navigate(NavRoutes.Categories.route) },
                    toArchived = { navController.navigate(NavRoutes.Archived.route) },
                    toLicenses = { navController.navigate(NavRoutes.Licenses.route) },
                    afterAccountDeleted = {
                        navController.navigate(NavRoutes.Onboarding.route) {
                            popUpTo(navController.graph.id) { inclusive = true }
                        }
                    }
                )
            )
        }

        composable(NavRoutes.Categories.route) {
            CategoriesScreen(onNavigateBack = { navController.popBackStack() })
        }

        composable(NavRoutes.Archived.route) {
            ArchivedScreen(
                onNavigateBack = { navController.popBackStack() },
                onNavigateToDetail = { navController.navigate(NavRoutes.TrackerDetail.createRoute(it)) },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_LIMIT) }
            )
        }

        composable(NavRoutes.Licenses.route) {
            LicensesScreen(onNavigateBack = { navController.popBackStack() })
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
                onNavigateToCategories = { navController.navigate(NavRoutes.Categories.route) }
            )
        }

        composable(
            route = NavRoutes.EditTracker.route,
            arguments = listOf(navArgument("trackerId") { type = NavType.StringType })
        ) {
            // The ViewModel reads the id from the same argument.
            AddTrackerScreen(
                onNavigateBack = { navController.popBackStack() },
                onNavigateToPaywall = { showPlans(NavRoutes.Paywall.FROM_LIMIT) },
                onNavigateToCategories = { navController.navigate(NavRoutes.Categories.route) }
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

private const val SHOW_OVERDUE = "show_overdue"
private const val OPEN_TRACKER = "open_tracker"

private fun NavHostController.goHome() {
    if (currentDestination?.route == NavRoutes.Home.route) return
    if (!popBackStack(NavRoutes.Home.route, inclusive = false)) {
        navigate(NavRoutes.Home.route) { popUpTo(graph.id) { inclusive = true } }
    }
}

/** Ignored until setup is finished: there's nothing to open yet. */
private fun NavHostController.open(target: DeepLinks.Target) {
    if (currentDestination?.route == NavRoutes.Onboarding.route) return
    when (target) {
        DeepLinks.Target.Home -> goHome()
        DeepLinks.Target.Overdue -> {
            goHome()
            getBackStackEntry(NavRoutes.Home.route).savedStateHandle[SHOW_OVERDUE] = true
        }
        DeepLinks.Target.Premium -> navigate(NavRoutes.Paywall.createRoute(NavRoutes.Paywall.FROM_SETTINGS))
        is DeepLinks.Target.TrackerDetail -> {
            val isOpen = currentDestination?.route == NavRoutes.TrackerDetail.route &&
                currentBackStackEntry?.arguments?.getString("trackerId") == target.trackerId
            if (!isOpen) navigate(NavRoutes.TrackerDetail.createRoute(target.trackerId))
        }
    }
}
