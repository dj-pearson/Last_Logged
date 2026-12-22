import Foundation
import AuthenticationServices
import CryptoKit

@MainActor
@Observable
final class AuthViewModel {
    // MARK: - State

    var email = ""
    var password = ""
    var isSignUp = false
    var isLoading = false
    var errorMessage: String?
    var showingEmailForm = false
    var showingForgotPassword = false
    var resetPasswordSent = false
    var hasAgreedToTerms = false
    var showingEmailConfirmation = false
    var signUpEmail_: String = "" // Stores the email used for sign-up confirmation screen
    var resendCooldownSeconds = 0
    private var resendCooldownTimer: Task<Void, Never>?

    private var currentNonce: String?

    // MARK: - Rate Limiting

    private static let maxFailedAttempts = 5
    private static let cooldownDuration: TimeInterval = 30

    private var failedAttemptCount = 0
    private var cooldownTimer: Task<Void, Never>?

    private(set) var cooldownSecondsRemaining = 0

    var isLockedOut: Bool {
        cooldownSecondsRemaining > 0
    }

    // MARK: - Computed

    var isSignedIn: Bool {
        account.isSignedIn
    }

    var userEmail: String? {
        account.currentUserEmail
    }

    var isEmailValid: Bool {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let emailRegex = #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#
        return trimmed.range(of: emailRegex, options: .regularExpression) != nil
    }

    var emailValidationMessage: String? {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return isEmailValid ? nil : String(localized: "Enter a valid email address")
    }

    var isFormValid: Bool {
        guard isEmailValid else { return false }
        // Today's rules are for new passwords. An older one may break them and still work.
        return isSignUp ? isPasswordValid && hasAgreedToTerms : password.count >= Self.shortestPassword
    }

    /// Supabase's own default minimum. Nothing shorter can be right.
    private static let shortestPassword = 6

    var isPasswordValid: Bool {
        password.count >= 8
            && password.range(of: "[A-Z]", options: .regularExpression) != nil
            && password.range(of: "[a-z]", options: .regularExpression) != nil
            && password.range(of: "[0-9]", options: .regularExpression) != nil
    }

    var passwordValidationMessages: [String] {
        guard isSignUp else { return [] }
        var messages: [String] = []
        if password.count < 8 { messages.append(String(localized: "auth.password.minLength")) }
        if password.range(of: "[A-Z]", options: .regularExpression) == nil { messages.append(String(localized: "auth.password.uppercase")) }
        if password.range(of: "[a-z]", options: .regularExpression) == nil { messages.append(String(localized: "auth.password.lowercase")) }
        if password.range(of: "[0-9]", options: .regularExpression) == nil { messages.append(String(localized: "auth.password.number")) }
        return messages
    }

    // MARK: - Initialization

    private let account: SupabaseService

    init(account: SupabaseService = .shared) {
        self.account = account
    }

    // MARK: - Apple Sign In

