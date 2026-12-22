package com.pearsonmedia.lastlogged.util

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent

/**
 * Opens external links in a Chrome Custom Tab.
 *
 * Both stores require Terms and Privacy to be reachable from the purchase
 * surface, so these links must never silently do nothing — hence the layered
 * fallback down to a plain `ACTION_VIEW`.
 */
object UrlOpener {

    private const val TAG = "UrlOpener"

    const val TERMS_URL = "https://lastlogged.com/terms"
    const val PRIVACY_URL = "https://lastlogged.com/privacy"
    const val SUPPORT_URL = "https://lastlogged.com/support"
    const val SUPPORT_EMAIL = "support@lastlogged.com"

    fun open(context: Context, url: String) {
        val uri = Uri.parse(url)

        try {
            CustomTabsIntent.Builder()
                .setShowTitle(true)
                .build()
                .launchUrl(context, uri)
            return
        } catch (e: ActivityNotFoundException) {
            AppLog.w(TAG, "No Custom Tabs provider", e)
        }

        // No Custom Tabs provider (some AOSP builds, work profiles) — fall back
        // to whatever the device does have.
        try {
            context.startActivity(
                Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (e: ActivityNotFoundException) {
            AppLog.w(TAG, "No browser available to open the link", e)
        }
    }

    /** Play's subscription page. The Play app handles this link when it's installed. */
    fun openSubscriptions(context: Context) =
        open(context, "https://play.google.com/store/account/subscriptions?package=${context.packageName}")

    fun openSupport(context: Context) = open(context, SUPPORT_URL)

    /** False when the phone has no mail app. */
    fun emailSupport(context: Context, subject: String): Boolean = try {
        context.startActivity(
            Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:$SUPPORT_EMAIL")).putExtra(Intent.EXTRA_SUBJECT, subject)
        )
        true
    } catch (e: ActivityNotFoundException) {
        AppLog.w(TAG, "No mail app", e)
        false
    }

    fun openTerms(context: Context) = open(context, TERMS_URL)

    fun openPrivacy(context: Context) = open(context, PRIVACY_URL)
}
