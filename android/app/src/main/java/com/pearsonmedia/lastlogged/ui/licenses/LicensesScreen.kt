package com.pearsonmedia.lastlogged.ui.licenses

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.GroupRow
import com.pearsonmedia.lastlogged.ui.components.LoadingState
import com.pearsonmedia.lastlogged.ui.components.contentWidth
import com.pearsonmedia.lastlogged.ui.components.groupShape
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The open source software and fonts in the app, with each license in full. */
@Composable
fun LicensesScreen(onNavigateBack: () -> Unit) {
    val context = LocalContext.current
    val components by produceState<List<LicensedComponent>?>(null) {
        value = withContext(Dispatchers.IO) { Licenses.load(context) }
    }
    var shown by remember { mutableStateOf<LicensedComponent?>(null) }

    AppScaffold(title = stringResource(R.string.licenses), onBack = onNavigateBack) { padding ->
        val list = components
        if (list == null) {
            LoadingState(Modifier.padding(padding))
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = padding,
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                itemsIndexed(list, key = { _, component -> component.name }) { index, component ->
                    Box(
                        Modifier
                            .contentWidth()
                            .clip(groupShape(index, list.size))
                    ) {
                        GroupRow(component.name, supporting = component.license, onClick = { shown = component })
                    }
                }
            }
        }
    }

    shown?.let { component ->
        AlertDialog(
            onDismissRequest = { shown = null },
            title = { Text(component.name) },
            text = {
                Text(
                    component.text,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.verticalScroll(rememberScrollState())
                )
            },
            confirmButton = { TextButton(onClick = { shown = null }) { Text(stringResource(R.string.close)) } }
        )
    }
}