    func configureAppleSignInRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = randomNonceString()
        currentNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = sha256(nonce)
    }

    func handleAppleSignInCompletion(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let appleIDCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let identityTokenData = appleIDCredential.identityToken,
                  let idToken = String(data: identityTokenData, encoding: .utf8),
                  let nonce = currentNonce else {
                errorMessage = String(localized: "auth.error.appleCredentials")
                return
            }

            isLoading = true
            errorMessage = nil
            let fullName = Self.displayName(from: appleIDCredential.fullName)

            Task {
                do {
                    try await account.signInWithApple(
                        idToken: idToken, nonce: nonce, fullName: fullName
                    )
                } catch {
                    errorMessage = Self.sanitizeAuthError(error)
                }
                isLoading = false
            }

        case .failure(let error):
            // ASAuthorizationError.canceled means user dismissed — not an error
            if (error as? ASAuthorizationError)?.code != .canceled {
                errorMessage = String(localized: "Sign in with Apple didn't finish. Please try again, or use your email address.")
                AnalyticsService.shared.trackError("apple_sign_in", error: error)
            }
        }
    }

    /// Apple gives the name only the first time someone signs in, and leaves it empty
    /// if they chose not to share it.
    static func displayName(from name: PersonNameComponents?) -> String? {
        guard let name else { return nil }
        let text = PersonNameComponentsFormatter.localizedString(from: name, style: .default)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - Email/Password

    func submitEmailForm() {
        guard isFormValid else { return }
        guard !isLockedOut else {
            errorMessage = String(localized: "auth.error.cooldownShort \(cooldownSecondsRemaining)")
            return
        }

        isLoading = true
        errorMessage = nil

        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)

        Task {
            // Server-side rate limit check
            let serverAllowed = await account.checkAuthRateLimit()
            guard serverAllowed else {
                errorMessage = String(localized: "auth.error.tooManyAttemptsGeneric")
                isLoading = false
                return
            }

            do {
                if isSignUp {
                    try await account.signUpEmail(
                        email: trimmedEmail, password: password, agreedToTerms: hasAgreedToTerms
                    )
                    // If not auto-signed in, show email confirmation screen
                    if !account.isSignedIn {
                        showConfirmation(for: trimmedEmail, justSent: true)
                        isLoading = false
                        return
                    }
                } else {
                    try await account.signInEmail(
                        email: trimmedEmail, password: password
                    )
                }
                // Success — reset rate limiting
                failedAttemptCount = 0
                cooldownTimer?.cancel()
                cooldownSecondsRemaining = 0
                email = ""
                password = ""
            } catch where Self.isUnconfirmed(error) {
                // The password was right. What's missing is the email link.
                showConfirmation(for: trimmedEmail, justSent: false)
            } catch let error as URLError {
                // The server never saw it, so it isn't a wrong guess.
                errorMessage = Self.sanitizeAuthError(error)
            } catch {
                failedAttemptCount += 1
                if failedAttemptCount >= Self.maxFailedAttempts {
                    startCooldown()
                    errorMessage = String(localized: "auth.error.cooldownLong \(Int(Self.cooldownDuration))")
                } else {
                    let remaining = Self.maxFailedAttempts - failedAttemptCount
                    let friendlyMessage = Self.sanitizeAuthError(error)
                    errorMessage = String(localized: "auth.error.attemptsRemaining \(friendlyMessage) \(remaining)")
                }
            }
            isLoading = false
        }
    }

    // MARK: - Email Confirmation

    private(set) var confirmationWasSent = false

    private func showConfirmation(for email: String, justSent: Bool) {
        signUpEmail_ = email
        confirmationWasSent = justSent
        showingEmailConfirmation = true
        errorMessage = nil
        password = ""
        if justSent { startResendCooldown() }
    }

    static func isUnconfirmed(_ error: any Error) -> Bool {
        error.localizedDescription.lowercased().contains("email not confirmed")
    }

    func resendConfirmationEmail() {
        guard resendCooldownSeconds <= 0 else { return }
        isLoading = true
        errorMessage = nil

        Task {
            do {
                try await account.resendConfirmation(email: signUpEmail_)
                confirmationWasSent = true
                startResendCooldown()
            } catch {
                errorMessage = String(localized: "auth.error.resendFailed")
            }
            isLoading = false
        }
    }

    private func startResendCooldown() {
        resendCooldownSeconds = 60
        resendCooldownTimer?.cancel()
        resendCooldownTimer = Task {
            while resendCooldownSeconds > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                resendCooldownSeconds -= 1
            }
        }
    }

    /// Back to the form, ready for the password.
    func dismissEmailConfirmation() {
        showingEmailConfirmation = false
        email = signUpEmail_
        isSignUp = false
        errorMessage = nil
        signUpEmail_ = ""
        resendCooldownTimer?.cancel()
        resendCooldownSeconds = 0
    }

    // MARK: - Password Reset

    func resetPassword() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard isEmailValid else {
            errorMessage = String(localized: "auth.error.emailRequired")
            return
        }
        guard resendCooldownSeconds <= 0 else { return }
        guard !isLockedOut else {
            errorMessage = String(localized: "auth.error.cooldownShort \(cooldownSecondsRemaining)")
            return
        }

        isLoading = true
        errorMessage = nil

        Task {
            do {
                try await account.resetPassword(email: trimmedEmail)
                resetPasswordSent = true
                startResendCooldown()
            } catch let error as URLError {
                errorMessage = Self.sanitizeAuthError(error)
            } catch {
                failedAttemptCount += 1
                if failedAttemptCount >= Self.maxFailedAttempts {
                    startCooldown()
                    errorMessage = String(localized: "auth.error.cooldownLong \(Int(Self.cooldownDuration))")
                } else {
                    errorMessage = String(localized: "auth.error.resetLinkFailed")
                }
            }
            isLoading = false
        }
    }

    func dismissPasswordReset() {
        showingForgotPassword = false
        resetPasswordSent = false
        errorMessage = nil
    }

    // MARK: - Cooldown

    private func startCooldown() {
        let end = Date().addingTimeInterval(Self.cooldownDuration)
        cooldownSecondsRemaining = Int(Self.cooldownDuration)
        cooldownTimer?.cancel()
        cooldownTimer = Task {
            while cooldownSecondsRemaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                // From the clock, because the app may have been asleep in between.
                cooldownSecondsRemaining = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
            }
            failedAttemptCount = 0
            errorMessage = nil
        }
    }

    // MARK: - Nonce Helpers

    private func randomNonceString(length: Int = 32) -> String {
        precondition(length > 0)
        var randomBytes = [UInt8](repeating: 0, count: length)
        let errorCode = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
        if errorCode != errSecSuccess {
            fatalError("Unable to generate nonce. SecRandomCopyBytes failed with OSStatus \(errorCode)")
        }
        let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String(randomBytes.map { charset[Int($0) % charset.count] })
    }

    private func sha256(_ input: String) -> String {
        let inputData = Data(input.utf8)
        let hashed = SHA256.hash(data: inputData)
        return hashed.compactMap { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Error Sanitization

    static func sanitizeAuthError(_ error: Error) -> String {
        if let error = error as? URLError {
            return AccountError(SyncFailure.from(urlError: error.code)).localizedDescription
        }
        let message = error.localizedDescription.lowercased()

        if message.contains("invalid login credentials") || message.contains("invalid_credentials") {
            return String(localized: "Incorrect email or password. Please try again.")
        }
        if message.contains("email not confirmed") {
            return String(localized: "Please confirm your email address before signing in. Check your inbox.")
        }
        if message.contains("user already registered") || message.contains("already been registered") {
            return String(localized: "An account with this email already exists. Try signing in instead.")
        }
        if message.contains("email rate limit") || message.contains("rate limit") {
            return String(localized: "Too many requests. Please wait a moment and try again.")
        }
        if message.contains("network") || message.contains("connection") || message.contains("offline") {
            return String(localized: "Network error. Please check your connection and try again.")
        }
        if message.contains("weak password") || message.contains("password") {
            return String(localized: "Password does not meet requirements. Please use a stronger password.")
        }
        if message.contains("signup is disabled") {
            return String(localized: "Sign up is currently unavailable. Please try again later.")
        }

        // Generic fallback — never expose raw error
        return String(localized: "Something went wrong. Please try again.")
    }
}
