package com.pearsonmedia.lastlogged.ui.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerCategory
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.ui.components.LoadingState
import com.pearsonmedia.lastlogged.ui.components.LogFeedback
import com.pearsonmedia.lastlogged.ui.components.LogSheet
import com.pearsonmedia.lastlogged.ui.components.MessageState
import com.pearsonmedia.lastlogged.ui.components.NotificationRationale
import com.pearsonmedia.lastlogged.ui.components.SectionTitle
import com.pearsonmedia.lastlogged.ui.components.contentWidth
import com.pearsonmedia.lastlogged.ui.components.groupShape
import com.pearsonmedia.lastlogged.ui.components.rememberNow
import com.pearsonmedia.lastlogged.util.TimeFormatUtil

/** Where Home can lead. */
class HomeNavigation(
    val toSettings: () -> Unit = {},
    val toAddTracker: () -> Unit = {},
    val toEdit: (String) -> Unit = {},
    val toDetail: (String) -> Unit = {},
    val toTemplates: () -> Unit = {},
    val toCategories: () -> Unit = {},
    val toArchived: () -> Unit = {},
    val toPaywall: () -> Unit = {},
    val toAuth: () -> Unit = {}
)

/**
 * @param showOverdue a notification asked for what's due; [onOverdueShown] once the filter is on.
 * @param selectedId the tracker open beside the list on a wide screen.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen(
    navigation: HomeNavigation,
    showOverdue: Boolean = false,
    onOverdueShown: () -> Unit = {},
    selectedId: String? = null,
    viewModel: HomeViewModel = hiltViewModel()
) {
    val data by viewModel.data.collectAsState()
    val view by viewModel.view.collectAsState()
    val undoOffer by viewModel.undoOffer.collectAsState()
    val askForNotifications by viewModel.askForNotifications.collectAsState()
    val error by viewModel.error.collectAsState()
    val isRefreshing by viewModel.isRefreshing.collectAsState()
    val sessionExpired by viewModel.sessionExpired.collectAsState()
    val now = rememberNow()

    var searching by rememberSaveable { mutableStateOf(false) }
    var query by rememberSaveable { mutableStateOf("") }
    var loggingId by rememberSaveable { mutableStateOf<String?>(null) }
    val addTracker = { if (viewModel.canAddTracker()) navigation.toAddTracker() else navigation.toPaywall() }

    LaunchedEffect(showOverdue) {
        if (showOverdue) {
            viewModel.showOverdue()
            query = ""
            searching = false
            onOverdueShown()
        }
    }
    val stopSearching = {
        searching = false
        query = ""
    }
    BackHandler(enabled = searching, onBack = stopSearching)

    val ready = data as? HomeData.Ready
    val hasTrackers = ready != null && ready.items.isNotEmpty()
    val list = ready?.let { remember(it, view, query, now) { HomeList.of(it.items, it.categories, view, query, now) } }
    val scrollBehavior = TopAppBarDefaults.pinnedScrollBehavior()

    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = {
            val insets = WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top)
            if (searching) {
                TopAppBar(
                    title = { SearchField(query, onQueryChange = { query = it }) },
                    navigationIcon = {
                        IconButton(onClick = stopSearching) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.close_search))
                        }
                    },
                    windowInsets = insets,
                    scrollBehavior = scrollBehavior
                )
            } else {
                TopAppBar(
                    title = {
                        Text(
                            stringResource(R.string.home_title),
                            style = MaterialTheme.typography.headlineSmall,
                            modifier = Modifier.semantics { heading() }
                        )
                    },
                    actions = {
                        if (hasTrackers) {
                            IconButton(onClick = { searching = true }) {
                                Icon(Icons.Default.Search, stringResource(R.string.search_trackers))
                            }
                            SortMenu(view.sort) { viewModel.setView(view.copy(sort = it)) }
                        }
                        MoreMenu(navigation)
                    },
                    windowInsets = insets,
                    scrollBehavior = scrollBehavior
                )
            }
        },
        floatingActionButton = {
            if (hasTrackers && !searching) {
                ExtendedFloatingActionButton(
                    onClick = addTracker,
                    icon = { Icon(Icons.Default.Add, contentDescription = null) },
                    text = { Text(stringResource(R.string.new_tracker)) },
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary
                )
            }
        },
        snackbarHost = {
            LogFeedback(
                undoOffer, error, viewModel::undo, viewModel::onUndoExpired, viewModel::dismissError
            )
        }
    ) { padding ->
        val direction = LocalLayoutDirection.current
        Column(
            Modifier
                .fillMaxSize()
                .padding(
                    top = padding.calculateTopPadding(),
                    start = padding.calculateStartPadding(direction),
                    end = padding.calculateEndPadding(direction)
                )
                .consumeWindowInsets(padding)
        ) {
            if (sessionExpired) SessionExpiredBanner(onSignIn = navigation.toAuth)
            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = viewModel::refresh,
                modifier = Modifier.fillMaxSize()
            ) {
                when {
                    data is HomeData.Loading -> LoadingState()
                    list == null -> MessageState(
                        title = stringResource(R.string.load_failed_title),
                        body = stringResource(R.string.load_failed_body),
                        actionLabel = stringResource(R.string.retry),
                        onAction = viewModel::retry
                    )
                    !hasTrackers -> EmptyState(addTracker, navigation.toTemplates)
                    else -> TrackerList(
                        list = list,
                        view = view,
                        query = query,
                        now = now,
                        selectedId = selectedId,
                        bottomPadding = padding.calculateBottomPadding(),
                        onViewChange = viewModel::setView,
                        colorOf = { item -> ready.categories.firstOrNull { it.id == item.categoryId } },
                        actionsFor = { item, index, count ->
                            val canMove = view.sort == HomeSort.CUSTOM && !view.isFiltered && query.isBlank()
                            TrackerRowActions(
                                open = { navigation.toDetail(item.id) },
                                log = { viewModel.logCompletion(item) },
                                logWithDetails = { loggingId = item.id },
                                edit = { navigation.toEdit(item.id) },
                                archive = { viewModel.archiveItem(item) },
                                moveUp = { viewModel.move(item, -1) }.takeIf { canMove && index > 0 },
                                moveDown = { viewModel.move(item, 1) }.takeIf { canMove && index < count - 1 }
                            )
                        }
                    )
                }
            }
        }
    }

    ready?.items?.firstOrNull { it.id == loggingId }?.let { item ->
        LogSheet(
            trackerName = item.name,
            onDismiss = { loggingId = null },
            onLog = { completedAt, notes ->
                viewModel.logCompletion(item, completedAt, notes)
                loggingId = null
            }
        )
    }

    if (askForNotifications) NotificationRationale(onAnswered = viewModel::onNotificationsAnswered)
}

@Composable
private fun TrackerList(
    list: HomeList,
    view: HomeView,
    query: String,
    now: Long,
    selectedId: String?,
    bottomPadding: Dp,
    onViewChange: (HomeView) -> Unit,
    colorOf: (TrackerItem) -> TrackerCategory?,
    actionsFor: (TrackerItem, index: Int, count: Int) -> TrackerRowActions
) {
    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
        // Room for the button, so it never covers the last row.
        contentPadding = PaddingValues(bottom = bottomPadding + 96.dp)
    ) {
        if (query.isBlank()) item(key = "summary") { Summary(list, now) }
        item(key = "filters") { Filters(list, view, onViewChange) }
        if (list.isEmpty) {
            item(key = "nothing") {
                Column(Modifier.contentWidth().padding(top = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        text = when {
                            query.isNotBlank() -> stringResource(R.string.no_trackers_found, query.trim())
                            view.overdueOnly -> stringResource(R.string.nothing_overdue)
                            else -> stringResource(R.string.no_trackers_match)
                        },
                        style = MaterialTheme.typography.bodyLarge,
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
                    )
                    if (view.isFiltered) {
                        TextButton(onClick = { onViewChange(HomeView(view.sort)) }) {
                            Text(stringResource(R.string.show_all))
                        }
                    }
                }
            }
        }
        list.sections.forEach { section ->
            section.category?.let { category ->
                item(key = "header_${category.id}") {
                    SectionTitle(category.name, Modifier.contentWidth())
                }
            }
            itemsIndexed(section.items, key = { _, item -> item.id }) { index, item ->
                TrackerRow(
                    item = item,
                    category = colorOf(item),
                    now = now,
                    actions = actionsFor(item, index, section.items.size),
                    shape = groupShape(index, section.items.size),
                    isSelected = item.id == selectedId,
                    modifier = Modifier
                        .contentWidth()
                        .animateItem()
                )
            }
        }
    }
}

/** The answer to "is there anything I should do?", before any reading of rows. */
@Composable
private fun Summary(list: HomeList, now: Long) {
    val resources = LocalResources.current
    Column(
        Modifier
            .contentWidth(20.dp)
            .padding(top = 8.dp, bottom = 8.dp)
            .semantics(mergeDescendants = true) { heading() }
    ) {
        Text(
            text = if (list.dueCount == 0) stringResource(R.string.summary_nothing_due)
            else pluralStringResource(R.plurals.notification_summary, list.dueCount, list.dueCount),
            style = MaterialTheme.typography.headlineMedium
        )
        list.next?.let {
            Text(
                text = stringResource(
                    R.string.summary_next,
                    it.name,
                    TimeFormatUtil.status(resources, it.lastCompletedAt, it.reminderIntervalDays, now)
                        .replaceFirstChar(Char::lowercase)
                ),
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun Filters(list: HomeList, view: HomeView, onChange: (HomeView) -> Unit) {
    Row(
        modifier = Modifier
            .contentWidth(0.dp)
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        FilterOption(stringResource(R.string.overdue_filter), view.overdueOnly) {
            onChange(view.copy(overdueOnly = !view.overdueOnly))
        }
        if (list.usedCategories.size > 1) list.usedCategories.forEach { category ->
            FilterOption(category.name, view.categoryId == category.id) {
                onChange(view.copy(categoryId = category.id.takeIf { view.categoryId != it }))
            }
        }
    }
}

@Composable
private fun FilterOption(label: String, isSelected: Boolean, onClick: () -> Unit) {
    FilterChip(
        selected = isSelected,
        onClick = onClick,
        label = { Text(label) },
        leadingIcon = if (isSelected) {
            { Icon(Icons.Default.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
        } else {
            null
        }
    )
}

@Composable
private fun SearchField(query: String, onQueryChange: (String) -> Unit) {
    val focus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    LaunchedEffect(Unit) { focus.requestFocus() }
    TextField(
        value = query,
        onValueChange = onQueryChange,
        placeholder = { Text(stringResource(R.string.search_trackers)) },
        singleLine = true,
        trailingIcon = {
            if (query.isNotEmpty()) {
                IconButton(onClick = { onQueryChange("") }) {
                    Icon(Icons.Default.Close, stringResource(R.string.clear_search))
                }
            }
        },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focusManager.clearFocus() }),
        colors = TextFieldDefaults.colors(
            focusedContainerColor = Color.Transparent,
            unfocusedContainerColor = Color.Transparent,
            focusedIndicatorColor = Color.Transparent,
            unfocusedIndicatorColor = Color.Transparent
        ),
        modifier = Modifier
            .fillMaxWidth()
            .focusRequester(focus)
    )
}

@Composable
private fun SortMenu(current: HomeSort, onSelect: (HomeSort) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) {
            Icon(Icons.AutoMirrored.Filled.Sort, stringResource(R.string.sort_by))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            HomeSort.entries.forEach { sort ->
                DropdownMenuItem(
                    text = {
                        Text(
                            stringResource(
                                when (sort) {
                                    HomeSort.MOST_OVERDUE -> R.string.sort_most_overdue
                                    HomeSort.NAME -> R.string.sort_name
                                    HomeSort.CUSTOM -> R.string.sort_custom
                                }
                            )
                        )
                    },
                    trailingIcon = if (sort == current) {
                        { Icon(Icons.Default.Check, contentDescription = null) }
                    } else {
                        null
                    },
                    onClick = {
                        open = false
                        onSelect(sort)
                    },
                    modifier = Modifier.semantics { selected = sort == current }
                )
            }
        }
    }
}

@Composable
private fun MoreMenu(navigation: HomeNavigation) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) {
            Icon(Icons.Default.MoreVert, stringResource(R.string.more_options))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            listOf(
                R.string.add_from_templates to navigation.toTemplates,
                R.string.categories_title to navigation.toCategories,
                R.string.archived_title to navigation.toArchived,
                R.string.settings_title to navigation.toSettings
            ).forEach { (label, go) ->
                DropdownMenuItem(
                    text = { Text(stringResource(label)) },
                    onClick = {
                        open = false
                        go()
                    }
                )
            }
        }
    }
}

