package com.pearsonmedia.lastlogged.service

import android.app.Application
import android.os.Build
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.fragment.app.FragmentActivity
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.mockk.mockk
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.util.ReflectionHelpers

@RunWith(AndroidJUnit4::class)
class BiometricServiceTest {

    private val context = ApplicationProvider.getApplicationContext<Application>()
    private val storage = SecureStorageService(context)
    private val activity = mockk<FragmentActivity>()
    private var prompt: BiometricPrompt.AuthenticationCallback? = null
    private var status = BiometricManager.BIOMETRIC_SUCCESS
    private var elapsed = 1_000L
    private val results = mutableListOf<AuthenticationResult>()

    /** A new process: only what's on disk is left. */
    private fun newProcess() = BiometricService(context, SecureStorageService(context)).also { wire(it) }

    private fun wire(service: BiometricService) {
        service.elapsedTime = { elapsed }
        service.canAuthenticate = { status }
        service.showPrompt = { _, _, callback -> prompt = callback }
    }

    private fun succeed() = prompt!!.onAuthenticationSucceeded(mockk())

    @After
    fun tearDown() = storage.clearAll()

    @Test
    fun `a no to usage statistics outlives the account`() {
        assertTrue("on until someone turns it off", storage.getShareUsageStatistics())
        storage.setShareUsageStatistics(false)
        storage.setSuccessSoundEnabled(true)
        storage.clearAll()
        assertFalse(SecureStorageService(context).getShareUsageStatistics())
        assertFalse(storage.getSuccessSoundEnabled())
        storage.setShareUsageStatistics(true)
    }

    @Test
    fun `a new process starts locked and only a success opens it`() {
        storage.setBiometricEnabled(true)
        val service = newProcess()
        assertTrue(service.isLocked.value)
        service.unlock(activity, results::add)
        prompt!!.onAuthenticationError(BiometricPrompt.ERROR_USER_CANCELED, "")
        assertTrue(service.isLocked.value)
        prompt!!.onAuthenticationError(BiometricPrompt.ERROR_LOCKOUT, "")
        assertTrue(service.isLocked.value)
        succeed()
        assertFalse(service.isLocked.value)
        assertEquals(AuthenticationResult.Cancelled, results[0])
        assertTrue(results[1] is AuthenticationResult.Failed)
        assertEquals(AuthenticationResult.Success, results[2])
        assertFalse("off means off", BiometricService(context, SecureStorageService(context).apply { clearAll() }).isLocked.value)
    }

    @Test
    fun `turning it on and off both need a success`() {
        val service = newProcess()
        service.setEnabled(activity, true, results::add)
        assertFalse(service.isEnabled.value)
        prompt!!.onAuthenticationError(BiometricPrompt.ERROR_NEGATIVE_BUTTON, "")
        assertFalse(service.isEnabled.value)
        succeed()
        assertTrue(service.isEnabled.value)
        assertFalse("doesn't lock out the person who just proved it", service.isLocked.value)

        service.setEnabled(activity, false, results::add)
        assertTrue(service.isEnabled.value)
        succeed()
        assertFalse(service.isEnabled.value)
        assertFalse(newProcess().isLocked.value)
    }

    @Test
    fun `short trips don't lock and longer ones do`() {
        storage.setBiometricEnabled(true)
        val service = newProcess()
        service.unlock(activity, results::add)
        succeed()
        service.onLeave()
        elapsed += BiometricService.GRACE_MS
        service.onReturn()
        assertFalse(service.isLocked.value)
        service.onLeave()
        elapsed += BiometricService.GRACE_MS + 1
        service.onReturn()
        assertTrue(service.isLocked.value)
    }

    @Test
    fun `without any screen lock it stays shut and says why`() {
        storage.setBiometricEnabled(true)
        val service = newProcess()
        status = BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED
        service.unlock(activity, results::add)
        assertEquals(listOf<AuthenticationResult>(AuthenticationResult.NothingEnrolled), results)
        assertTrue(service.isLocked.value)
        status = BiometricManager.BIOMETRIC_SUCCESS
        service.unlock(activity, results::add)
        succeed()
        assertFalse(service.isLocked.value)
    }

    private fun build(authenticators: Int) = BiometricPrompt.PromptInfo.Builder()
        .setTitle("t")
        .setAllowedAuthenticators(authenticators)
        .build()

    /** The builder throws for a combination the Android version doesn't support. */
    @Test
    fun `the prompt is valid on every supported version`() {
        val actual = Build.VERSION.SDK_INT
        try {
            for (api in 26..36) {
                ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", api)
                build(BiometricService.AUTHENTICATORS)
                if (api in 28..29) {
                    assertThrows(IllegalArgumentException::class.java) {
                        build(BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                    }
                }
            }
        } finally {
            ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", actual)
        }
    }
}
