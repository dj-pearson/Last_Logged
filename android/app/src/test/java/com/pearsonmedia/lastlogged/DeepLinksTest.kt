package com.pearsonmedia.lastlogged

import android.content.Intent
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.util.DeepLinks
import com.pearsonmedia.lastlogged.util.DeepLinks.Target
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DeepLinksTest {

    private val id = "0b0f3c52-6a0b-4c1e-9f57-0d7f3a1c2b4d"

    @Test
    fun `a push the system displayed arrives as extras`() {
        assertEquals(Target.Overdue, DeepLinks.parse(Intent().putExtra("type", "reminder_digest")))
        assertEquals(
            Target.TrackerDetail(id),
            DeepLinks.parse(Intent().putExtra("type", "reminder").putExtra("tracker_id", id))
        )
        assertNull(DeepLinks.parse(Intent(Intent.ACTION_MAIN)))
        assertNull(DeepLinks.parse(Intent().putExtra("tracker_id", "../settings")))
        assertNull(DeepLinks.parse(null as Intent?))
    }

    @Test
    fun `every target survives being written as a link`() {
        listOf(Target.Home, Target.Overdue, Target.Premium, Target.TrackerDetail(id)).forEach {
            assertEquals(it, DeepLinks.parse(Intent(Intent.ACTION_VIEW, Uri.parse(DeepLinks.uriFor(it)))))
        }
        assertEquals(Target.TrackerDetail(id), DeepLinks.parse(Uri.parse("https://lastlogged.com/tracker/$id")))
        assertNull(DeepLinks.parse(Uri.parse("https://example.com/tracker/$id")))
    }
}