/** The account's data is still here, but nothing syncs until the user signs in again. */
@Composable
private fun SessionExpiredBanner(onSignIn: () -> Unit) {
    Surface(
        color = MaterialTheme.colorScheme.secondaryContainer,
        contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier
                .padding(start = 16.dp, end = 8.dp, top = 4.dp, bottom = 4.dp)
                .semantics { liveRegion = LiveRegionMode.Polite }
        ) {
            Icon(Icons.Default.CloudOff, contentDescription = null, modifier = Modifier.size(20.dp))
            Text(
                text = stringResource(R.string.session_expired),
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.weight(1f)
            )
            TextButton(onClick = onSignIn) { Text(stringResource(R.string.sign_in)) }
        }
    }
}

@Composable
private fun EmptyState(onAddTracker: () -> Unit, onAddFromTemplates: () -> Unit) {
    MessageState(
        title = stringResource(R.string.empty_state_title),
        body = stringResource(R.string.empty_state_message),
        actionLabel = stringResource(R.string.empty_state_cta),
        onAction = onAddTracker,
        secondary = {
            Spacer(Modifier.height(4.dp))
            TextButton(onClick = onAddFromTemplates) { Text(stringResource(R.string.add_from_templates)) }
        },
        illustration = {
            Icon(
                painterResource(R.drawable.ic_brand_mark),
                contentDescription = null,
                tint = Color.Unspecified,
                modifier = Modifier.size(96.dp)
            )
            Spacer(Modifier.height(24.dp))
        }
    )
}
