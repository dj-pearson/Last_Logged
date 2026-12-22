package com.pearsonmedia.lastlogged

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.data.local.entity.TrackerItem
import com.pearsonmedia.lastlogged.util.AccessibilityUtil
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AccessibilityUtilTest {

    private val now = System.currentTimeMillis()

    private fun describe(daysAgo: Int?, interval: Int?) = AccessibilityUtil.trackerRowDescription(
        ApplicationProvider.getApplicationContext<Context>().resources,
        TrackerItem(
            id = "id",
            name = "HVAC filter",
            lastCompletedAt = daysAgo?.let { now - it * 86_400_000L },
            reminderIntervalDays = interval
        ),
        now
    )

    @Test
    fun `a row says its name, when it was last done and whether it's due`() {
        assertEquals("HVAC filter. Last logged: 1 day ago. Due in 29 days.", describe(1, 30))
        assertEquals("HVAC filter. Last logged: 34 days ago. 4 days overdue.", describe(34, 30))
        assertEquals("HVAC filter. Last logged: 3 days ago. No reminder.", describe(3, null))
        assertEquals("HVAC filter. Not logged yet. Due for its first log.", describe(null, 30))
    }

    @Test
    fun `isReduceMotionFromScale true when scale is zero`() {
        assertTrue(AccessibilityUtil.isReduceMotionFromScale(0f))
        assertTrue(AccessibilityUtil.isReduceMotionFromScale(-1f))
    }

    @Test
    fun `isReduceMotionFromScale false when animations run`() {
        assertFalse(AccessibilityUtil.isReduceMotionFromScale(1f))
        assertFalse(AccessibilityUtil.isReduceMotionFromScale(0.5f))
    }
}
