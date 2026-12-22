package com.pearsonmedia.lastlogged.service

import android.content.Context
import android.os.SystemClock
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.util.AppLog
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import javax.inject.Inject
import javax.inject.Singleton

sealed interface AuthenticationResult {
    data object Success : AuthenticationResult
    data object Cancelled : AuthenticationResult

    /** The phone has no fingerprint, face or screen lock to check against. */
    data object NothingEnrolled : AuthenticationResult
    data class Failed(val message: String) : AuthenticationResult
}

/**
 * The app lock.
 *
 * A new process starts locked. Leaving the app for up to [GRACE_MS] and coming back
 * doesn't lock it, so the share sheet, a purchase, Google sign-in or a glance at
 * another app don't ask again. Anything longer does.
 */
@Singleton
class BiometricService @Inject constructor(
    @ApplicationContext private val context: Context,
    private val secureStorageService: SecureStorageService
) {
    companion object {
        private const val TAG = "BiometricService"
        const val GRACE_MS = 30_000L

        /**
         * The one combination with a screen-lock fallback that works from API 26 to 36:
         * BIOMETRIC_STRONG with DEVICE_CREDENTIAL throws on 28 and 29. The lock hides a
         * screen and releases no key, so a weak biometric is enough.
         */
        const val AUTHENTICATORS = BIOMETRIC_WEAK or DEVICE_CREDENTIAL
    }

    val isEnabled: StateFlow<Boolean> = secureStorageService.biometricEnabled

    private val _isLocked = MutableStateFlow(isEnabled.value)
    val isLocked: StateFlow<Boolean> = _isLocked.asStateFlow()

    private var leftAt: Long? = null

    internal var elapsedTime: () -> Long = SystemClock::elapsedRealtime
    internal var canAuthenticate: () -> Int = { BiometricManager.from(context).canAuthenticate(AUTHENTICATORS) }
    internal var showPrompt: (FragmentActivity, BiometricPrompt.PromptInfo, BiometricPrompt.AuthenticationCallback) -> Unit =
        { activity, info, callback ->
            BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), callback).authenticate(info)
        }

    /** Android can't always say on older versions; then the prompt itself finds out. */
    val isAvailable: Boolean
        get() = canAuthenticate() in setOf(
            BiometricManager.BIOMETRIC_SUCCESS, BiometricManager.BIOMETRIC_STATUS_UNKNOWN
        )

    fun onLeave() {
        leftAt = elapsedTime()
    }

    /** Before anything is drawn. */
    fun onReturn() {
        val away = leftAt?.let { elapsedTime() - it } ?: 0
        leftAt = null
        if (isEnabled.value && away > GRACE_MS) _isLocked.value = true
    }

    fun unlock(activity: FragmentActivity, onResult: (AuthenticationResult) -> Unit) =
        authenticate(activity, R.string.biometric_prompt_title) { result ->
            if (result == AuthenticationResult.Success) _isLocked.value = false
            onResult(result)
        }

    /** Turning the lock off needs the same proof as turning it on. */
    fun setEnabled(activity: FragmentActivity, enabled: Boolean, onResult: (AuthenticationResult) -> Unit) =
        authenticate(
            activity,
            if (enabled) R.string.biometric_enable_title else R.string.biometric_disable_title
        ) { result ->
            if (result == AuthenticationResult.Success) secureStorageService.setBiometricEnabled(enabled)
            onResult(result)
        }

    private fun authenticate(activity: FragmentActivity, title: Int, onResult: (AuthenticationResult) -> Unit) {
        if (!isAvailable) {
            onResult(AuthenticationResult.NothingEnrolled)
            return
        }
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(context.getString(title))
            .setSubtitle(context.getString(R.string.biometric_prompt_subtitle))
            .setAllowedAuthenticators(AUTHENTICATORS)
            .build()
        showPrompt(activity, info, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) =
                onResult(AuthenticationResult.Success)

            // An unrecognised finger isn't reported here; the prompt lets the user try again.
            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                AppLog.w(TAG, "Authentication error $errorCode")
                onResult(
                    when (errorCode) {
                        BiometricPrompt.ERROR_USER_CANCELED,
                        BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                        BiometricPrompt.ERROR_CANCELED -> AuthenticationResult.Cancelled
                        BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL,
                        BiometricPrompt.ERROR_NO_BIOMETRICS,
                        BiometricPrompt.ERROR_HW_NOT_PRESENT -> AuthenticationResult.NothingEnrolled
                        BiometricPrompt.ERROR_LOCKOUT,
                        BiometricPrompt.ERROR_LOCKOUT_PERMANENT ->
                            AuthenticationResult.Failed(context.getString(R.string.biometric_too_many_attempts))
                        else -> AuthenticationResult.Failed(errString.toString())
                    }
                )
            }
        })
    }
}
