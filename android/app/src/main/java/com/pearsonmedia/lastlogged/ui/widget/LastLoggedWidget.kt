package com.pearsonmedia.lastlogged.ui.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.ImageProvider
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.color.ColorProvider
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.material3.ColorProviders
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.ui.MainActivity
import com.pearsonmedia.lastlogged.ui.theme.DarkColors
import com.pearsonmedia.lastlogged.ui.theme.LightColors
import com.pearsonmedia.lastlogged.ui.theme.urgencyColors
import com.pearsonmedia.lastlogged.util.DeepLinks
import com.pearsonmedia.lastlogged.util.TimeFormatUtil
import com.pearsonmedia.lastlogged.util.TimeFormatUtil.UrgencyLevel
import com.pearsonmedia.lastlogged.util.WidgetItems
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.flow.first

data class WidgetTrackerItem(
    val id: String,
    val name: String,
    val lastCompletedAt: Long?,
    val reminderIntervalDays: Int?
)

/**
 * Glance widgets are instantiated by the system, so they cannot be annotated
 * `@AndroidEntryPoint`. An `@EntryPoint` is the supported way to reach the Hilt
 * singleton graph from one.
 */
@EntryPoint
@InstallIn(SingletonComponent::class)
interface WidgetEntryPoint {
    fun revenueCatService(): RevenueCatService
    fun trackerRepository(): TrackerRepository
}

class LastLoggedWidget : GlanceAppWidget() {

    override val sizeMode = SizeMode.Responsive(
        setOf(
            WidgetLayout.SMALL.size,
            WidgetLayout.MEDIUM.size,
            WidgetLayout.LARGE.size
        )
    )

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val items = loadTopOverdue(context)
        val isPremium = isPremium(context)

        provideContent {
            GlanceTheme(colors = WidgetColors) {
                WidgetContent(context, WidgetLayout.of(LocalSize.current), isPremium, items)
            }
        }
    }

    private fun isPremium(context: Context): Boolean = try {
        EntryPointAccessors
            .fromApplication(context.applicationContext, WidgetEntryPoint::class.java)
            .revenueCatService().isPremium.value
    } catch (e: Exception) {
        false
    }

    /**
     * Reads the user's real trackers. Glance does not observe Room, so this runs
     * once per refresh and takes the current value off the DAO's Flow.
     */
    private suspend fun loadTopOverdue(context: Context): List<WidgetTrackerItem> {
        return try {
            val repository = EntryPointAccessors
                .fromApplication(context.applicationContext, WidgetEntryPoint::class.java)
                .trackerRepository()

            WidgetItems
                .topOverdue(repository.getActiveItems().first(), MAX_ITEMS)
                .map { item ->
                    WidgetTrackerItem(
                        id = item.id,
                        name = item.name,
                        lastCompletedAt = item.lastCompletedAt,
                        reminderIntervalDays = item.reminderIntervalDays
                    )
                }
        } catch (e: Exception) {
            // A widget that throws gets torn down by the launcher, so degrade to
            // the empty state and let the next refresh recover.
            emptyList()
        }
    }

    companion object {
        val MAX_ITEMS = WidgetLayout.LARGE.trackers
    }
}

internal val WidgetColors = ColorProviders(light = LightColors, dark = DarkColors)

/** The same sizes and counts as the iOS widget. */
enum class WidgetLayout(val size: DpSize, val trackers: Int) {
    SMALL(DpSize(120.dp, 120.dp), 1),
    MEDIUM(DpSize(250.dp, 120.dp), 3),
    LARGE(DpSize(250.dp, 250.dp), 5);

    /** The free plan has the small widget only. */
    fun isIncluded(isPremium: Boolean): Boolean = isPremium || this == SMALL

    companion object {
        fun of(size: DpSize): WidgetLayout =
            entries.lastOrNull { size.width >= it.size.width && size.height >= it.size.height } ?: SMALL
    }
}

