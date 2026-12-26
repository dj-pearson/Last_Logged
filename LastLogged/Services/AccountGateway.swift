import Foundation

/// What the app needs from Supabase, apart from the sync tables. Token and
/// network problems are thrown as `SyncFailure`; sign-in and sign-up pass on the
/// original error so the form can explain it.
protocol AccountGateway: SyncBackend {
    var events: AsyncStream<AuthEvent> { get }

    /// Refreshes the access token first if it has run out.
    func accessToken() async throws -> String
    func refreshSession() async throws

    func signInWithApple(idToken: String, nonce: String, fullName: String?) async throws -> AuthUser
    /// Whether the signed-in account can be opened with Sign in with Apple.
    func hasAppleIdentity() async -> Bool
    func signIn(email: String, password: String) async throws -> AuthUser
    /// nil when the address has to be confirmed first.
    func signUp(email: String, password: String, agreedToTermsAt: Date?) async throws -> AuthUser?
    func sendPasswordReset(email: String) async throws
    func resendConfirmation(email: String) async throws
    /// Always clears the session on this device, even with no connection.
    func signOut() async

    /// `public.users.id` for an account.
    func profileId(for authId: UUID) async throws -> UUID
    func updateReminderProfile(_ profile: ReminderProfile, for authId: UUID) async throws
    func registerDevice(token: String, name: String) async throws
    func unregisterDevice(token: String) async throws
}
