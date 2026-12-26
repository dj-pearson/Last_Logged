package com.pearsonmedia.lastlogged.util

import android.content.Intent
import android.net.Uri

/**
 * Parses the URIs that can launch the app: the internal `lastlogged://` scheme
 * used by the widget, and the `https://lastlogged.com` web links declared in
 * `.well-known/apple-app-site-association` / `assetlinks.json`.
 *
 * Pure string handling so it is unit-testable without an Android runtime, apart
 * from [parse] which takes an already-built [Uri].
 */
object DeepLinks {

    const val SCHEME = "lastlogged"
    const val WEB_HOST = "lastlogged.com"

    sealed interface Target {
        /** Open a specific tracker's detail screen. */
        data class TrackerDetail(val trackerId: String) : Target

        /** Open the app with no further routing. */
        data object Home : Target

        /** Home, showing only what's overdue. */
        data object Overdue : Target

        /** The plans, from the widget. */
        data object Premium : Target
    }

    const val OVERDUE_URI = "$SCHEME://overdue"
    const val PREMIUM_URI = "$SCHEME://premium"

    /** On intents from the widget, so its taps can be counted. */
    const val EXTRA_FROM_WIDGET = "from_widget"

    private const val KEY_TYPE = "type"
    private const val KEY_TRACKER_ID = "tracker_id"
    private const val TYPE_DIGEST = "reminder_digest"

    /**
     * Where an intent that started the app wants to go. The system puts a push
     * message's data in the extras when the user taps one it displayed itself.
     */
    fun parse(intent: Intent?): Target? = parse(intent?.data) ?: intent?.extras?.let { extras ->
        fromMessage(listOf(KEY_TYPE, KEY_TRACKER_ID).associateWith { extras.getString(it).orEmpty() })
    }

    /** The data part of a push message from the edge service. */
    fun fromMessage(data: Map<String, String>): Target? =
        data[KEY_TRACKER_ID]?.let(::trackerTarget)
            ?: Target.Overdue.takeIf { data[KEY_TYPE] == TYPE_DIGEST }

    fun uriFor(target: Target): String = when (target) {
        is Target.TrackerDetail -> trackerUri(target.trackerId)
        Target.Home -> "$SCHEME://open"
        Target.Overdue -> OVERDUE_URI
        Target.Premium -> PREMIUM_URI
    }

    fun trackerUri(trackerId: String): String = "$SCHEME://tracker/$trackerId"

    /**
     * Returns null when the URI is not ours or is malformed, so callers fall
     * back to normal launch rather than crashing on a hand-typed link.
     */
    fun parse(uri: Uri?): Target? {
        if (uri == null) return null

        val segments = uri.pathSegments.orEmpty()

        return when {
            uri.scheme.equals(SCHEME, ignoreCase = true) -> {
                // lastlogged://tracker/<id> — host carries the first component.
                when (uri.host?.lowercase()) {
                    "tracker" -> segments.firstOrNull()?.let(::trackerTarget)
                    "open" -> Target.Home
                    "overdue" -> Target.Overdue
                    "premium" -> Target.Premium
                    else -> null
                }
            }

            uri.scheme.equals("https", ignoreCase = true) &&
                uri.host.equals(WEB_HOST, ignoreCase = true) -> {
                // https://lastlogged.com/tracker/<id>
                when (segments.firstOrNull()?.lowercase()) {
                    "tracker" -> segments.getOrNull(1)?.let(::trackerTarget)
                    "open" -> Target.Home
                    "share" -> segments.getOrNull(1)?.let(::trackerTarget)
                    else -> null
                }
            }

            else -> null
        }
    }

    /**
     * Tracker ids are UUIDs written by the app. Validating the shape here keeps
     * a crafted link from being fed straight into a navigation route.
     */
    private fun trackerTarget(rawId: String): Target? {
        val id = rawId.trim()
        if (id.isEmpty() || !UUID_REGEX.matches(id)) return null
        return Target.TrackerDetail(id)
    }

    private val UUID_REGEX =
        Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
}
