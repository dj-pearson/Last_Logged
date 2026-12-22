package com.pearsonmedia.lastlogged.ui.auth

import android.widget.Toast
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.platform.LocalAutofillManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import com.pearsonmedia.lastlogged.R
import com.pearsonmedia.lastlogged.ui.components.AppScaffold
import com.pearsonmedia.lastlogged.ui.components.findActivity
import com.pearsonmedia.lastlogged.util.UrlOpener

@Composable
fun AuthScreen(
    onNavigateBack: () -> Unit,
    viewModel: AuthViewModel = hiltViewModel()
) {
    val uiState by viewModel.uiState.collectAsState()
    val context = LocalContext.current
    val autofill = LocalAutofillManager.current
    LaunchedEffect(Unit) { viewModel.checkForUnsyncedChanges() }
    LaunchedEffect(uiState.isSignedIn) {
        if (uiState.isSignedIn) {
            // Lets the password manager offer to save what was typed.
            autofill?.commit()
            // Signing in starts a sync by itself; Settings shows how it's going.
            Toast.makeText(context, R.string.signed_in_syncing, Toast.LENGTH_LONG).show()
            onNavigateBack()
        }
    }

    AppScaffold(
        title = stringResource(
            when (uiState.mode) {
                AuthMode.SIGN_IN -> R.string.sign_in
                AuthMode.SIGN_UP -> R.string.sign_up
                AuthMode.FORGOT_PASSWORD -> R.string.reset_password_title
                AuthMode.EMAIL_CONFIRMATION -> R.string.email_confirmation_title
            }
        ),
        onBack = onNavigateBack
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(padding)
                .padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) { Column(Modifier.widthIn(max = 480.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (uiState.unsyncedChangesAtRisk > 0) {
                Text(
                    text = pluralStringResource(
                        R.plurals.unsynced_from_previous_account,
                        uiState.unsyncedChangesAtRisk,
                        uiState.unsyncedChangesAtRisk
                    ),
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.fillMaxWidth()
                )
                Spacer(modifier = Modifier.height(16.dp))
            }
            when (uiState.mode) {
                AuthMode.EMAIL_CONFIRMATION -> EmailConfirmationContent(
                    uiState = uiState,
                    onResend = viewModel::resendConfirmation,
                    onBackToSignIn = { viewModel.setMode(AuthMode.SIGN_IN) }
                )
                else -> AuthFormContent(
                    uiState = uiState,
                    viewModel = viewModel
                )
            }
        } }
    }
}

