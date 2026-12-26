package com.pearsonmedia.lastlogged.service

import android.content.Context
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class SecureStorageService @Inject constructor(
    @ApplicationContext private val context: Context
) {
    companion object {
        private const val PREFS_NAME = "lastlogged_secure_prefs"
        private const val PLAIN_PREFS_NAME = "lastlogged_settings"
        private const val KEY_IS_PREMIUM = "is_premium"
        private const val KEY_BIOMETRIC_ENABLED = "biometric_lock_enabled"
        private const val KEY_WALLPAPER_COLORS = "wallpaper_colors"
        private const val KEY_SUBSCRIPTION_TIER = "subscription_tier"
        private const val KEY_ONBOARDING_COMPLETED = "onboarding_completed"
        private const val KEY_REMINDERS_ENABLED = "reminders_enabled"
        private const val KEY_REMINDER_HOUR = "default_reminder_hour"
        private const val KEY_REMINDER_MINUTE = "default_reminder_minute"
        private const val KEY_SUCCESS_SOUND_ENABLED = "success_sound_enabled"
        private const val KEY_SHARE_USAGE_STATISTICS = "share_usage_statistics"
    }

    /**
     * Settings, the last known tier and sync bookmarks. None of it is a credential
     * (see [SecureSessionManager] for those), so a phone whose keystore is broken
     * keeps them unencrypted: losing them would repeat onboarding on every start and
     * switch the app lock off.
     */
    private val prefs by lazy {
        EncryptedPrefs.openOrNull(context, PREFS_NAME)
            ?: context.getSharedPreferences(PLAIN_PREFS_NAME, Context.MODE_PRIVATE)
    }

    // --- Premium Status ---

    fun getIsPremium(): Boolean = prefs.getBoolean(KEY_IS_PREMIUM, false)

    fun setIsPremium(isPremium: Boolean) {
        prefs.edit().putBoolean(KEY_IS_PREMIUM, isPremium).apply()
    }

    // --- Subscription Tier ---

    fun getSubscriptionTier(): String = prefs.getString(KEY_SUBSCRIPTION_TIER, "free") ?: "free"

    fun setSubscriptionTier(tier: String) {
        prefs.edit().putString(KEY_SUBSCRIPTION_TIER, tier).apply()
    }

    // --- Biometric Lock ---

    private val _biometricEnabled by lazy { MutableStateFlow(prefs.getBoolean(KEY_BIOMETRIC_ENABLED, false)) }
    val biometricEnabled: StateFlow<Boolean> get() = _biometricEnabled

    fun setBiometricEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_BIOMETRIC_ENABLED, enabled).apply()
        _biometricEnabled.value = enabled
    }

    // --- Appearance ---

    private val _wallpaperColors by lazy { MutableStateFlow(prefs.getBoolean(KEY_WALLPAPER_COLORS, false)) }

    /** Material You instead of the brand colors. */
    val wallpaperColors: StateFlow<Boolean> get() = _wallpaperColors

    fun setWallpaperColors(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_WALLPAPER_COLORS, enabled).apply()
        _wallpaperColors.value = enabled
    }

    // --- Onboarding ---

    fun getOnboardingCompleted(): Boolean = prefs.getBoolean(KEY_ONBOARDING_COMPLETED, false)

    fun setOnboardingCompleted(completed: Boolean) {
        prefs.edit().putBoolean(KEY_ONBOARDING_COMPLETED, completed).apply()
    }

    // --- Notification Preferences ---

    fun getRemindersEnabled(): Boolean = prefs.getBoolean(KEY_REMINDERS_ENABLED, true)

    fun setRemindersEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_REMINDERS_ENABLED, enabled).apply()
    }

    fun getDefaultReminderHour(): Int = prefs.getInt(KEY_REMINDER_HOUR, 9)

    fun setDefaultReminderHour(hour: Int) {
        prefs.edit().putInt(KEY_REMINDER_HOUR, hour).apply()
    }

    fun getDefaultReminderMinute(): Int = prefs.getInt(KEY_REMINDER_MINUTE, 0)

    fun setDefaultReminderMinute(minute: Int) {
        prefs.edit().putInt(KEY_REMINDER_MINUTE, minute).apply()
    }

    // Opt-in success chime when logging a completion (off by default).
    fun getSuccessSoundEnabled(): Boolean = prefs.getBoolean(KEY_SUCCESS_SOUND_ENABLED, false)

    fun setSuccessSoundEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_SUCCESS_SOUND_ENABLED, enabled).apply()
    }

    // --- Usage statistics ---

    fun getShareUsageStatistics(): Boolean = prefs.getBoolean(KEY_SHARE_USAGE_STATISTICS, true)

    fun setShareUsageStatistics(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_SHARE_USAGE_STATISTICS, enabled).apply()
    }

    // --- Bulk Clear ---

    /** Everything but a no to usage statistics, which deleting an account doesn't take back. */
    fun clearAll() {
        val sharesStatistics = getShareUsageStatistics()
        prefs.edit().clear().putBoolean(KEY_SHARE_USAGE_STATISTICS, sharesStatistics).apply()
        _biometricEnabled.value = false
        _wallpaperColors.value = false
    }

    // --- Generic Access ---

    fun getString(key: String, default: String? = null): String? = prefs.getString(key, default)

    fun setString(key: String, value: String) {
        prefs.edit().putString(key, value).apply()
    }

    fun getLong(key: String, default: Long = 0): Long = prefs.getLong(key, default)

    fun setLong(key: String, value: Long) {
        prefs.edit().putLong(key, value).apply()
    }

    fun getBoolean(key: String, default: Boolean = false): Boolean = prefs.getBoolean(key, default)

    fun setBoolean(key: String, value: Boolean) {
        prefs.edit().putBoolean(key, value).apply()
    }

    fun remove(key: String) {
        prefs.edit().remove(key).apply()
    }
}
