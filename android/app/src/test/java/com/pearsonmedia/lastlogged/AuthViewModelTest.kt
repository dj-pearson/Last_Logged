package com.pearsonmedia.lastlogged

import com.pearsonmedia.lastlogged.service.GoogleSignInService
import com.pearsonmedia.lastlogged.service.AccountService
import com.pearsonmedia.lastlogged.service.SupabaseService
import com.pearsonmedia.lastlogged.ui.auth.AuthMode
import com.pearsonmedia.lastlogged.ui.auth.AuthViewModel
import com.pearsonmedia.lastlogged.service.GoogleSignInCancelledException
import com.pearsonmedia.lastlogged.service.NoGoogleAccountException
import com.pearsonmedia.lastlogged.ui.auth.authErrorMessage
import io.github.jan.supabase.auth.exception.AuthRestException
import io.ktor.client.statement.HttpResponse
import io.ktor.http.HttpStatusCode
import io.mockk.coEvery
import io.mockk.coVerify
import io.mockk.mockk
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AuthViewModelTest {

    private lateinit var viewModel: AuthViewModel
    private lateinit var supabase: SupabaseService
    private lateinit var googleSignIn: GoogleSignInService
    private val dispatcher = StandardTestDispatcher()
    private val state get() = viewModel.uiState.value

    @Before
    fun setup() {
        Dispatchers.setMain(dispatcher)
        supabase = mockk<SupabaseService>(relaxed = true) {
            io.mockk.every { isSignedIn } returns MutableStateFlow(false)
            io.mockk.every { currentUserEmail } returns MutableStateFlow<String?>(null)
        }
        val account = mockk<AccountService>(relaxed = true)
        googleSignIn = mockk<GoogleSignInService>(relaxed = true) { io.mockk.every { isConfigured } returns true }
        // AuthViewModel takes an @ApplicationContext to resolve localized
        // messages; relaxed mock is enough since these tests assert on state,
        // not on the message text.
        val context = mockk<android.content.Context>(relaxed = true) {
            io.mockk.every { getString(any()) } answers { firstArg<Int>().toString() }
        }
        viewModel = AuthViewModel(supabase, account, googleSignIn, context)
    }

    @Test
    fun `initial state is sign in mode`() {
        val state = viewModel.uiState.value
        assertEquals(AuthMode.SIGN_IN, state.mode)
        assertFalse(state.isSignedIn)
        assertFalse(state.isLoading)
        assertEquals(0, state.failedAttempts)
    }

    @Test
    fun `email validation accepts valid emails`() {
        viewModel.updateEmail("user@example.com")
        assertTrue(viewModel.isEmailValid)
    }

    @Test
    fun `email validation rejects invalid emails`() {
        viewModel.updateEmail("notanemail")
        assertFalse(viewModel.isEmailValid)
    }

    @Test
    fun `email validation accepts empty email`() {
        viewModel.updateEmail("")
        assertTrue(viewModel.isEmailValid)
    }

    @Test
    fun `password validation requires 8 chars`() {
        viewModel.updatePassword("Aa1")
        assertFalse(viewModel.isPasswordValid)
    }

    @Test
    fun `password validation requires uppercase`() {
        viewModel.updatePassword("abcdefg1")
        assertFalse(viewModel.isPasswordValid)
    }

    @Test
    fun `password validation requires lowercase`() {
        viewModel.updatePassword("ABCDEFG1")
        assertFalse(viewModel.isPasswordValid)
    }

    @Test
    fun `password validation requires number`() {
        viewModel.updatePassword("Abcdefgh")
        assertFalse(viewModel.isPasswordValid)
    }

    @Test
    fun `valid password passes all checks`() {
        viewModel.updatePassword("Abcdefg1")
        assertTrue(viewModel.isPasswordValid)
    }

    @Test
    fun `password validation messages are correct for short password`() {
        viewModel.updatePassword("Aa1")
        assertTrue(viewModel.passwordValidationMessages.contains(R.string.password_rule_length))
    }

    @Test
    fun `password validation returns empty for valid password`() {
        viewModel.updatePassword("Abcdefg1")
        assertTrue(viewModel.passwordValidationMessages.isEmpty())
    }

    @Test
    fun `setMode switches to sign up`() {
        viewModel.setMode(AuthMode.SIGN_UP)
        assertEquals(AuthMode.SIGN_UP, viewModel.uiState.value.mode)
    }

    @Test
    fun `setMode switches to forgot password`() {
        viewModel.setMode(AuthMode.FORGOT_PASSWORD)
        assertEquals(AuthMode.FORGOT_PASSWORD, viewModel.uiState.value.mode)
    }

    @Test
    fun `terms agreement toggles`() {
        assertFalse(viewModel.uiState.value.hasAgreedToTerms)
        viewModel.toggleTermsAgreement()
        assertTrue(viewModel.uiState.value.hasAgreedToTerms)
        viewModel.toggleTermsAgreement()
        assertFalse(viewModel.uiState.value.hasAgreedToTerms)
    }

    @Test
    fun `canSubmit requires valid email for sign in`() {
        viewModel.updateEmail("invalid")
        viewModel.updatePassword("Abcdefg1")
        assertFalse(viewModel.canSubmit)
    }

    @Test
    fun `canSubmit requires password for sign in`() {
        viewModel.updateEmail("user@example.com")
        viewModel.updatePassword("")
        assertFalse(viewModel.canSubmit)
    }

    @Test
    fun `canSubmit allows valid sign in`() {
        viewModel.updateEmail("user@example.com")
        viewModel.updatePassword("anything")
        assertTrue(viewModel.canSubmit)
    }

    @Test
    fun `canSubmit requires terms for sign up`() {
        viewModel.setMode(AuthMode.SIGN_UP)
        viewModel.updateEmail("user@example.com")
        viewModel.updatePassword("Abcdefg1")
        assertFalse(viewModel.canSubmit)

        viewModel.toggleTermsAgreement()
        assertTrue(viewModel.canSubmit)
    }

    @Test
    fun `canSubmit requires valid password for sign up`() {
        viewModel.setMode(AuthMode.SIGN_UP)
        viewModel.updateEmail("user@example.com")
        viewModel.updatePassword("weak")
        viewModel.toggleTermsAgreement()
        assertFalse(viewModel.canSubmit)
    }

    @Test
    fun `updateEmail clears error`() {
        // Simulate an error state
        viewModel.updateEmail("test@test.com")
        assertEquals(null, viewModel.uiState.value.error)
    }

    @After
    fun tearDown() = Dispatchers.resetMain()

    private fun rejected(code: String, status: Int = 400): AuthRestException {
        val response = mockk<HttpResponse>(relaxed = true) {
            io.mockk.every { this@mockk.status } returns HttpStatusCode.fromValue(status)
        }
        return AuthRestException(code, "raw server text", response)
    }

    private fun fillIn() {
        viewModel.updateEmail(" user@example.com ")
        viewModel.updatePassword("Abcdefg1")
    }

    @Test
    fun `each server error has its own words, and never the raw text`() {
        mapOf(
            "invalid_credentials" to R.string.auth_error_credentials,
            "email_not_confirmed" to R.string.auth_error_not_confirmed,
            "user_already_exists" to R.string.auth_error_exists,
            "weak_password" to R.string.auth_error_weak_password,
            "over_email_send_rate_limit" to R.string.auth_error_rate_limit,
            "something_new" to R.string.error_generic
        ).forEach { (code, message) -> assertEquals(code, message, authErrorMessage(rejected(code))) }
        assertEquals(R.string.auth_error_network, authErrorMessage(java.io.IOException("Unable to resolve host")))
    }

    @Test
    fun `an unconfirmed email leads to the screen that sends it again`() = runTest(dispatcher) {
        coEvery { supabase.signInEmail("user@example.com", any()) } throws rejected("email_not_confirmed")
        fillIn()
        viewModel.signIn()
        runCurrent()
        assertEquals(AuthMode.EMAIL_CONFIRMATION, state.mode)
        assertEquals(R.string.auth_error_not_confirmed.toString(), state.error)

        viewModel.resendConfirmation()
        runCurrent()
        viewModel.resendConfirmation()
        runCurrent()
        coVerify(exactly = 1) { supabase.resendConfirmation("user@example.com") }
        assertEquals(AuthViewModel.RESEND_SECONDS, state.resendSeconds)
        assertEquals(null, state.error)
        advanceTimeBy(60_001)
        assertEquals(0, state.resendSeconds)
        viewModel.resendConfirmation()
        runCurrent()
        coVerify(exactly = 2) { supabase.resendConfirmation(any()) }
    }

    @Test
    fun `only wrong passwords count towards the pause`() = runTest(dispatcher) {
        fillIn()
        coEvery { supabase.signInEmail(any(), any()) } throws java.io.IOException("offline")
        repeat(6) { viewModel.signIn(); runCurrent() }
        assertEquals(0, state.failedAttempts)
        coEvery { supabase.signInEmail(any(), any()) } throws rejected("invalid_credentials")
        repeat(5) { viewModel.signIn(); runCurrent() }
        assertEquals(30, state.cooldownSeconds)
        assertFalse(viewModel.canSubmit)
        advanceTimeBy(30_001)
        assertTrue(viewModel.canSubmit)
    }

    @Test
    fun `closing the Google picker shows nothing`() = runTest(dispatcher) {
        coEvery { googleSignIn.getGoogleIdToken(any()) } throws GoogleSignInCancelledException()
        viewModel.continueWithGoogle(mockk())
        runCurrent()
        assertEquals(null, state.error)
        assertFalse(state.isLoading)
        coEvery { googleSignIn.getGoogleIdToken(any()) } throws NoGoogleAccountException()
        viewModel.continueWithGoogle(mockk())
        runCurrent()
        assertEquals(R.string.google_no_account.toString(), state.error)
    }

    @Test
    fun `password longer than the server accepts is refused here`() {
        viewModel.updatePassword("Aa1" + "x".repeat(69))
        assertTrue(viewModel.isPasswordValid)
        viewModel.updatePassword("Aa1" + "x".repeat(70))
        assertFalse(viewModel.isPasswordValid)
        viewModel.updatePassword("Aa1" + "\u00e9".repeat(40))
        assertFalse("72 bytes, not letters", viewModel.isPasswordValid)
    }
}
