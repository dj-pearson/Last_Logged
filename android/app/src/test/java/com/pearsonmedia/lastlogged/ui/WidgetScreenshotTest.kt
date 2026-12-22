package com.pearsonmedia.lastlogged.ui

import android.content.Context
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.activity.ComponentActivity
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.glance.GlanceId
import androidx.glance.GlanceTheme
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.compose
import androidx.glance.appwidget.provideContent
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.captureRoboImage
import com.pearsonmedia.lastlogged.AppFixture
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.ui.widget.WidgetColors
import com.pearsonmedia.lastlogged.ui.widget.WidgetContent
import com.pearsonmedia.lastlogged.ui.widget.WidgetLayout
import com.pearsonmedia.lastlogged.ui.widget.WidgetTrackerItem
import com.pearsonmedia.lastlogged.util.AppClock
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The small widget beside the preview the widget picker shows, which must look the same. */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w411dp-h891dp-420dpi")
class WidgetScreenshotTest {

    private val now = 1_797_240_600_000

    @Before
    fun setUp() {
        AppClock.source = { now }
    }

    @After
    fun tearDown() {
        AppClock.source = System::currentTimeMillis
    }

    @Test fun light() = compare("widget_light")

    @Test @Config(qualifiers = "+night") fun dark() = compare("widget_dark")

    private fun compare(name: String) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val item = WidgetTrackerItem("oil", "Oil Change", now - 94 * AppFixture.DAY, 90)
        val widget = object : GlanceAppWidget() {
            override suspend fun provideGlance(context: Context, id: GlanceId) = provideContent {
                GlanceTheme(WidgetColors) { WidgetContent(context, WidgetLayout.SMALL, false, listOf(item)) }
            }
        }
        val views = runBlocking { widget.compose(context, size = DpSize(150.dp, 150.dp)) }
        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                val side = (150 * activity.resources.displayMetrics.density).toInt()
                val gap = side / 10
                val row = FrameLayout(activity)
                fun add(view: View, left: Int) = row.addView(
                    view, FrameLayout.LayoutParams(side, side).apply { leftMargin = left; topMargin = gap }
                )
                add(views.apply(activity, FrameLayout(activity)), gap)
                add(View.inflate(activity, R.layout.widget_preview, null), side + 2 * gap)
                activity.setContentView(row, ViewGroup.LayoutParams(2 * side + 3 * gap, side + 2 * gap))
            }
            scenario.onActivity { activity ->
                val content = activity.findViewById<ViewGroup>(android.R.id.content)
                content.getChildAt(0).captureRoboImage("src/test/screenshots/$name.png")
            }
        }
    }
}
