package com.pearsonmedia.lastlogged.service

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.russhwolf.settings.SharedPreferencesSettings
import io.github.jan.supabase.auth.SettingsSessionManager
import io.github.jan.supabase.auth.user.UserSession
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The encrypted file is stood in for by a plain one: Robolectric has no keystore. */
@OptIn(kotlin.time.ExperimentalTime::class)
@RunWith(AndroidJUnit4::class)
class SecureSessionManagerTest {

    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val encrypted = context.getSharedPreferences("encrypted", Context.MODE_PRIVATE)
    private val plain = context.getSharedPreferences("plain", Context.MODE_PRIVATE)
    private val session = UserSession(
        accessToken = "access", refreshToken = "refresh", expiresIn = 3600, tokenType = "bearer", user = null
    )

    private fun manager() = SecureSessionManager({ encrypted }, plain)

    @Test
    fun `a session survives the process and is gone after sign-out`() = runBlocking {
        manager().saveSession(session)
        assertEquals("refresh", manager().loadSession()?.refreshToken)
        assertTrue(plain.all.isEmpty())

        manager().deleteSession()
        assertNull(manager().loadSession())
        assertTrue(encrypted.all.isEmpty())
    }

    @Test
    fun `a session written by supabase-kt's own store is moved over`() = runBlocking {
        plain.edit().putString("unrelated", "kept").commit()
        SettingsSessionManager(SharedPreferencesSettings(plain), "sb-https:--test-supabase-co-session")
            .saveSession(session)
        assertEquals(2, plain.all.size)

        assertEquals("refresh", manager().loadSession()?.refreshToken)
        assertEquals(setOf("unrelated"), plain.all.keys)
        assertEquals("access", manager().loadSession()?.accessToken)
    }

    @Test
    fun `without a keystore the session is never written`() = runBlocking {
        val manager = SecureSessionManager({ null }, plain)
        manager.saveSession(session)
        assertEquals("refresh", manager.loadSession()?.refreshToken)
        assertTrue(plain.all.isEmpty())
        assertNull(SecureSessionManager({ null }, plain).loadSession())
    }

    @Test
    fun `an unreadable session counts as signed out`() = runBlocking {
        encrypted.edit().putString("session", "{broken").commit()
        assertNull(manager().loadSession())
    }
}
