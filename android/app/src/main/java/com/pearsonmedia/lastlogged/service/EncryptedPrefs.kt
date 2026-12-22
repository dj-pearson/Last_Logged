package com.pearsonmedia.lastlogged.service

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKeys
import com.pearsonmedia.lastlogged.util.AppLog

/** SharedPreferences encrypted with a key that never leaves this phone's keystore. */
object EncryptedPrefs {

    private const val TAG = "EncryptedPrefs"

    /**
     * Null when the keystore can't be used at all. An unreadable file is deleted and
     * created again: its key doesn't survive a restore or a keystore reset, so nothing
     * in it can be recovered.
     */
    fun openOrNull(context: Context, name: String): SharedPreferences? = try {
        create(context, name)
    } catch (e: Exception) {
        AppLog.w(TAG, "$name is unreadable, starting it again", e)
        context.deleteSharedPreferences(name)
        try {
            create(context, name)
        } catch (retry: Exception) {
            AppLog.e(TAG, "$name can't be encrypted on this phone", retry)
            null
        }
    }

    private fun create(context: Context, name: String): SharedPreferences =
        EncryptedSharedPreferences.create(
            name,
            MasterKeys.getOrCreate(MasterKeys.AES256_GCM_SPEC),
            context,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
}
