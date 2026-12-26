package com.pearsonmedia.lastlogged.ui.theme

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import com.pearsonmedia.lastlogged.util.TimeFormatUtil.UrgencyLevel

// The brand teal from docs/platform-contract.md is #1A8A7A. White on it is only 4.2:1, so
// filled buttons use the slightly deeper tone below and the contract's #0F5F55 carries text.
internal val LightColors = lightColorScheme(
    primary = Color(0xFF137465),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFC9EDE5),
    onPrimaryContainer = Color(0xFF0B4A42),
    inversePrimary = Color(0xFF5CC9B8),
    secondary = Color(0xFF45635D),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFD6E8E3),
    onSecondaryContainer = Color(0xFF173B35),
    tertiary = Color(0xFF7A5200),
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFFFFE3B3),
    onTertiaryContainer = Color(0xFF4A3000),
    error = Color(0xFFB3261E),
    onError = Color.White,
    errorContainer = Color(0xFFFBDDD9),
    onErrorContainer = Color(0xFF6E130D),
    background = Color(0xFFF3F8F6),
    onBackground = Color(0xFF14211E),
    surface = Color(0xFFF3F8F6),
    onSurface = Color(0xFF14211E),
    surfaceVariant = Color(0xFFDCE7E3),
    onSurfaceVariant = Color(0xFF455752),
    surfaceBright = Color(0xFFFCFEFD),
    surfaceDim = Color(0xFFD3DEDA),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFFCFEFD),
    surfaceContainer = Color(0xFFEAF2EF),
    surfaceContainerHigh = Color(0xFFE3EDE9),
    surfaceContainerHighest = Color(0xFFDCE7E3),
    outline = Color(0xFF60736D),
    outlineVariant = Color(0xFFC3D1CC),
    inverseSurface = Color(0xFF263632),
    inverseOnSurface = Color(0xFFECF4F1)
)

internal val DarkColors = darkColorScheme(
    primary = Color(0xFF5CC9B8),
    onPrimary = Color(0xFF00382F),
    primaryContainer = Color(0xFF0F5F55),
    onPrimaryContainer = Color(0xFFC9EDE5),
    inversePrimary = Color(0xFF137465),
    secondary = Color(0xFFABCBC3),
    onSecondary = Color(0xFF17352F),
    secondaryContainer = Color(0xFF2A4741),
    onSecondaryContainer = Color(0xFFD6E8E3),
    tertiary = Color(0xFFF2C063),
    onTertiary = Color(0xFF402A00),
    tertiaryContainer = Color(0xFF5C3F00),
    onTertiaryContainer = Color(0xFFFFE3B3),
    error = Color(0xFFFFB4AB),
    onError = Color(0xFF690005),
    errorContainer = Color(0xFF7A221B),
    onErrorContainer = Color(0xFFFBDDD9),
    background = Color(0xFF0D1513),
    onBackground = Color(0xFFE0EAE6),
    surface = Color(0xFF0D1513),
    onSurface = Color(0xFFE0EAE6),
    surfaceVariant = Color(0xFF3B4A46),
    onSurfaceVariant = Color(0xFFB6C7C1),
    surfaceBright = Color(0xFF33403C),
    surfaceDim = Color(0xFF0D1513),
    surfaceContainerLowest = Color(0xFF080F0D),
    surfaceContainerLow = Color(0xFF17211E),
    surfaceContainer = Color(0xFF1B2623),
    surfaceContainerHigh = Color(0xFF25312D),
    surfaceContainerHighest = Color(0xFF303C38),
    outline = Color(0xFF82958F),
    outlineVariant = Color(0xFF3B4A46),
    inverseSurface = Color(0xFFE0EAE6),
    inverseOnSurface = Color(0xFF263632)
)

/**
 * Text and icon colors for the four urgency levels. Each reaches 4.5:1 on every surface the
 * app puts it on, wallpaper colors included. Always shown with an icon or words beside it.
 */
@Immutable
data class UrgencyColors(val good: Color, val dueSoon: Color, val overdue: Color, val none: Color) {
    fun of(level: UrgencyLevel): Color = when (level) {
        UrgencyLevel.NONE -> none
        UrgencyLevel.GOOD -> good
        UrgencyLevel.DUE_SOON -> dueSoon
        UrgencyLevel.OVERDUE -> overdue
    }
}

internal fun urgencyColors(scheme: ColorScheme, dark: Boolean): UrgencyColors = if (dark) {
    UrgencyColors(Color(0xFF7FD6A2), Color(0xFFF2C063), Color(0xFFFFB4AB), scheme.onSurfaceVariant)
} else {
    UrgencyColors(Color(0xFF1B6B3A), Color(0xFF7A5200), Color(0xFFB3261E), scheme.onSurfaceVariant)
}

internal val LocalUrgencyColors = staticCompositionLocalOf { urgencyColors(LightColors, dark = false) }

object LastLoggedColors {
    val urgency: UrgencyColors
        @Composable @ReadOnlyComposable get() = LocalUrgencyColors.current
}

/** The colors a category can have. The first six are the starter categories'. */
val CategoryPalette = listOf(
    "#4A90D9", "#E74C3C", "#F39C12", "#9B59B6", "#2ECC71", "#1ABC9C", "#1A8A7A", "#E0699F", "#7F8C8D", "#8D6E4A"
)

fun parseCategoryColor(hex: String): Color? =
    hex.removePrefix("#").takeIf { it.length == 6 }?.toLongOrNull(16)?.let { Color(0xFF000000 or it) }

/** Contrast ratio as WCAG defines it, from 1 to 21. */
fun contrast(a: Color, b: Color): Float {
    val (light, dark) = listOf(a.luminance(), b.luminance()).sortedDescending()
    return (light + 0.05f) / (dark + 0.05f)
}

/** [color] moved towards black or white only as far as it takes to read on [background]. */
fun readableOn(color: Color, background: Color, ratio: Float = 4.5f): Color {
    val target = if (background.luminance() > 0.18f) Color.Black else Color.White
    return (0..20).map { lerp(color, target, it / 20f) }.firstOrNull { contrast(it, background) >= ratio } ?: target
}
