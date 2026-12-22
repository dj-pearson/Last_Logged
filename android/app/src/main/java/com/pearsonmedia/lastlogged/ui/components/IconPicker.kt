package com.pearsonmedia.lastlogged.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun IconPickerSheet(selected: String, onDismiss: () -> Unit, onSelect: (String) -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) { IconPicker(selected, onSelect) }
}

@Composable
fun IconPicker(selected: String, onSelect: (String) -> Unit, modifier: Modifier = Modifier) {
    val resources = LocalResources.current
    var query by rememberSaveable { mutableStateOf("") }
    val current = TrackerIcons.find(selected)

    Column(modifier.fillMaxWidth()) {
        Text(
            stringResource(R.string.choose_icon),
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier
                .padding(horizontal = 20.dp)
                .semantics { heading() }
        )
        OutlinedTextField(
            value = query,
            onValueChange = { query = it },
            label = { Text(stringResource(R.string.search_icons)) },
            leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 12.dp)
        )
        val groups = TrackerIcons.groups.mapNotNull { group ->
            val icons = group.icons.filter { icon ->
                query.isBlank() || resources.getString(icon.label).contains(query.trim(), ignoreCase = true) ||
                    resources.getString(group.title).contains(query.trim(), ignoreCase = true)
            }
            (group to icons).takeIf { icons.isNotEmpty() }
        }
        if (groups.isEmpty()) {
            Text(stringResource(R.string.no_icons_found, query.trim()), modifier = Modifier.padding(20.dp))
        }
        LazyVerticalGrid(
            columns = GridCells.Adaptive(56.dp),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier
                .selectableGroup()
                .navigationBarsPadding()
        ) {
            groups.forEach { (group, icons) ->
                item(key = "group_${group.title}", span = { GridItemSpan(maxLineSpan) }) {
                    Text(
                        stringResource(group.title),
                        style = MaterialTheme.typography.titleSmall,
                        modifier = Modifier
                            .padding(start = 4.dp, top = 12.dp, bottom = 4.dp)
                            .semantics { heading() }
                    )
                }
                items(icons, key = { it.symbol }) { icon ->
                    val isSelected = icon == current
                    val label = stringResource(icon.label)
                    val colors = MaterialTheme.colorScheme
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(56.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(if (isSelected) colors.primary else colors.surfaceContainerLow)
                            .selectable(selected = isSelected, role = Role.RadioButton) { onSelect(icon.symbol) }
                            .semantics { contentDescription = label }
                    ) {
                        Icon(
                            icon.vector,
                            contentDescription = null,
                            tint = if (isSelected) colors.onPrimary else colors.onSurfaceVariant
                        )
                    }
                }
            }
        }
    }
}