@Composable
private fun AuthFormContent(
    uiState: AuthUiState,
    viewModel: AuthViewModel
) {
    var passwordVisible by remember { mutableStateOf(false) }

    val isSignUp = uiState.mode == AuthMode.SIGN_UP
    val submit = {
        when (uiState.mode) {
            AuthMode.SIGN_IN -> viewModel.signIn()
            AuthMode.SIGN_UP -> viewModel.signUp()
            AuthMode.FORGOT_PASSWORD -> viewModel.resetPassword()
            AuthMode.EMAIL_CONFIRMATION -> Unit
        }
    }

    Text(
        stringResource(
            if (uiState.mode == AuthMode.FORGOT_PASSWORD) R.string.reset_password_explained
            else R.string.account_explained
        ),
        style = MaterialTheme.typography.bodyLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.fillMaxWidth()
    )
    Spacer(modifier = Modifier.height(16.dp))

    // Email field
    OutlinedTextField(
        value = uiState.email,
        onValueChange = { viewModel.updateEmail(it) },
        label = { Text(stringResource(R.string.email_label)) },
        keyboardOptions = KeyboardOptions(
            keyboardType = KeyboardType.Email,
            imeAction = if (uiState.mode == AuthMode.FORGOT_PASSWORD) ImeAction.Send else ImeAction.Next
        ),
        keyboardActions = KeyboardActions(onSend = { submit() }),
        isError = uiState.email.isNotEmpty() && !viewModel.isEmailValid,
        supportingText = {
            if (uiState.email.isNotEmpty() && !viewModel.isEmailValid) {
                Text(stringResource(R.string.email_invalid), color = MaterialTheme.colorScheme.error)
            }
        },
        singleLine = true,
        modifier = Modifier
            .fillMaxWidth()
            .semantics { contentType = ContentType.Username + ContentType.EmailAddress }
    )

    // Password field (not shown for forgot password)
    if (uiState.mode != AuthMode.FORGOT_PASSWORD) {
        Spacer(modifier = Modifier.height(12.dp))
        OutlinedTextField(
            value = uiState.password,
            onValueChange = { viewModel.updatePassword(it) },
            label = { Text(stringResource(R.string.password_label)) },
            visualTransformation = if (passwordVisible) VisualTransformation.None
                else PasswordVisualTransformation(),
            trailingIcon = {
                IconButton(onClick = { passwordVisible = !passwordVisible }) {
                    Icon(
                        if (passwordVisible) Icons.Default.VisibilityOff
                        else Icons.Default.Visibility,
                        contentDescription = stringResource(
                            if (passwordVisible) R.string.hide_password else R.string.show_password
                        )
                    )
                }
            },
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Password,
                // Signing up still needs the box below ticked, so just close the keyboard.
                imeAction = if (isSignUp) ImeAction.Done else ImeAction.Go
            ),
            keyboardActions = KeyboardActions(onGo = { submit() }),
            singleLine = true,
            modifier = Modifier
                .fillMaxWidth()
                .semantics { contentType = if (isSignUp) ContentType.NewPassword else ContentType.Password }
        )

        // Password validation hints (sign up only)
        if (uiState.mode == AuthMode.SIGN_UP && uiState.password.isNotEmpty()) {
            val messages = viewModel.passwordValidationMessages
            if (messages.isNotEmpty()) {
                Spacer(modifier = Modifier.height(4.dp))
                // Lined up with the supporting text of the field above.
                Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
                    Text(
                        stringResource(R.string.password_still_needs),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error
                    )
                    messages.forEach { msg ->
                        Text(
                            stringResource(msg),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error
                        )
                    }
                }
            }
        }
    }

    // stringResource() is @Composable and cannot be called inside the
    // semantics {} lambda, so it is read here and captured.
    val termsA11y = stringResource(R.string.terms_agreement_a11y)

    // Terms agreement (sign up only)
    if (uiState.mode == AuthMode.SIGN_UP) {
        Spacer(modifier = Modifier.height(12.dp))
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth()
        ) {
            Checkbox(
                checked = uiState.hasAgreedToTerms,
                onCheckedChange = { viewModel.toggleTermsAgreement() },
                modifier = Modifier.semantics { contentDescription = termsA11y }
            )
            Spacer(modifier = Modifier.width(4.dp))
            Text(
                text = textWithLegalLinks(R.string.terms_agreement),
                style = MaterialTheme.typography.bodyMedium
            )
        }
    }

    // Error message
    uiState.error?.let { error ->
        Spacer(modifier = Modifier.height(12.dp))
        Text(
            text = error,
            color = MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.bodyMedium,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .semantics { liveRegion = LiveRegionMode.Assertive }
        )
    }

    // Success message
    uiState.successMessage?.let { message ->
        Spacer(modifier = Modifier.height(12.dp))
        Text(
            text = message,
            color = MaterialTheme.colorScheme.primary,
            style = MaterialTheme.typography.bodyMedium,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .semantics { liveRegion = LiveRegionMode.Polite }
        )
    }

    // Cooldown message
    if (uiState.cooldownSeconds > 0) {
        Spacer(modifier = Modifier.height(12.dp))
        Text(
            text = pluralStringResource(
                R.plurals.rate_limit_cooldown,
                uiState.cooldownSeconds,
                uiState.cooldownSeconds
            ),
            color = MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.bodySmall
        )
    }

    Spacer(modifier = Modifier.height(24.dp))

    // Submit button
    Button(
        onClick = submit,
        enabled = viewModel.canSubmit,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
    ) {
        if (uiState.isLoading) {
            CircularProgressIndicator(
                modifier = Modifier.height(20.dp).width(20.dp),
                strokeWidth = 2.dp,
                color = MaterialTheme.colorScheme.onPrimary
            )
        } else {
            Text(
                when (uiState.mode) {
                    AuthMode.SIGN_IN -> stringResource(R.string.sign_in)
                    AuthMode.SIGN_UP -> stringResource(R.string.sign_up)
                    AuthMode.FORGOT_PASSWORD -> stringResource(R.string.send_reset_link)
                    AuthMode.EMAIL_CONFIRMATION -> ""
                }
            )
        }
    }

    // Google Sign-In (only on SIGN_IN / SIGN_UP and only when configured)
    if (viewModel.isGoogleSignInAvailable &&
        (uiState.mode == AuthMode.SIGN_IN || uiState.mode == AuthMode.SIGN_UP)
    ) {
        val context = LocalContext.current
        Spacer(modifier = Modifier.height(16.dp))
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth()
        ) {
            HorizontalDivider(modifier = Modifier.weight(1f))
            Text(
                text = stringResource(R.string.auth_divider_or),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 8.dp)
            )
            HorizontalDivider(modifier = Modifier.weight(1f))
        }
        Spacer(modifier = Modifier.height(12.dp))
        OutlinedButton(
            onClick = {
                val activity = context.findActivity()
                if (activity != null) viewModel.continueWithGoogle(activity)
            },
            enabled = !uiState.isLoading,
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 52.dp)
        ) {
            Text(stringResource(id = R.string.google_sign_in))
        }
        Spacer(modifier = Modifier.height(8.dp))
        // Google creates the account on first use, so the agreement is stated here.
        Text(
            text = textWithLegalLinks(R.string.google_terms_notice),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center
        )
    }

    Spacer(modifier = Modifier.height(16.dp))

    // Mode switching buttons
    when (uiState.mode) {
        AuthMode.SIGN_IN -> {
            TextButton(onClick = { viewModel.setMode(AuthMode.SIGN_UP) }) {
                Text(stringResource(R.string.auth_no_account_prompt))
            }
            TextButton(onClick = { viewModel.setMode(AuthMode.FORGOT_PASSWORD) }) {
                Text(stringResource(R.string.forgot_password))
            }
        }
        AuthMode.SIGN_UP -> {
            TextButton(onClick = { viewModel.setMode(AuthMode.SIGN_IN) }) {
                Text(stringResource(R.string.auth_have_account_prompt))
            }
        }
        AuthMode.FORGOT_PASSWORD -> {
            TextButton(onClick = { viewModel.setMode(AuthMode.SIGN_IN) }) {
                Text(stringResource(R.string.back_to_sign_in))
            }
        }
        AuthMode.EMAIL_CONFIRMATION -> { /* handled separately */ }
    }
}

