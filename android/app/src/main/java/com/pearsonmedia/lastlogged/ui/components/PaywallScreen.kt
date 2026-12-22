package com.pearsonmedia.lastlogged.ui.components

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.FreeTierLimits
import com.pearsonmedia.lastlogged.service.PackageInfo
import com.pearsonmedia.lastlogged.service.PlansState
import com.pearsonmedia.lastlogged.service.PurchaseOutcome
import com.pearsonmedia.lastlogged.util.UrlOpener

/** Why the paywall opened. */
enum class PaywallReason { BROWSING, TRACKER_LIMIT }

/**
 * @param offerFreePlan shows a "Continue with Free" button, for the end of onboarding
 * where there is no screen to go back to.
 */
@Composable
fun PaywallScreen(
    onDismiss: () -> Unit,
    reason: PaywallReason = PaywallReason.BROWSING,
    offerFreePlan: Boolean = false,
    viewModel: PaywallViewModel = hiltViewModel()
) {
    val plans by viewModel.plans.collectAsState()
    val isLoading by viewModel.isLoading.collectAsState()
    val error by viewModel.error.collectAsState()
    val outcome by viewModel.outcome.collectAsState()
    var chosenPackageId by rememberSaveable { mutableStateOf<String?>(null) }
    // Falls back to the preselected plan until the user picks one that exists.
    val selected = (plans as? PlansState.Ready)?.let { state ->
        state.plans.firstOrNull { it.identifier == chosenPackageId } ?: state.preselected
    }
    val context = LocalContext.current
    val activity = context.findActivity()
    val planText = PlanText(LocalResources.current)
    val dismiss = {
        viewModel.trackDismissed()
        onDismiss()
    }

    LaunchedEffect(outcome) {
        val message = when (outcome) {
            PurchaseOutcome.PURCHASED -> R.string.purchase_success
            PurchaseOutcome.RESTORED -> R.string.restore_success
            else -> return@LaunchedEffect
        }
        viewModel.consumeOutcome()
        Toast.makeText(context, message, Toast.LENGTH_LONG).show()
        onDismiss()
    }

    PurchaseNotice(outcome, viewModel::consumeOutcome)

    BackHandler(onBack = dismiss)
    AppScaffold(
        title = "",
        onBack = dismiss,
        navigationIcon = Icons.Default.Close,
        navigationLabel = stringResource(R.string.close)
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(padding)
                .padding(horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Column(modifier = Modifier.widthIn(max = 480.dp)) {
                Icon(
                    painterResource(R.drawable.ic_brand_mark),
                    contentDescription = null,
                    tint = Color.Unspecified,
                    modifier = Modifier.size(56.dp)
                )
                Spacer(modifier = Modifier.height(16.dp))
                Text(
                    text = stringResource(R.string.paywall_title),
                    style = MaterialTheme.typography.headlineMedium,
                    modifier = Modifier.semantics { heading() }
                )
                Spacer(modifier = Modifier.height(8.dp))
                Text(
                    text = if (reason == PaywallReason.TRACKER_LIMIT) {
                        pluralStringResource(
                            R.plurals.paywall_limit_reached, FreeTierLimits.MAX_TRACKERS, FreeTierLimits.MAX_TRACKERS
                        )
                    } else {
                        pluralStringResource(
                            R.plurals.paywall_subtitle, FreeTierLimits.MAX_TRACKERS, FreeTierLimits.MAX_TRACKERS
                        )
                    },
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )

                Spacer(modifier = Modifier.height(24.dp))
                Benefits()
                Spacer(modifier = Modifier.height(24.dp))

                when (val state = plans) {
                    PlansState.Loading -> CircularProgressIndicator(
                        modifier = Modifier
                            .align(Alignment.CenterHorizontally)
                            .padding(24.dp)
                    )
                    PlansState.Unavailable -> PlansUnavailable(onRetry = viewModel::retryPlans)
                    is PlansState.Ready -> PlanChoices(state.plans, selected, planText) {
                        chosenPackageId = it.identifier
                    }
                }

                Spacer(modifier = Modifier.height(20.dp))

                error?.let {
                    Text(
                        text = it,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier
                            .padding(bottom = 12.dp)
                            .semantics { liveRegion = LiveRegionMode.Polite }
                    )
                }

                Button(
                    onClick = {
                        if (activity != null && selected != null) viewModel.purchase(activity, selected.identifier)
                    },
                    enabled = !isLoading && activity != null && selected != null,
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 56.dp)
                ) {
                    if (isLoading) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(20.dp),
                            strokeWidth = 2.dp,
                            color = MaterialTheme.colorScheme.primary
                        )
                    } else {
                        Text(planText.buttonLabel(selected))
                    }
                }

                selected?.let {
                    Text(
                        text = planText.terms(it),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(top = 12.dp)
                    )
                }

                Spacer(modifier = Modifier.height(12.dp))
                if (offerFreePlan) {
                    OutlinedButton(
                        onClick = dismiss,
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                    ) { Text(stringResource(R.string.continue_with_free)) }
                }

                TextButton(
                    onClick = viewModel::restorePurchases,
                    enabled = !isLoading,
                    modifier = Modifier.align(Alignment.CenterHorizontally)
                ) { Text(stringResource(R.string.restore_purchases)) }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.Center
                ) {
                    TextButton(onClick = { UrlOpener.openTerms(context) }) { Text(stringResource(R.string.terms_short)) }
                    TextButton(onClick = { UrlOpener.openPrivacy(context) }) { Text(stringResource(R.string.privacy_short)) }
                }
                Spacer(modifier = Modifier.height(24.dp))
            }
        }
    }
}

