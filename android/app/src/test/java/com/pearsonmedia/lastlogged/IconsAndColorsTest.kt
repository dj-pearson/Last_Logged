package com.pearsonmedia.lastlogged

import android.content.Context
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.lastlogged.ui.components.TrackerIcons
import com.pearsonmedia.lastlogged.ui.licenses.Licenses
import com.pearsonmedia.lastlogged.ui.theme.CategoryPalette
import com.pearsonmedia.lastlogged.ui.theme.DarkColors
import com.pearsonmedia.lastlogged.ui.theme.LightColors
import com.pearsonmedia.lastlogged.ui.theme.contrast
import com.pearsonmedia.lastlogged.ui.theme.parseCategoryColor
import com.pearsonmedia.lastlogged.ui.theme.readableOn
import com.pearsonmedia.lastlogged.ui.theme.urgencyColors
import com.pearsonmedia.lastlogged.util.CategoryTemplates
import com.pearsonmedia.lastlogged.util.TimeFormatUtil.UrgencyLevel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class IconsAndColorsTest {

    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun `every icon has a symbol iOS can read, a label and a drawing`() {
        val symbols = TrackerIcons.all.map { it.symbol }
        assertEquals("no symbol twice", symbols.size, symbols.toSet().size)
        TrackerIcons.all.forEach { icon ->
            assertTrue(icon.symbol, Regex("[a-z0-9]+(\\.[a-z0-9]+)*").matches(icon.symbol))
            assertTrue(icon.symbol, context.getString(icon.label).isNotBlank())
            assertNotNull(icon.vector)
        }
    }

    @Test
    fun `names from other versions map to an icon and unknown ones keep a fallback`() {
        TrackerIcons.all.forEach { icon ->
            icon.oldNames.forEach { assertEquals(icon.symbol, TrackerIcons.symbolFor(it)) }
            assertEquals(icon.symbol, TrackerIcons.symbolFor(icon.symbol))
        }
        val fallback = TrackerIcons.vector(TrackerIcons.DEFAULT)
        assertEquals(fallback, TrackerIcons.vector("made.up.symbol"))
        assertEquals("an iOS icon we don't draw isn't overwritten", "made.up.symbol", TrackerIcons.symbolFor("made.up.symbol"))
    }

    @Test
    fun `templates and starter categories use icons we have`() {
        val names = CategoryTemplates.all.map { it.template.iconName } +
            CategoryTemplates.defaultCategories.map { it.iconName }
        assertEquals(emptyList<String>(), names.filter { TrackerIcons.find(it) == null })
    }

    @Test
    fun `text reaches 4,5 to 1 and icons 3 to 1 in every theme`() {
        val themes = mapOf(
            "light" to (LightColors to false),
            "dark" to (DarkColors to true),
            "wallpaper light" to (dynamicLightColorScheme(context) to false),
            "wallpaper dark" to (dynamicDarkColorScheme(context) to true)
        )
        val failures = themes.flatMap { (name, theme) -> check(theme.first, theme.second).map { "$name: $it" } }
        assertEquals(emptyList<String>(), failures)
    }

    private fun check(scheme: ColorScheme, dark: Boolean): List<String> = with(scheme) {
        val surfaces = mapOf(
            "surface" to surface, "low" to surfaceContainerLow, "container" to surfaceContainer,
            "high" to surfaceContainerHigh, "selected" to surfaceContainerHighest
        )
        val urgency = urgencyColors(scheme, dark)
        val text = mapOf("onSurface" to onSurface, "onSurfaceVariant" to onSurfaceVariant) +
            UrgencyLevel.entries.associate { "urgency $it" to urgency.of(it) }
        val pairs = surfaces.flatMap { (on, background) ->
            text.map { (what, color) -> Triple("$what on $on", contrast(color, background), 4.5f) }
        } + listOf("surface" to surface, "low" to surfaceContainerLow, "high" to surfaceContainerHigh)
            .flatMap { (on, background) ->
                listOf(
                    Triple("primary on $on", contrast(primary, background), 4.5f),
                    Triple("error on $on", contrast(error, background), 4.5f),
                    Triple("outline on $on", contrast(outline, background), 3f)
                )
            } + listOf(
            Triple("onPrimary", contrast(onPrimary, primary), 4.5f),
            Triple("onPrimaryContainer", contrast(onPrimaryContainer, primaryContainer), 4.5f),
            Triple("onSecondaryContainer", contrast(onSecondaryContainer, secondaryContainer), 4.5f),
            Triple("onTertiaryContainer", contrast(onTertiaryContainer, tertiaryContainer), 4.5f),
            Triple("onErrorContainer", contrast(onErrorContainer, errorContainer), 4.5f),
            Triple("inverse", contrast(inverseOnSurface, inverseSurface), 4.5f),
            Triple("inversePrimary", contrast(inversePrimary, inverseSurface), 4.5f)
        ) + CategoryPalette.map { hex ->
            val base = parseCategoryColor(hex)!!
            val badge = base.copy(alpha = 0.16f).compositeOver(surfaceContainerLow)
            Triple("category $hex", contrast(readableOn(base, badge), badge), 3f)
        }
        pairs.filter { (_, ratio, needed) -> ratio < needed }.map { "${it.first} ${it.second}" }
    }

    @Test
    fun `category colors that aren't colors are ignored`() {
        assertEquals(Color(0xFF1A8A7A), parseCategoryColor("#1A8A7A"))
        listOf("", "#12", "teal", "#GGGGGG").forEach { assertEquals(it, null, parseCategoryColor(it)) }
    }

    @Test
    fun `licenses list what's built in, once each and with terms`() {
        val components = Licenses.load(context)
        val names = components.map { it.name }
        assertEquals(names.size, names.toSet().size)
        assertTrue(names.containsAll(listOf("Android Jetpack", "Kotlin", "Ktor", "supabase-kt", "Sentry", "Gabarito")))
        assertEquals("raw Maven names", emptyList<String>(), names.filter { ':' in it })
        components.forEach {
            assertTrue(it.name, it.license.isNotBlank())
            assertTrue(it.name, it.text.length > 20)
        }
    }
}
