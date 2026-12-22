package com.pearsonmedia.lastlogged.ui.auth

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.service.AccountService
import com.pearsonmedia.lastlogged.service.GoogleSignInCancelledException
import com.pearsonmedia.lastlogged.service.GoogleSignInException
import com.pearsonmedia.lastlogged.service.GoogleSignInService
import com.pearsonmedia.lastlogged.service.NoGoogleAccountException
import com.pearsonmedia.lastlogged.service.SupabaseService
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import io.github.jan.supabase.auth.exception.AuthErrorCode
import io.github.jan.supabase.auth.exception.AuthRestException
import io.github.jan.supabase.exceptions.HttpRequestException
import io.github.jan.supabase.exceptions.RestException
import io.ktor.client.plugins.HttpRequestTimeoutException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import java.io.IOException
import javax.inject.Inject

enum class AuthMode { SIGN_IN, SIGN_UP, FORGOT_PASSWORD, EMAIL_CONFIRMATION }

data class AuthUiState(
    val mode: AuthMode = AuthMode.SIGN_IN,
    val email: String = "",
    val password: String = "",
    val isLoading: Boolean = false,
    val error: String? = null,
    val hasAgreedToTerms: Boolean = false,
    val failedAttempts: Int = 0,
    val cooldownSeconds: Int = 0,
    /** Until the confirmation email can be sent again. */
    val resendSeconds: Int = 0,
    val isSignedIn: Boolean = false,
    val currentUserEmail: String? = null,
    val successMessage: String? = null,
    /**
     * Changes of a signed-out account still on this phone. Signing in to a
     * different one removes them.
     */
    val unsyncedChangesAtRisk: Int = 0
)