@Composable
internal fun WidgetContent(
    context: Context,
    layout: WidgetLayout,
    isPremium: Boolean,
    items: List<WidgetTrackerItem>
) {
    if (!layout.isIncluded(isPremium)) {
        UpgradePrompt(context)
        return
    }
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .appWidgetBackground()
            .background(ImageProvider(R.drawable.widget_background))
            .padding(16.dp)
            .clickable(actionStartActivity(homeIntent(context)))
    ) {
        Text(
            text = context.getString(R.string.widget_title),
            style = TextStyle(
                fontWeight = FontWeight.Bold,
                fontSize = 14.sp,
                color = GlanceTheme.colors.primary
            )
        )

        Spacer(modifier = GlanceModifier.height(8.dp))

        if (items.isEmpty()) {
            Text(
                text = context.getString(R.string.widget_empty),
                style = TextStyle(
                    fontSize = 14.sp,
                    color = GlanceTheme.colors.onSurface
                )
            )
        } else if (layout == WidgetLayout.SMALL) {
            WidgetRow(context = context, item = items.first())
        } else {
            // Scrolls when large text needs more room than the widget has.
            LazyColumn {
                items(items.take(layout.trackers)) { item ->
                    WidgetRow(context = context, item = item)
                }
            }
        }
    }
}

@Composable
private fun UpgradePrompt(context: Context) {
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .appWidgetBackground()
            .background(ImageProvider(R.drawable.widget_background))
            .padding(16.dp)
            .clickable(actionStartActivity(premiumIntent(context))),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = context.getString(R.string.widget_premium_title),
            style = TextStyle(
                fontWeight = FontWeight.Bold,
                fontSize = 14.sp,
                color = GlanceTheme.colors.onSurface
            )
        )
        Spacer(modifier = GlanceModifier.height(4.dp))
        Text(
            text = context.getString(R.string.widget_premium_body),
            style = TextStyle(fontSize = 14.sp, color = GlanceTheme.colors.onSurface)
        )
    }
}

@Composable
private fun WidgetRow(context: Context, item: WidgetTrackerItem) {
    val urgency = TimeFormatUtil.urgencyLevel(item.lastCompletedAt, item.reminderIntervalDays)
    val urgencyColor = if (urgency == UrgencyLevel.NONE) GlanceTheme.colors.onSurfaceVariant else ColorProvider(
        day = urgencyColors(LightColors, dark = false).of(urgency),
        night = urgencyColors(DarkColors, dark = true).of(urgency)
    )
    // One line, so it says the more useful of the two: what's due, or how long it's been.
    val detail = if (urgency == UrgencyLevel.NONE) {
        TimeFormatUtil.elapsed(context.resources, item.lastCompletedAt)
    } else {
        TimeFormatUtil.status(context.resources, item.lastCompletedAt, item.reminderIntervalDays)
    }

    Row(
        modifier = GlanceModifier
            .fillMaxWidth()
            .padding(vertical = 4.dp)
            .clickable(actionStartActivity(trackerIntent(context, item.id))),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = GlanceModifier.defaultWeight()) {
            Text(
                text = item.name,
                style = TextStyle(
                    fontWeight = FontWeight.Medium,
                    fontSize = 15.sp,
                    color = GlanceTheme.colors.onSurface
                ),
                maxLines = 1
            )
            Text(
                text = detail,
                style = TextStyle(
                    fontSize = 13.sp,
                    color = urgencyColor
                )
            )
        }
    }
}

/**
 * Widget taps arrive as a fresh Intent, so they are routed through the same
 * deep-link path as an external link instead of a second, parallel mechanism.
 */
private fun trackerIntent(context: Context, trackerId: String): Intent =
    Intent(Intent.ACTION_VIEW, Uri.parse(DeepLinks.trackerUri(trackerId)))
        .setClass(context, MainActivity::class.java)
        .putExtra(DeepLinks.EXTRA_FROM_WIDGET, true)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

private fun premiumIntent(context: Context): Intent =
    Intent(Intent.ACTION_VIEW, Uri.parse(DeepLinks.PREMIUM_URI))
        .setClass(context, MainActivity::class.java)
        .putExtra(DeepLinks.EXTRA_FROM_WIDGET, true)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

private fun homeIntent(context: Context): Intent =
    Intent(context, MainActivity::class.java)
        .putExtra(DeepLinks.EXTRA_FROM_WIDGET, true)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

class LastLoggedWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = LastLoggedWidget()
}