@Composable
private fun PurchaseNotice(outcome: PurchaseOutcome?, onDismiss: () -> Unit) {
    val (title, body) = when (outcome) {
        PurchaseOutcome.PENDING -> R.string.purchase_pending_title to R.string.purchase_pending_body
        PurchaseOutcome.NOTHING_TO_RESTORE -> R.string.restore_nothing_title to R.string.restore_nothing_body
        else -> return
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(title)) },
        text = { Text(stringResource(body)) },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.ok)) } }
    )
}

/** Every line here is enforced somewhere: the repository, the history list and the widget. */
@Composable
private fun Benefits() {
    val free = FreeTierLimits
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Benefit(
            stringResource(R.string.benefit_trackers),
            stringResource(R.string.benefit_trackers_free, free.MAX_TRACKERS)
        )
        Benefit(
            stringResource(R.string.benefit_history),
            pluralStringResource(R.plurals.benefit_history_free, free.MAX_HISTORY_PER_ITEM, free.MAX_HISTORY_PER_ITEM)
        )
        Benefit(stringResource(R.string.benefit_widgets), stringResource(R.string.benefit_widgets_free))
    }
}

@Composable
private fun Benefit(title: String, freePlan: String) {
    Row(modifier = Modifier.semantics(mergeDescendants = true) {}) {
        Icon(
            imageVector = Icons.Default.Check,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(24.dp)
        )
        Spacer(modifier = Modifier.width(12.dp))
        Column {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Text(
                freePlan,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun PlanChoices(
    plans: List<PackageInfo>,
    selected: PackageInfo?,
    planText: PlanText,
    onSelect: (PackageInfo) -> Unit
) {
    Column(
        modifier = Modifier.selectableGroup(),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        plans.forEach { plan ->
            val isSelected = plan == selected
            val shape = RoundedCornerShape(16.dp)
            Surface(
                shape = shape,
                color = if (isSelected) MaterialTheme.colorScheme.primaryContainer
                else MaterialTheme.colorScheme.surfaceContainerLow,
                border = BorderStroke(
                    if (isSelected) 2.dp else 1.dp,
                    if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .selectable(selected = isSelected, role = Role.RadioButton) { onSelect(plan) }
            ) {
                Row(modifier = Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(selected = isSelected, onClick = null)
                    Spacer(modifier = Modifier.width(16.dp))
                    Column {
                        Text(planText.name(plan), style = MaterialTheme.typography.titleMedium)
                        Text(planText.price(plan), style = MaterialTheme.typography.bodyLarge)
                        planText.details(plan).forEach {
                            Text(
                                it,
                                style = MaterialTheme.typography.bodyMedium
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PlansUnavailable(onRetry: () -> Unit) {
    Column(modifier = Modifier.padding(vertical = 8.dp)) {
        Text(
            text = stringResource(R.string.plans_unavailable),
            style = MaterialTheme.typography.bodyMedium
        )
        Spacer(modifier = Modifier.height(8.dp))
        OutlinedButton(onClick = onRetry) { Text(stringResource(R.string.retry)) }
    }
}

internal fun Context.findActivity(): Activity? {
    var current = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}
