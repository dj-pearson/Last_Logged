package com.pearsonmedia.lastlogged.ui.navigation

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.width
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.ui.components.MessageState

/** Material's "expanded" width: a tablet on its side, or a large window. */
private val ListDetailWidth: Dp = 840.dp
private val ListWidth: Dp = 420.dp
private const val NOTHING_OPEN = "nothing_open"

/**
 * Home by itself, or with the open tracker beside it when the window is wide enough.
 *
 * @param openId the tracker in the second pane, kept by the caller so it survives rotation.
 * @param detail draws the second pane, each tracker with its own back stack entry around it.
 * @param home draws the list. It gets what a tap on a row does and which row is open.
 */
@Composable
fun HomeWithDetail(
    openId: String?,
    onOpen: (String?) -> Unit,
    onOpenFullScreen: (String) -> Unit,
    detail: @Composable (id: String) -> Unit,
    home: @Composable (openDetail: (String) -> Unit, selectedId: String?) -> Unit
) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        if (maxWidth < ListDetailWidth) {
            home(onOpenFullScreen, null)
            return@BoxWithConstraints
        }
        Row(Modifier.fillMaxSize()) {
            Box(Modifier.width(ListWidth).fillMaxHeight()) { home(onOpen, openId) }
            VerticalDivider()
            DetailPane(openId, detail, Modifier.weight(1f))
        }
    }
}

/** Its own NavHost, so each tracker gets its own ViewModel with its own id, as on a phone. */
@Composable
private fun DetailPane(
    openId: String?,
    detail: @Composable (id: String) -> Unit,
    modifier: Modifier
) {
    val panes = rememberNavController()
    NavHost(panes, startDestination = NOTHING_OPEN, modifier = modifier) {
        composable(NOTHING_OPEN) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                MessageState(stringResource(R.string.pick_tracker_title), stringResource(R.string.pick_tracker_body))
            }
        }
        composable(
            NavRoutes.TrackerDetail.route,
            arguments = listOf(navArgument("trackerId") { type = NavType.StringType })
        ) { entry ->
            detail(entry.arguments?.getString("trackerId").orEmpty())
        }
    }
    LaunchedEffect(openId) {
        val shown = panes.currentBackStackEntry?.arguments?.getString("trackerId")
        when {
            openId == shown -> Unit
            openId == null -> panes.popBackStack(NOTHING_OPEN, inclusive = false)
            else -> panes.navigate(NavRoutes.TrackerDetail.createRoute(openId)) { popUpTo(NOTHING_OPEN) }
        }
    }
}
