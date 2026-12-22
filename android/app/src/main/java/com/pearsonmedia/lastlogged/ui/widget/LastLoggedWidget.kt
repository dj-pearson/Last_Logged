package com.pearsonmedia.lastlogged.ui.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.color.ColorProvider
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.data.repository.TrackerRepository
import com.pearsonmedia.lastlogged.service.RevenueCatService
import com.pearsonmedia.lastlogged.ui.MainActivity
import com.pearsonmedia.lastlogged.util.DeepLinks
import com.pearsonmedia.lastlogged.util.TimeFormatUtil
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
    val reminderIntervalDays: Int?,
    val iconName: String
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
            GlanceTheme {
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
                        reminderIntervalDays = item.reminderIntervalDays,
                        iconName = item.iconName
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
            .background(GlanceTheme.colors.background)
            .padding(12.dp)
            .clickable(actionStartActivity(homeIntent(context)))
    ) {
        Text(
            text = context.getString(R.string.widget_title),
            style = TextStyle(
                fontWeight = FontWeight.Bold,
                fontSize = 14.sp,
                color = GlanceTheme.colors.onBackground
            )
        )

        Spacer(modifier = GlanceModifier.height(8.dp))

        if (items.isEmpty()) {
            Text(
                text = context.getString(R.string.widget_empty),
                style = TextStyle(
                    fontSize = 12.sp,
                    color = GlanceTheme.colors.onBackground
                )
            )
        } else {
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
            .background(GlanceTheme.colors.background)
            .padding(12.dp)
            .clickable(actionStartActivity(premiumIntent(context))),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = context.getString(R.string.widget_premium_title),
            style = TextStyle(
                fontWeight = FontWeight.Bold,
                fontSize = 14.sp,
                color = GlanceTheme.colors.onBackground
            )
        )
        Spacer(modifier = GlanceModifier.height(4.dp))
        Text(
            text = context.getString(R.string.widget_premium_body),
            style = TextStyle(fontSize = 12.sp, color = GlanceTheme.colors.onBackground)
        )
    }
}

@Composable
private fun WidgetRow(context: Context, item: WidgetTrackerItem) {
    val urgency = TimeFormatUtil.urgencyLevel(item.lastCompletedAt, item.reminderIntervalDays)
    val urgencyColor = when (urgency) {
        TimeFormatUtil.UrgencyLevel.NONE -> GlanceTheme.colors.onSurfaceVariant
        TimeFormatUtil.UrgencyLevel.GOOD -> ColorProvider(
            day = Color(0xFF10B981),
            night = Color(0xFF6EE7B7)
        )
        TimeFormatUtil.UrgencyLevel.DUE_SOON -> ColorProvider(
            day = Color(0xFFF59E0B),
            night = Color(0xFFFCD34D)
        )
        TimeFormatUtil.UrgencyLevel.OVERDUE -> ColorProvider(
            day = Color(0xFFEF4444),
            night = Color(0xFFFCA5A5)
        )
    }
    val elapsed = TimeFormatUtil.elapsedTimeString(item.lastCompletedAt)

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
                    fontSize = 13.sp,
                    color = GlanceTheme.colors.onBackground
                ),
                maxLines = 1
            )
            Text(
                text = elapsed,
                style = TextStyle(
                    fontSize = 11.sp,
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
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

private fun premiumIntent(context: Context): Intent =
    Intent(Intent.ACTION_VIEW, Uri.parse(DeepLinks.PREMIUM_URI))
        .setClass(context, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

private fun homeIntent(context: Context): Intent =
    Intent(context, MainActivity::class.java)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

class LastLoggedWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = LastLoggedWidget()
}
