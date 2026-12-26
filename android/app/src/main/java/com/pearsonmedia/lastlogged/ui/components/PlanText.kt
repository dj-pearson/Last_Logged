package com.pearsonmedia.lastlogged.ui.components

import android.content.res.Resources
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.IntroOffer
import com.pearsonmedia.lastlogged.service.OfferPeriod
import com.pearsonmedia.lastlogged.service.PackageInfo
import com.pearsonmedia.lastlogged.service.PeriodUnit
import com.pearsonmedia.lastlogged.service.PlanPeriod

/** Says what a plan costs and when, using only what the store returned. */
class PlanText(private val resources: Resources) {

    fun name(plan: PackageInfo): String = when (plan.period) {
        PlanPeriod.MONTHLY -> resources.getString(R.string.plan_monthly)
        PlanPeriod.ANNUAL -> resources.getString(R.string.plan_annual)
        PlanPeriod.LIFETIME -> resources.getString(R.string.plan_lifetime)
        PlanPeriod.OTHER -> plan.title
    }

    /** "24,99 EUR per year" */
    fun price(plan: PackageInfo): String = when (plan.period) {
        PlanPeriod.MONTHLY -> resources.getString(R.string.price_per_month, plan.price)
        PlanPeriod.ANNUAL -> resources.getString(R.string.price_per_year, plan.price)
        PlanPeriod.LIFETIME -> resources.getString(R.string.price_once, plan.price)
        PlanPeriod.OTHER -> plan.price
    }

    /** The lines under a plan's price: the opening offer, then the monthly equivalent. */
    fun details(plan: PackageInfo): List<String> = listOfNotNull(
        when (val intro = plan.intro) {
            is IntroOffer.FreeTrial -> resources.getString(R.string.trial_first, length(intro.period))
            is IntroOffer.LowerPrice -> lowerPrice(intro)
            null -> null
        },
        plan.pricePerMonth?.let { resources.getString(R.string.equals_per_month, it) }
    )

    fun buttonLabel(plan: PackageInfo?): String = resources.getString(
        when {
            plan?.period == PlanPeriod.LIFETIME -> R.string.buy_lifetime
            plan?.intro is IntroOffer.FreeTrial -> R.string.start_trial
            else -> R.string.subscribe
        }
    )

    /** What happens after the button is tapped: the first charge, the next ones, how to stop. */
    fun terms(plan: PackageInfo): String {
        val price = price(plan)
        return when {
            plan.period == PlanPeriod.LIFETIME -> resources.getString(R.string.terms_once, plan.price)
            plan.intro is IntroOffer.FreeTrial ->
                resources.getString(R.string.terms_trial, length(plan.intro.period), price)
            plan.intro is IntroOffer.LowerPrice ->
                resources.getString(R.string.terms_intro, lowerPrice(plan.intro), price)
            else -> resources.getString(R.string.terms_renews, price)
        }
    }

    private fun lowerPrice(intro: IntroOffer.LowerPrice): String = if (intro.cycles <= 1) {
        resources.getString(R.string.intro_once, intro.price, length(intro.period))
    } else {
        resources.getQuantityString(
            R.plurals.intro_repeated, intro.cycles, intro.price, length(intro.period), intro.cycles
        )
    }

    private fun length(period: OfferPeriod): String = resources.getQuantityString(
        when (period.unit) {
            PeriodUnit.DAY -> R.plurals.length_days
            PeriodUnit.WEEK -> R.plurals.length_weeks
            PeriodUnit.MONTH -> R.plurals.length_months
            PeriodUnit.YEAR -> R.plurals.length_years
        },
        period.count,
        period.count
    )
}
