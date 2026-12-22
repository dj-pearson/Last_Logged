package com.pearsonmedia.lastlogged

import com.pearsonmedia.lastlogged.util.AppLog
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.shadows.ShadowLog
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/** Reads the files a release build ships. Gradle runs unit tests from the app folder. */
@RunWith(RobolectricTestRunner::class)
class ReleaseConfigTest {

    @After
    fun restore() {
        AppLog.verbose = true
    }

    private fun xml(path: String): Element =
        DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File(path)).documentElement

    private fun Element.all(tag: String): List<Element> =
        getElementsByTagName(tag).let { nodes -> List(nodes.length) { nodes.item(it) as Element } }

    @Test
    fun `backups leave out every database and preference file, whatever its name`() {
        val rules = xml("src/main/res/xml/data_extraction_rules.xml")
        val sections = listOf(xml("src/main/res/xml/backup_rules.xml")) +
            rules.all("cloud-backup") + rules.all("device-transfer")

        assertEquals(3, sections.size)
        sections.forEach { section ->
            assertTrue(section.all("include").isEmpty())
            val whole = section.all("exclude").filter { it.getAttribute("path") == "." }.map { it.getAttribute("domain") }
            assertEquals(setOf("root", "file", "database", "sharedpref", "external"), whole.toSet())
        }
    }

    @Test
    fun `Sentry waits for the app to start it`() {
        val autoInit = xml("src/main/AndroidManifest.xml").all("meta-data")
            .single { it.getAttribute("android:name") == "io.sentry.auto-init" }
        assertEquals("false", autoInit.getAttribute("android:value"))
    }

    @Test
    fun `the release build allows no plain HTTP and pins nothing`() {
        val config = xml("src/main/res/xml/network_security_config.xml")
        val permitted = (config.all("base-config") + config.all("domain-config"))
            .map { it.getAttribute("cleartextTrafficPermitted") }
        assertEquals(listOf("false"), permitted)
        assertTrue(config.all("pin-set").isEmpty())
        assertTrue(File("src/debug/res/xml/network_security_config.xml").readText().contains("10.0.2.2"))
    }

    @Test
    fun `release logs name the exception and never quote it`() {
        val refusal = IllegalStateException("{\"email\":\"someone@example.com\"}")
        AppLog.verbose = false
        AppLog.w("Test", "Sync failed", refusal)
        AppLog.e("Test", "Sign-in failed", refusal)
        AppLog.d("Test", "details")

        val lines = ShadowLog.getLogsForTag("Test")
        assertEquals(
            listOf("Sync failed: IllegalStateException", "Sign-in failed: IllegalStateException"),
            lines.map { it.msg }
        )
        assertTrue(lines.all { it.throwable == null })
    }

    @Test
    fun `nothing logs except through AppLog`() {
        val direct = File("src/main/java").walk()
            .filter { it.extension == "kt" && it.name != "AppLog.kt" }
            .filter { file -> file.readText().let { "android.util.Log" in it || "printStackTrace" in it || "println(" in it } }
            .map { it.name }.toList()
        assertEquals(emptyList<String>(), direct)
        assertFalse(
            "exception messages must not be built into a log line",
            File("src/main/java").walk().filter { it.extension == "kt" && it.name != "AppLog.kt" }
                .any { Regex("""AppLog\.\w\([^\n]*\.message""").containsMatchIn(it.readText()) }
        )
    }
}
