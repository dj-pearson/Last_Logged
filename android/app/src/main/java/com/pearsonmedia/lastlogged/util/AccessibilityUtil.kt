package com.pearsonmedia.lastlogged.util

import android.content.Context
import android.content.res.Resources
import android.provider.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem

object AccessibilityUtil {

    /** A tracker row in one sentence: "Oil change, last logged 12 days ago, due in 78 days". */
    fun trackerRowDescription(resources: Resources, item: TrackerItem, now: Long = AppClock.now()): String {
        val status = TimeFormatUtil.status(resources, item.lastCompletedAt, item.reminderIntervalDays, now)
        return if (item.lastCompletedAt == null) {
            resources.getString(R.string.row_a11y_never, item.name, status)
        } else {
            resources.getString(
                R.string.row_a11y, item.name, TimeFormatUtil.elapsed(resources, item.lastCompletedAt, now), status
            )
        }
    }

    /** "Remove animations" in Android's accessibility settings sets the animator scale to 0. */
    fun isReduceMotionEnabled(context: Context): Boolean = isReduceMotionFromScale(
        Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
    )

    fun isReduceMotionFromScale(animatorDurationScale: Float): Boolean = animatorDurationScale <= 0f

    @Composable
    fun rememberReduceMotion(): Boolean {
        val context = LocalContext.current
        return remember(context) { isReduceMotionEnabled(context) }
    }
}
