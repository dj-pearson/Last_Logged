import SwiftUI
import SwiftData
import AuthenticationServices

struct AuthView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    /// Follows the text size, within the range Apple allows for its button.
    @ScaledMetric(relativeTo: .body) private var buttonHeight = 50.0
    @State private var viewModel: AuthViewModel?
    @State private var account = SupabaseService.shared
    @State private var isResolvingConflict = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case email, password, resetEmail }
    /// Where an error is shown, so it can be scrolled into view.
    private static let errorId = "auth-error"

    init(viewModel: AuthViewModel? = nil) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let viewModel {
                    if let conflict = account.accountConflict {
                        conflictView(conflict)
                    } else if viewModel.isSignedIn {
                        signedInView(viewModel: viewModel)
                    } else {
                        signInView(viewModel: viewModel)
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = AuthViewModel()
            }
        }
    }

    // MARK: - Signed In View

    private func signedInView(viewModel: AuthViewModel) -> some View {
        Form {
            Section {
                HStack {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text("Signed In")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if let email = viewModel.userEmail {
                            Text(email)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                Text("Your trackers are backed up to this account. Sign in on another device to see them there. If you sign out, they are removed from this device and stay in your account.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Another Account's Changes

    private func conflictView(_ conflict: SupabaseService.AccountConflict) -> some View {
        Form {
            Section {
                Text("This device has \(conflict.unsentCount) unsynced changes from the account that was signed in before. Nothing has been mixed together or uploaded.")
            }

            Section {
                Button("Keep Them and Sign Out") {
                    resolve { await account.resolveConflictByKeeping() }
                }
            } footer: {
                Text("Sign in with the earlier account to sync those changes first.")
            }

            Section {
                Button("Remove Them and Continue", role: .destructive) {
                    resolve { await account.resolveConflictByReplacing() }
                }
            } footer: {
                Text("The unsynced changes are deleted. Anything that account had already synced stays in that account.")
            }
        }
        .disabled(isResolvingConflict)
    }

    private func resolve(_ action: @escaping @MainActor () async -> Void) {
        isResolvingConflict = true
        Task {
            await action()
            isResolvingConflict = false
        }
    }

    // MARK: - Sign In View

    private func signInView(viewModel: AuthViewModel) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            if viewModel.showingEmailConfirmation {
                emailConfirmationView(viewModel: viewModel)
            } else if viewModel.showingForgotPassword {
                forgotPasswordView(viewModel: viewModel)
            } else {
            VStack(spacing: 24) {
                // Header
                VStack(spacing: 8) {
                    Image(systemName: "icloud.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text("Sign In to Sync")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text("Back up your data and access it across all your devices. Signing in is optional.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)
                .padding(.horizontal)

                // Apple Sign In
                SignInWithAppleButton(.signIn) { request in
                    viewModel.configureAppleSignInRequest(request)
                } onCompletion: { result in
                    viewModel.handleAppleSignInCompletion(result)
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                // The style is read once, when the button is made.
                .id(colorScheme)
                .frame(height: min(max(buttonHeight, 44), 64))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
                .accessibilityLabel("Sign in with Apple")
                .accessibilityHint("Use your Apple Account to sign in")

                // Apple makes the account on first use, so the agreement is stated here.
                Text("By continuing with Apple you agree to our [Terms of Service](https://lastlogged.com/terms) and [Privacy Policy](https://lastlogged.com/privacy).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .tint(Color.accentColor)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal)

                // With the email form open, its error sits above its own button.
                if !viewModel.showingEmailForm {
                    errorText(viewModel: viewModel)
                }

                // Divider
                HStack {
                    Rectangle().fill(.separator).frame(height: 1)
                    Text("or")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Rectangle().fill(.separator).frame(height: 1)
                }
                .padding(.horizontal)
                .accessibilityHidden(true)

                // Email toggle
                if viewModel.showingEmailForm {
                    emailFormView(viewModel: viewModel)
                } else {
                    Button {
                        withAnimation {
                            viewModel.showingEmailForm = true
                        }
                    } label: {
                        HStack {
                            Image(systemName: "envelope.fill")
                                .accessibilityHidden(true)
                            Text("Continue with Email")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                    .accessibilityLabel("Continue with email")
                    .accessibilityHint("Sign in or create an account using email")
                }

                if viewModel.isLoading {
                    ProgressView()
                }

                Spacer()
            }
            } // end else (not forgotPassword)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: viewModel.errorMessage) { _, message in
            guard let message else { return }
            UIAccessibility.post(notification: .announcement, argument: message)
            // Once the message has been laid out.
            Task { @MainActor in withAnimation { proxy.scrollTo(Self.errorId, anchor: .center) } }
        }
        }
    }

    /// Shown right above the button that caused it. `signInView` scrolls to it and
    /// reads it out.
    @ViewBuilder
    private func errorText(viewModel: AuthViewModel) -> some View {
        if let error = viewModel.errorMessage {
            Text(error)
                .foregroundStyle(UrgencyLevel.overdue.color)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal)
                .id(Self.errorId)
        }
    }

    // MARK: - Email Form

    private func emailFormView(viewModel: AuthViewModel) -> some View {
        VStack(spacing: 16) {
            // Sign up / Sign in toggle
            Picker("Mode", selection: Bindable(viewModel).isSignUp) {
                Text("Sign In").tag(false)
                Text("Sign Up").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            TextField("Email", text: Bindable(viewModel).email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .email)
                .submitLabel(.next)
                .onSubmit { focus = .password }
                .padding(.horizontal)

            // Inline email validation
            if let emailError = viewModel.emailValidationMessage {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(UrgencyLevel.overdue.color)
                        .accessibilityHidden(true)
                    Text(emailError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
            }

            SecureField("Password", text: Bindable(viewModel).password)
                .textContentType(passwordContentType(isSignUp: viewModel.isSignUp))
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .password)
                .submitLabel(viewModel.isSignUp ? .join : .go)
                .onSubmit { submit(viewModel) }
                .padding(.horizontal)

            // Inline password validation (sign-up only)
            if viewModel.isSignUp && !viewModel.password.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(viewModel.passwordValidationMessages, id: \.self) { message in
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(UrgencyLevel.overdue.color)
                                .accessibilityHidden(true)
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if viewModel.passwordValidationMessages.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(UrgencyLevel.onSchedule.color)
                                .accessibilityHidden(true)
                            Text("Password meets requirements")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
            }

            // Terms of Service agreement (sign-up only)
            if viewModel.isSignUp {
                Toggle(isOn: Bindable(viewModel).hasAgreedToTerms) {
                    Text("I agree to the [Terms of Service](https://lastlogged.com/terms) and [Privacy Policy](https://lastlogged.com/privacy).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .tint(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(TermsCheckboxStyle())
                .accessibilityIdentifier("terms-agreement")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
            }

            // Cooldown timer
            if viewModel.isLockedOut {
                cooldownNotice(viewModel: viewModel)
                    .padding(.horizontal)
            }

            errorText(viewModel: viewModel)

            Button {
                submit(viewModel)
            } label: {
                Text(viewModel.isSignUp ? "Create Account" : "Sign In")
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
            }
            .buttonStyle(.primary)
            .disabled(!viewModel.isFormValid || viewModel.isLoading || viewModel.isLockedOut)
            .padding(.horizontal)
            .accessibilityLabel(viewModel.isSignUp ? "Create account" : "Sign in")
            .accessibilityHint(viewModel.isSignUp ? "Create a new account with your email" : "Sign in with your email and password")

            // Forgot Password (sign-in only)
            if !viewModel.isSignUp {
                Button {
                    withAnimation {
                        viewModel.showingForgotPassword = true
                        viewModel.errorMessage = nil
                    }
                } label: {
                    Text("Forgot Password?")
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                }
                .padding(.top, 4)
                .accessibilityLabel("Forgot password")
                .accessibilityHint("Send a password reset link to your email")
            }
        }
    }

    /// A new password gets the system's strong password offer, except in the UI
    /// tests: on the simulator that sheet takes the keyboard's place, so the
    /// characters typed after the first one go nowhere.
    private func passwordContentType(isSignUp: Bool) -> UITextContentType? {
        guard isSignUp else { return .password }
        #if DEBUG
        if DemoMode.current != nil { return nil }
        #endif
        return .newPassword
    }

    private func submit(_ viewModel: AuthViewModel) {
        // Return always puts the keyboard away: on a phone it covers the terms
        // checkbox, which a new account still has to tick.
        focus = nil
        guard viewModel.isFormValid, !viewModel.isLoading, !viewModel.isLockedOut else { return }
        viewModel.submitEmailForm()
    }

    private func cooldownNotice(viewModel: AuthViewModel) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(UrgencyLevel.approaching.color)
                .accessibilityHidden(true)
            Text("Try again in \(viewModel.cooldownSecondsRemaining) seconds")
                .font(.subheadline)
                .foregroundStyle(UrgencyLevel.approaching.color)
        }
    }

    // MARK: - Email Confirmation View

    private func emailConfirmationView(viewModel: AuthViewModel) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "envelope.badge.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 32)
                .accessibilityHidden(true)

            Text("Confirm Your Email")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            Text(viewModel.confirmationWasSent
                ? "We've sent a confirmation link to:"
                : "This address hasn't been confirmed yet:")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text(viewModel.signUpEmail_)
                .font(.subheadline.bold())
                .foregroundStyle(.primary)

            Text("Open the link in that email, then come back here and sign in. If it has expired or was already used, send a new one.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            errorText(viewModel: viewModel)

            // Resend button with cooldown
            Button {
                viewModel.resendConfirmationEmail()
            } label: {
                if viewModel.resendCooldownSeconds > 0 {
                    Text("Resend in \(viewModel.resendCooldownSeconds) seconds")
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                } else {
                    Text("Resend Confirmation Email")
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                }
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.resendCooldownSeconds > 0 || viewModel.isLoading)
            .padding(.horizontal)
            .accessibilityLabel("Resend confirmation email")
            .accessibilityHint(viewModel.resendCooldownSeconds > 0
                ? Text("Available in \(viewModel.resendCooldownSeconds) seconds")
                : Text("Send another confirmation email"))

            Button {
                viewModel.dismissEmailConfirmation()
            } label: {
                Text("Back to Sign In")
                    .font(.subheadline)
                    .foregroundStyle(Color.accentColor)
            }

            if viewModel.isLoading {
                ProgressView()
            }
        }
    }

    // MARK: - Forgot Password View

    private func forgotPasswordView(viewModel: AuthViewModel) -> some View {
        VStack(spacing: 20) {
            if viewModel.resetPasswordSent {
                // Success state
                Image(systemName: "envelope.badge.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(UrgencyLevel.onSchedule.color)
                    .padding(.top, 24)
                    .accessibilityHidden(true)

                Text("Check Your Email")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)

                Text("If \(viewModel.email.trimmingCharacters(in: .whitespaces)) has an account, a password reset link is on its way. It opens a page where you choose a new one. Then come back here and sign in. If the link has expired, send another.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Button {
                    withAnimation { viewModel.dismissPasswordReset() }
                } label: {
                    Text("Back to Sign In")
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                }
                .buttonStyle(.primary)
                .padding(.horizontal)

                resetStatus(viewModel: viewModel)

                Button {
                    viewModel.resetPassword()
                } label: {
                    if viewModel.resendCooldownSeconds > 0 {
                        Text("Send again in \(viewModel.resendCooldownSeconds) seconds")
                    } else {
                        Text("Send Another Link")
                    }
                }
                .frame(minHeight: 44)
                .disabled(viewModel.resendCooldownSeconds > 0 || viewModel.isLoading)
            } else {
                // Input state
                Image(systemName: "lock.rotation")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 24)
                    .accessibilityHidden(true)

                Text("Reset Password")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)

                Text("Enter your email address and we'll send you a link to reset your password.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                TextField("Email", text: Bindable(viewModel).email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .resetEmail)
                    .submitLabel(.send)
                    .onSubmit {
                        guard viewModel.isEmailValid, !viewModel.isLoading, !viewModel.isLockedOut else { return }
                        focus = nil
                        viewModel.resetPassword()
                    }
                    .padding(.horizontal)

                if viewModel.isLockedOut {
                    cooldownNotice(viewModel: viewModel)
                }

                resetStatus(viewModel: viewModel)

                Button {
                    viewModel.resetPassword()
                } label: {
                    Text("Send Reset Link")
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                }
                .buttonStyle(.primary)
                .disabled(!viewModel.isEmailValid || viewModel.isLoading || viewModel.isLockedOut)
                .padding(.horizontal)
                .accessibilityLabel("Send reset link")
                .accessibilityHint("Send a password reset email")

                Button("Back to Sign In") {
                    withAnimation { viewModel.dismissPasswordReset() }
                }
                .font(.subheadline)
                .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder
    private func resetStatus(viewModel: AuthViewModel) -> some View {
        errorText(viewModel: viewModel)
        if viewModel.isLoading {
            ProgressView()
        }
    }
}

/// A checkbox, as iOS has no built-in one. The whole row toggles it, and links in
/// the label still open.
struct TermsCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                .font(.title3)
                .foregroundStyle(configuration.isOn ? Color.accentColor : .secondary)
                .frame(minWidth: 28)
            configuration.label
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("Checked") : Text("Not checked"))
        .accessibilityAction { configuration.isOn.toggle() }
    }
}

#Preview {
    AuthView()
        .modelContainer(for: [TrackerItem.self, CompletionLog.self, TrackerCategory.self], inMemory: true)
}