@HiltViewModel
class AuthViewModel @Inject constructor(
    private val supabaseService: SupabaseService,
    private val accountService: AccountService,
    private val googleSignInService: GoogleSignInService,
    @ApplicationContext private val context: Context
) : ViewModel() {

    val isGoogleSignInAvailable: Boolean
        get() = googleSignInService.isConfigured

    private val _uiState = MutableStateFlow(AuthUiState())
    val uiState: StateFlow<AuthUiState> = _uiState.asStateFlow()

    private var cooldownJob: Job? = null
    private var resendJob: Job? = null

    private val emailRegex = Regex("^[A-Za-z0-9+_.-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$")

    init {
        viewModelScope.launch {
            combine(supabaseService.isSignedIn, supabaseService.currentUserEmail) { signedIn, email ->
                signedIn to email
            }.collect { (signedIn, email) ->
                _uiState.value = _uiState.value.copy(
                    isSignedIn = signedIn,
                    currentUserEmail = email ?: _uiState.value.currentUserEmail
                )
            }
        }
    }

    /** Called when the screen opens. */
    fun checkForUnsyncedChanges() {
        viewModelScope.launch {
            val count = accountService.unsyncedChangesAtRisk()
            _uiState.value = _uiState.value.copy(unsyncedChangesAtRisk = count)
        }
    }

    val isEmailValid: Boolean
        get() = _uiState.value.email.isEmpty() || emailRegex.matches(_uiState.value.email)

    val isPasswordValid: Boolean
        get() {
            val pw = _uiState.value.password
            if (pw.isEmpty()) return true
            return pw.length >= 8
                && pw.any { it.isUpperCase() }
                && pw.any { it.isLowerCase() }
                && pw.any { it.isDigit() }
                && pw.toByteArray().size <= MAX_PASSWORD_BYTES
        }

    /** String resources, one for each rule the password doesn't meet yet. */
    val passwordValidationMessages: List<Int>
        get() {
            val pw = _uiState.value.password
            if (pw.isEmpty()) return emptyList()
            val messages = mutableListOf<Int>()
            if (pw.length < 8) messages.add(R.string.password_rule_length)
            if (!pw.any { it.isUpperCase() }) messages.add(R.string.password_rule_upper)
            if (!pw.any { it.isLowerCase() }) messages.add(R.string.password_rule_lower)
            if (!pw.any { it.isDigit() }) messages.add(R.string.password_rule_digit)
            if (pw.toByteArray().size > MAX_PASSWORD_BYTES) messages.add(R.string.password_rule_max)
            return messages
        }

    val canSubmit: Boolean
        get() {
            val state = _uiState.value
            if (state.cooldownSeconds > 0) return false
            if (state.isLoading) return false
            if (!emailRegex.matches(state.email)) return false

            return when (state.mode) {
                AuthMode.SIGN_IN -> state.password.isNotEmpty()
                AuthMode.SIGN_UP -> isPasswordValid && state.password.isNotEmpty() && state.hasAgreedToTerms
                AuthMode.FORGOT_PASSWORD -> true
                AuthMode.EMAIL_CONFIRMATION -> false
            }
        }

    fun updateEmail(email: String) {
        _uiState.value = _uiState.value.copy(email = email.trim(), error = null)
    }

    fun updatePassword(password: String) {
        _uiState.value = _uiState.value.copy(password = password, error = null)
    }

    fun toggleTermsAgreement() {
        _uiState.value = _uiState.value.copy(hasAgreedToTerms = !_uiState.value.hasAgreedToTerms)
    }

    fun setMode(mode: AuthMode) {
        _uiState.value = _uiState.value.copy(mode = mode, error = null, successMessage = null)
    }

    fun signIn() {
        if (!canSubmit) return
        val email = _uiState.value.email
        val password = _uiState.value.password
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isLoading = true, error = null)
            try {
                supabaseService.signInEmail(email, password)
                _uiState.value = _uiState.value.copy(
                    isLoading = false,
                    failedAttempts = 0,
                    password = ""
                )
            } catch (e: Exception) {
                handleAuthError(e)
            }
        }
    }

    fun signUp() {
        if (!canSubmit) return
        val email = _uiState.value.email
        val password = _uiState.value.password
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isLoading = true, error = null)
            try {
                supabaseService.signUpEmail(email, password)
                _uiState.value = _uiState.value.copy(
                    isLoading = false,
                    mode = AuthMode.EMAIL_CONFIRMATION,
                    password = ""
                )
                startResendCooldown()
            } catch (e: Exception) {
                handleAuthError(e)
            }
        }
    }

    fun resetPassword() {
        if (!canSubmit) return
        val email = _uiState.value.email
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isLoading = true, error = null)
            try {
                supabaseService.resetPassword(email)
                _uiState.value = _uiState.value.copy(
                    isLoading = false,
                    successMessage = context.getString(R.string.reset_password_sent)
                )
            } catch (e: Exception) {
                handleAuthError(e)
            }
        }
    }

    fun resendConfirmation() {
        val email = _uiState.value.email
        if (email.isBlank() || _uiState.value.isLoading || _uiState.value.resendSeconds > 0) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isLoading = true, error = null, successMessage = null)
            try {
                supabaseService.resendConfirmation(email)
                _uiState.value = _uiState.value.copy(
                    isLoading = false,
                    successMessage = context.getString(R.string.confirmation_email_sent)
                )
                startResendCooldown()
            } catch (e: Exception) {
                handleAuthError(e)
            }
        }
    }

    fun continueWithGoogle(activityContext: Context) {
        if (!isGoogleSignInAvailable) return
        viewModelScope.launch {
            _uiState.value = _uiState.value.copy(isLoading = true, error = null)
            try {
                val idToken = googleSignInService.getGoogleIdToken(activityContext)
                supabaseService.signInWithGoogle(idToken)
                _uiState.value = _uiState.value.copy(
                    isLoading = false,
                    failedAttempts = 0
                )
            } catch (e: GoogleSignInCancelledException) {
                _uiState.value = _uiState.value.copy(isLoading = false)
            } catch (e: GoogleSignInException) {
                val message = if (e is NoGoogleAccountException) R.string.google_no_account
                else R.string.google_sign_in_failed
                _uiState.value = _uiState.value.copy(isLoading = false, error = context.getString(message))
            } catch (e: Exception) {
                handleAuthError(e)
            }
        }
    }

    private fun handleAuthError(error: Exception) {
        if (error is CancellationException) throw error
        val code = (error as? AuthRestException)?.errorCode
        val state = _uiState.value
        // Only a wrong password counts towards the pause. Being offline isn't guessing.
        val attempts = state.failedAttempts + if (code == AuthErrorCode.InvalidCredentials) 1 else 0
        _uiState.value = state.copy(
            isLoading = false,
            error = context.getString(authErrorMessage(error)),
            failedAttempts = attempts,
            // The screen with the button that sends the email again.
            mode = if (code == AuthErrorCode.EmailNotConfirmed) AuthMode.EMAIL_CONFIRMATION else state.mode
        )
        if (attempts >= MAX_ATTEMPTS) startCooldown()
    }

    private fun startResendCooldown() {
        resendJob?.cancel()
        resendJob = viewModelScope.launch {
            for (seconds in RESEND_SECONDS downTo 1) {
                _uiState.value = _uiState.value.copy(resendSeconds = seconds)
                delay(1000)
            }
            _uiState.value = _uiState.value.copy(resendSeconds = 0)
        }
    }

    private fun startCooldown() {
        cooldownJob?.cancel()
        cooldownJob = viewModelScope.launch {
            _uiState.value = _uiState.value.copy(cooldownSeconds = 30)
            repeat(30) {
                delay(1000)
                _uiState.value = _uiState.value.copy(
                    cooldownSeconds = _uiState.value.cooldownSeconds - 1
                )
            }
            _uiState.value = _uiState.value.copy(cooldownSeconds = 0, failedAttempts = 0)
        }
    }

    companion object {
        private const val MAX_ATTEMPTS = 5
        /** The server refuses to send another email to the same address any sooner. */
        const val RESEND_SECONDS = 60
        /** bcrypt ignores everything after this, so the server doesn't accept more. */
        const val MAX_PASSWORD_BYTES = 72
    }
}

internal fun authErrorMessage(error: Exception): Int = when (error) {
    is AuthRestException -> when (error.errorCode) {
        AuthErrorCode.InvalidCredentials -> R.string.auth_error_credentials
        AuthErrorCode.EmailNotConfirmed -> R.string.auth_error_not_confirmed
        AuthErrorCode.EmailExists, AuthErrorCode.UserAlreadyExists -> R.string.auth_error_exists
        AuthErrorCode.WeakPassword -> R.string.auth_error_weak_password
        AuthErrorCode.OverRequestRateLimit, AuthErrorCode.OverEmailSendRateLimit -> R.string.auth_error_rate_limit
        AuthErrorCode.EmailAddressInvalid -> R.string.email_invalid
        AuthErrorCode.SignupDisabled -> R.string.auth_error_signup_disabled
        AuthErrorCode.UserBanned -> R.string.auth_error_banned
        else -> R.string.error_generic
    }
    is HttpRequestException, is HttpRequestTimeoutException, is IOException -> R.string.auth_error_network
    is RestException -> if (error.statusCode == 429) R.string.auth_error_rate_limit else R.string.error_generic
    else -> R.string.error_generic
}
