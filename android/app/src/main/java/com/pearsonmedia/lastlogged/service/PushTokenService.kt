package com.pearsonmedia.lastlogged.service

import android.content.Context
import android.os.Build
import com.google.android.gms.tasks.Task
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.pearsonmedia.lastlogged.di.ApplicationScope
import com.pearsonmedia.lastlogged.util.AppLog
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class PushTokenService @Inject constructor(
    @ApplicationContext private val context: Context,
    private val supabaseService: SupabaseService,
    private val secureStorageService: SecureStorageService,
    @ApplicationScope private val scope: CoroutineScope
) {
    companion object {
        private const val TAG = "PushTokenService"
        private const val KEY_FCM_TOKEN = "pending_fcm_token"
    }

    /** Builds without google-services.json have no Firebase app; push is off there. */
    private fun firebaseAvailable(): Boolean = FirebaseApp.getApps(context).isNotEmpty()

    fun initialize() {
        if (!firebaseAvailable()) return

        FirebaseMessaging.getInstance().token.addOnCompleteListener { task: Task<String> ->
            if (!task.isSuccessful) {
                AppLog.w(TAG, "Failed to fetch FCM token", task.exception)
                return@addOnCompleteListener
            }
            val token = task.result ?: return@addOnCompleteListener
            onNewToken(token)
        }
    }

    fun onNewToken(token: String) {
        secureStorageService.setString(KEY_FCM_TOKEN, token)
        scope.launch { register() }
    }

    /**
     * Gives this phone's token to the signed-in account. Does nothing without a
     * session; [AccountService] calls it again after every sign-in.
     */
    suspend fun register() {
        val token = secureStorageService.getString(KEY_FCM_TOKEN)
        if (token == null) {
            // Dropped at the last sign-out. Fetching a new one lands in onNewToken.
            initialize()
            return
        }
        supabaseService.registerDeviceToken(token, Build.MODEL)
    }

    /**
     * Stops messages for the account that's signing out. Call before the session
     * ends. If the server can't be told, the token itself is thrown away, so
     * messages sent to it go nowhere.
     */
    suspend fun unregister() {
        val token = secureStorageService.getString(KEY_FCM_TOKEN) ?: return
        if (!supabaseService.unregisterDeviceToken(token)) forgetToken()
    }

    fun forgetToken() {
        secureStorageService.remove(KEY_FCM_TOKEN)
        if (firebaseAvailable()) FirebaseMessaging.getInstance().deleteToken()
    }
}
