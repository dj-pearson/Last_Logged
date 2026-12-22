package com.pearsonmedia.lastlogged.service

import android.content.Context
import android.content.SharedPreferences
import com.pearsonmedia.lastlogged.util.AppLog
import io.github.jan.supabase.auth.SessionManager
import io.github.jan.supabase.auth.user.UserSession
import kotlinx.serialization.json.Json

/**
 * Keeps the Supabase session, refresh token included, in encrypted preferences.
 *
 * supabase-kt's own store is the app's default preferences, in plain text. A session
 * found there is moved over and deleted. When the keystore can't be used the session
 * stays in memory, so the user signs in again after the app is closed. It is never
 * written in plain text.
 */
class SecureSessionManager(
    encrypted: () -> SharedPreferences?,
    private val plain: SharedPreferences
) : SessionManager {

    // Opening the keystore takes long enough to notice, and the first caller is
    // supabase-kt's background scope.
    private val store by lazy(encrypted)
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    @Volatile
    private var inMemory: UserSession? = null

    override suspend fun saveSession(session: UserSession) {
        inMemory = session
        store?.edit()?.putString(KEY, json.encodeToString(UserSession.serializer(), session))?.commit()
        deletePlainSessions()
    }

    override suspend fun loadSession(): UserSession? {
        inMemory?.let { return it }
        val saved = store?.getString(KEY, null)?.let(::decode)
        if (saved != null) {
            inMemory = saved
            return saved
        }
        return plainKeys().firstNotNullOfOrNull { plain.getString(it, null)?.let(::decode) }
            ?.also { saveSession(it) }
    }

    override suspend fun deleteSession() {
        inMemory = null
        store?.edit()?.remove(KEY)?.commit()
        deletePlainSessions()
    }

    private fun decode(text: String): UserSession? = try {
        json.decodeFromString(UserSession.serializer(), text)
    } catch (e: IllegalArgumentException) {
        AppLog.w(TAG, "The saved session can't be read", e)
        null
    }

    /** supabase-kt names the key `sb-<url>-session`; versions before 3 used `session`. */
    private fun plainKeys(): List<String> = plain.all.filter { (key, value) ->
        value is String && (key == OLD_KEY || key.startsWith("sb-") && key.endsWith("-session"))
    }.keys.toList()

    private fun deletePlainSessions() {
        val keys = plainKeys()
        if (keys.isEmpty()) return
        plain.edit().apply { keys.forEach(::remove) }.commit()
    }

    companion object {
        private const val TAG = "SecureSessionManager"
        private const val PREFS_NAME = "lastlogged_session"
        private const val KEY = "session"
        private const val OLD_KEY = "session"

        fun create(context: Context) = SecureSessionManager(
            encrypted = { EncryptedPrefs.openOrNull(context, PREFS_NAME) },
            // The file PreferenceManager.getDefaultSharedPreferences opens.
            plain = context.getSharedPreferences("${context.packageName}_preferences", Context.MODE_PRIVATE)
        )
    }
}
