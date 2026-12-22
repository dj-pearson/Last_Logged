package com.pearsonmedia.lastlogged.service

import com.pearsonmedia.lastlogged.di.ApplicationScope
import com.pearsonmedia.lastlogged.util.AppLog
import io.github.jan.supabase.SupabaseClient
import io.github.jan.supabase.auth.OtpType
import io.github.jan.supabase.auth.SignOutScope
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.providers.Google
import io.github.jan.supabase.auth.providers.builtin.Email
import io.github.jan.supabase.auth.providers.builtin.IDToken
import io.github.jan.supabase.auth.status.SessionStatus
import io.github.jan.supabase.exceptions.RestException
import io.github.jan.supabase.postgrest.exception.PostgrestRestException
import io.github.jan.supabase.postgrest.postgrest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.time.Instant
import javax.inject.Inject
import javax.inject.Singleton

/** Supabase Auth: sign-in, sign-up and the state of the session. Sync lives in [SyncService]. */
@Singleton
class SupabaseService @Inject constructor(
    private val client: SupabaseClient,
    private val secureStorageService: SecureStorageService,
    @ApplicationScope private val scope: CoroutineScope
) : AuthGateway {

    companion object {
        /** Postgres: invalid_parameter_value. */
        private const val UNKNOWN_TIME_ZONE = "22023"

        private const val TAG = "SupabaseService"
        private const val KEY_PENDING_TERMS = "pending_terms_agreed_at"

        /** The website finishes both flows, so the links work on any device. */
        const val RESET_PASSWORD_URL = "https://lastlogged.com/auth/reset-password"
        const val EMAIL_CONFIRMED_URL = "https://lastlogged.com/auth/confirmed"
    }

    private val _authState = MutableStateFlow<AuthState>(AuthState.Loading)
    override val authState: StateFlow<AuthState> = _authState.asStateFlow()

    val isSignedIn: StateFlow<Boolean> = _authState
        .map { it is AuthState.SignedIn || it is AuthState.Unreachable }
        .stateIn(scope, SharingStarted.Eagerly, false)

    val currentUserEmail: StateFlow<String?> = _authState
        .map { (it as? AuthState.SignedIn)?.email }
        .stateIn(scope, SharingStarted.Eagerly, null)

    init {
        scope.launch {
            client.auth.sessionStatus.collect { status ->
                when (status) {
                    is SessionStatus.Authenticated -> {
                        val user = status.session.user ?: client.auth.currentUserOrNull()
                        if (user != null) {
                            _authState.value = AuthState.SignedIn(user.id.lowercase(), user.email)
                        }
                    }
                    is SessionStatus.NotAuthenticated -> _authState.value = AuthState.SignedOut
                    // The SDK keeps the session and retries on its own.
                    is SessionStatus.RefreshFailure ->
                        if (_authState.value !is AuthState.SignedIn) _authState.value = AuthState.Unreachable
                    SessionStatus.Initializing -> Unit
                }
            }
        }
    }

    suspend fun signInEmail(email: String, password: String) {
        client.auth.signInWith(Email) {
            this.email = email
            this.password = password
        }
    }

    /**
     * The profile row is created by a database trigger, which copies the terms
     * agreement and name from this metadata.
     */
    suspend fun signUpEmail(
        email: String,
        password: String,
        agreedToTermsAt: Instant = Instant.now(),
        fullName: String? = null
    ) {
        client.auth.signUpWith(Email, EMAIL_CONFIRMED_URL) {
            this.email = email
            this.password = password
            data = buildJsonObject {
                put("agreed_to_terms_at", agreedToTermsAt.toString())
                fullName?.takeIf { it.isNotBlank() }?.let { put("full_name", it) }
            }
        }
    }

    suspend fun resetPassword(email: String) {
        client.auth.resetPasswordForEmail(email, redirectUrl = RESET_PASSWORD_URL)
    }

    /** No redirect to pass: the email template builds its link from the server's SITE_URL. */
    suspend fun resendConfirmation(email: String) {
        client.auth.resendEmail(OtpType.Email.SIGNUP, email)
    }

    /**
     * Google sign-in carries no metadata, so the agreement is kept until the
     * profile row can be updated. That survives a failed request or a restart.
     */
    suspend fun signInWithGoogle(idToken: String, agreedToTermsAt: Instant = Instant.now()) {
        secureStorageService.setString(KEY_PENDING_TERMS, agreedToTermsAt.toString())
        try {
            client.auth.signInWith(IDToken) {
                this.idToken = idToken
                this.provider = Google
            }
        } catch (e: Exception) {
            secureStorageService.remove(KEY_PENDING_TERMS)
            throw e
        }
    }

    override suspend fun submitPendingTermsAgreement(authId: String) {
        val agreedAt = secureStorageService.getString(KEY_PENDING_TERMS) ?: return
        try {
            client.postgrest.from("users").update(
                buildJsonObject { put("agreed_to_terms_at", JsonPrimitive(agreedAt)) }
            ) {
                filter {
                    eq("auth_id", authId)
                    // An earlier agreement stands.
                    exact("agreed_to_terms_at", null)
                }
            }
            secureStorageService.remove(KEY_PENDING_TERMS)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.w(TAG, "Terms agreement not recorded yet, will try again", e)
        }
    }

    override suspend fun updateReminderProfile(authId: String, profile: ReminderProfile) {
        try {
            patchProfile(authId, profile)
        } catch (e: PostgrestRestException) {
            // A phone can know a time zone the server's list doesn't have yet.
            if (e.code != UNKNOWN_TIME_ZONE || profile.timeZone == null) throw e
            patchProfile(authId, profile.copy(timeZone = null))
        }
    }

    private suspend fun patchProfile(authId: String, profile: ReminderProfile) {
        client.postgrest.from("users").update(
            buildJsonObject {
                profile.timeZone?.let { put("timezone", it) }
                put("reminder_hour", profile.hour)
                put("reminders_enabled", profile.isEnabled)
            }
        ) { filter { eq("auth_id", authId) } }
    }

    override suspend fun accessToken(): String? = client.auth.currentAccessTokenOrNull()

    override suspend fun refreshSession(): RefreshResult = try {
        client.auth.refreshCurrentSession()
        RefreshResult.REFRESHED
    } catch (e: CancellationException) {
        throw e
    } catch (e: RestException) {
        if (e.statusCode in 400..499 && e.statusCode != 408 && e.statusCode != 429) {
            client.auth.clearSession()
            _authState.value = AuthState.SignedOut
            RefreshResult.EXPIRED
        } else {
            RefreshResult.UNREACHABLE
        }
    } catch (e: IllegalStateException) {
        // The SDK has no refresh token to use.
        client.auth.clearSession()
        _authState.value = AuthState.SignedOut
        RefreshResult.EXPIRED
    } catch (e: Exception) {
        RefreshResult.UNREACHABLE
    }

    override suspend fun endSession() {
        secureStorageService.remove(KEY_PENDING_TERMS)
        try {
            // The SDK's default scope would sign the user out of every device.
            client.auth.signOut(SignOutScope.LOCAL)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.w(TAG, "Server sign-out failed, dropping the session locally", e)
            client.auth.clearSession()
        }
        _authState.value = AuthState.SignedOut
    }

    // --- Push tokens ---

    /** Moves the token to the signed-in account. Returns false if it should be tried again. */
    suspend fun registerDeviceToken(token: String, deviceName: String?): Boolean =
        callDeviceRpc("register_device") {
            put("p_token", token)
            put("p_platform", "android")
            put("p_device_name", deviceName?.let(::JsonPrimitive) ?: JsonNull)
        }

    /** Must run while the session is still valid. */
    suspend fun unregisterDeviceToken(token: String): Boolean =
        callDeviceRpc("unregister_device") { put("p_token", token) }

    private suspend fun callDeviceRpc(
        function: String,
        params: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit
    ): Boolean {
        if (_authState.value !is AuthState.SignedIn) return false
        return try {
            client.postgrest.rpc(function, buildJsonObject(params))
            true
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.w(TAG, "$function failed", e)
            false
        }
    }
}
