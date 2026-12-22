package com.pearsonmedia.lastlogged.ui.components

import android.app.Activity
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.service.AnalyticsService
import com.pearsonmedia.lastlogged.service.IntroOffer
import com.pearsonmedia.lastlogged.service.PlansState
import com.pearsonmedia.lastlogged.service.PurchaseOutcome
import com.pearsonmedia.lastlogged.service.RevenueCatService
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import javax.inject.Inject

@HiltViewModel
class PaywallViewModel @Inject constructor(
    private val revenueCatService: RevenueCatService,
    private val analyticsService: AnalyticsService
) : ViewModel() {

    val plans: StateFlow<PlansState> = revenueCatService.plans
    val isLoading: StateFlow<Boolean> = revenueCatService.isLoading
    val error: StateFlow<String?> = revenueCatService.error
    val outcome: StateFlow<PurchaseOutcome?> = revenueCatService.outcome

    private var startsTrial = false

    init {
        analyticsService.trackPaywallPresented()
        // The service outlives this screen; a result from last time isn't news.
        revenueCatService.dismissError()
        revenueCatService.consumeOutcome()
        if (revenueCatService.plans.value == PlansState.Unavailable) revenueCatService.loadPlans()
        viewModelScope.launch {
            revenueCatService.outcome.collect {
                if (it == PurchaseOutcome.PURCHASED) {
                    analyticsService.trackPaywallConverted()
                    if (startsTrial) analyticsService.trackTrialStarted()
                }
            }
        }
    }

    fun purchase(activity: Activity, packageIdentifier: String) {
        startsTrial = (plans.value as? PlansState.Ready)?.plans
            ?.firstOrNull { it.identifier == packageIdentifier }?.intro is IntroOffer.FreeTrial
        revenueCatService.purchase(activity, packageIdentifier)
    }

    fun restorePurchases() {
        revenueCatService.restorePurchases()
    }

    fun retryPlans() {
        revenueCatService.loadPlans()
    }

    fun consumeOutcome() {
        revenueCatService.consumeOutcome()
    }

    fun trackDismissed() {
        analyticsService.trackPaywallDismissed()
    }
}
