package com.pearsonmedia.lastlogged.ui.templates

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.contentWidth
import com.pearsonmedia.lastlogged.ui.home.SaveState

@Composable
fun TemplatesScreen(
    onNavigateBack: () -> Unit,
    onNavigateToPaywall: () -> Unit,
    viewModel: TemplatesViewModel = hiltViewModel()
) {
    val selected by viewModel.selected.collectAsState()
    val added by viewModel.added.collectAsState()
    val saveState by viewModel.saveState.collectAsState()
    val isSaving = saveState == SaveState.SAVING || saveState == SaveState.SAVED

    LaunchedEffect(saveState) {
        when (saveState) {
            SaveState.SAVED -> onNavigateBack()
            SaveState.LIMIT_REACHED -> {
                viewModel.onLimitShown()
                onNavigateToPaywall()
            }
            else -> Unit
        }
    }

    AppScaffold(
        title = stringResource(R.string.add_from_templates),
        onBack = onNavigateBack,
        bottomBar = {
            Box(
                Modifier
                    .fillMaxWidth()
                    .background(MaterialTheme.colorScheme.surfaceContainer)
                    .windowInsetsPadding(
                        WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom)
                    ),
                contentAlignment = Alignment.Center
            ) { Column(Modifier.contentWidth().padding(vertical = 12.dp)) {
                if (saveState == SaveState.FAILED) {
                    Text(
                        stringResource(R.string.error_templates_failed),
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier.padding(bottom = 8.dp)
                    )
                }
                Button(
                    onClick = viewModel::add,
                    enabled = selected.isNotEmpty() && !isSaving,
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 52.dp)
                ) {
                    Text(
                        if (selected.isEmpty()) stringResource(R.string.templates_choose)
                        else pluralStringResource(R.plurals.templates_add, selected.size, selected.size)
                    )
                }
            } }
        }
    ) { padding ->
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = padding,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            templateChecklist(selected, added, enabled = !isSaving, onToggle = viewModel::toggle)
        }
    }
}
