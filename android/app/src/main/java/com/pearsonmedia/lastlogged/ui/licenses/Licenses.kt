package com.pearsonmedia.lastlogged.ui.licenses

import android.content.Context
import com.pearsonmedia.lastlogged.R
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Something we ship that someone else wrote, and the terms it came with. */
data class LicensedComponent(val name: String, val license: String, val text: String)

/** Reads the list the build writes to res/raw/aboutlibraries.json, and adds the fonts. */
object Licenses {

    private val json = Json { ignoreUnknownKeys = true }

    @Serializable
    private data class Report(val libraries: List<Library>, val licenses: Map<String, License>)

    @Serializable
    private data class Library(val uniqueId: String, val name: String? = null, val licenses: List<String> = emptyList())

    @Serializable
    private data class License(val name: String, val url: String? = null, val content: String? = null)

    /** The start of a Maven group, and what the project is called. */
    private val projects = listOf(
        "androidx." to "Android Jetpack",
        "co.touchlab" to "Kermit",
        "com.android.billingclient" to "Google Play Billing",
        "com.google.android.datatransport" to "Firebase",
        "com.google.android.gms" to "Google Play services",
        "com.google.android.libraries.identity" to "Google Identity",
        "com.google.dagger" to "Dagger and Hilt",
        "com.google.firebase" to "Firebase",
        "com.revenuecat" to "RevenueCat",
        "com.russhwolf" to "Multiplatform Settings",
        "com.squareup.okhttp3" to "OkHttp",
        "com.squareup.okio" to "Okio",
        "dev.drewhamilton.poko" to "Poko",
        "io.github.jan-tennert.supabase" to "supabase-kt",
        "io.ktor" to "Ktor",
        "io.sentry" to "Sentry",
        "org.jetbrains.kotlin" to "Kotlin",
        "org.kotlincrypto" to "KotlinCrypto",
        "org.slf4j" to "SLF4J"
    )

    fun load(context: Context): List<LicensedComponent> {
        fun raw(id: Int) = context.resources.openRawResource(id).bufferedReader().use { it.readText() }
        val openFontLicense = context.getString(R.string.open_font_license)
        val fonts = listOf(
            LicensedComponent("Atkinson Hyperlegible Next", openFontLicense, raw(R.raw.license_atkinson)),
            LicensedComponent("Gabarito", openFontLicense, raw(R.raw.license_gabarito))
        )
        return (fonts + parse(raw(R.raw.aboutlibraries))).sortedBy { it.name.lowercase() }
    }

    internal fun parse(report: String): List<LicensedComponent> {
        val parsed = json.decodeFromString<Report>(report)
        return parsed.libraries
            // One project ships as many artifacts: Jetpack alone is over a hundred.
            .groupBy { library ->
                projects.firstOrNull { library.uniqueId.startsWith(it.first) }?.second
                    ?: library.name ?: library.uniqueId
            }
            .map { (name, libraries) ->
                val licenses = libraries.flatMap { it.licenses }.distinct().mapNotNull(parsed.licenses::get)
                LicensedComponent(
                    name = name,
                    license = licenses.joinToString { it.name },
                    text = licenses.joinToString("\n\n") { it.content?.ifBlank { null } ?: it.url ?: it.name }
                )
            }
    }
}
