package com.pearsonmedia.lastlogged.ui.templates

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import com.pearsonmedia.lastlogged.util.TemplateChoice

/** Every template under its category. Ones already added are ticked and can't be changed. */
fun LazyListScope.templateChecklist(
    selected: Set<TemplateChoice>,
    added: Set<TemplateChoice>,
    enabled: Boolean,
    onToggle: (TemplateChoice) -> Unit
) {
    CategoryTemplates.all.groupBy { it.category }.forEach { (category, choices) ->
        item(key = category) {
            Text(
                text = category,
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier
                    .padding(start = 16.dp, end = 16.dp, top = 20.dp, bottom = 4.dp)
                    .semantics { heading() }
            )
        }
        items(choices, key = { "${it.category}/${it.template.name}" }) { choice ->
            val isAdded = choice in added
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .toggleable(
                        value = isAdded || choice in selected,
                        enabled = enabled && !isAdded,
                        role = Role.Checkbox,
                        onValueChange = { onToggle(choice) }
                    )
                    .heightIn(min = 56.dp)
                    .padding(horizontal = 16.dp, vertical = 8.dp)
            ) {
                Checkbox(
                    checked = isAdded || choice in selected,
                    enabled = enabled && !isAdded,
                    onCheckedChange = null
                )
                Spacer(Modifier.width(16.dp))
                Column {
                    Text(choice.template.name, style = MaterialTheme.typography.bodyLarge)
                    Text(
                        text = if (isAdded) {
                            stringResource(R.string.template_added)
                        } else {
                            pluralStringResource(
                                R.plurals.reminder_every_days,
                                choice.template.reminderIntervalDays,
                                choice.template.reminderIntervalDays
                            )
                        },
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        }
    }
}