@Composable
private fun EmailConfirmationContent(
    uiState: AuthUiState,
    onResend: () -> Unit,
    onBackToSignIn: () -> Unit
) {
    Spacer(modifier = Modifier.height(32.dp))

    Icon(
        Icons.Default.Email,
        contentDescription = null,
        modifier = Modifier.height(64.dp).width(64.dp),
        tint = MaterialTheme.colorScheme.primary
    )

    Spacer(modifier = Modifier.height(24.dp))

    Text(
        text = stringResource(R.string.email_confirmation_sent_to),
        style = MaterialTheme.typography.bodyLarge,
        textAlign = TextAlign.Center
    )

    Text(
        text = uiState.email,
        style = MaterialTheme.typography.bodyLarge,
        color = MaterialTheme.colorScheme.primary,
        textAlign = TextAlign.Center
    )

    Spacer(modifier = Modifier.height(16.dp))

    Text(
        text = stringResource(R.string.email_confirmation_check_inbox),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center,
        modifier = Modifier.padding(horizontal = 32.dp)
    )

    Spacer(modifier = Modifier.height(24.dp))
    val message = uiState.error ?: uiState.successMessage
    if (message != null) {
        Text(
            text = message,
            color = if (uiState.error != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
            style = MaterialTheme.typography.bodyMedium,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .padding(bottom = 16.dp)
                .semantics { liveRegion = LiveRegionMode.Polite }
        )
    }

    Button(onClick = onResend, enabled = !uiState.isLoading && uiState.resendSeconds == 0) {
        Text(
            if (uiState.resendSeconds > 0) {
                pluralStringResource(R.plurals.resend_in, uiState.resendSeconds, uiState.resendSeconds)
            } else {
                stringResource(R.string.resend_confirmation)
            }
        )
    }

    TextButton(onClick = onBackToSignIn) {
        Text(stringResource(R.string.back_to_sign_in))
    }
}

/** Turns the two document names inside [text] into links. */
@Composable
private fun textWithLegalLinks(text: Int): AnnotatedString {
    val context = LocalContext.current
    val terms = stringResource(R.string.terms_of_service)
    val privacy = stringResource(R.string.privacy_policy)
    val full = stringResource(text, terms, privacy)
    val style = TextLinkStyles(
        SpanStyle(color = MaterialTheme.colorScheme.primary, textDecoration = TextDecoration.Underline)
    )
    return buildAnnotatedString {
        append(full)
        listOf(terms to UrlOpener::openTerms, privacy to UrlOpener::openPrivacy).forEach { (label, open) ->
            val start = full.indexOf(label)
            if (start >= 0) {
                addLink(LinkAnnotation.Clickable(label, style) { open(context) }, start, start + label.length)
            }
        }
    }
}
