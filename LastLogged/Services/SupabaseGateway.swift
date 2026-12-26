import Foundation
import Supabase

/// The only file that talks to the Supabase SDK.
final class SupabaseGateway: AccountGateway {
    static let resetPasswordURL = URL(string: "https://lastlogged.com/auth/reset-password")!
    static let confirmedURL = URL(string: "https://lastlogged.com/auth/confirmed")!

    private let client: SupabaseClient

    init(url: URL, key: String) {
        client = SupabaseClient(
            supabaseURL: url,
            supabaseKey: key,
            options: SupabaseClientOptions(
                // Report the stored session straight away. The default waits for a
                // refresh and reports nothing when it fails, which looks the same
                // as never having signed in.
                auth: .init(emitLocalSessionAsInitialSession: true)
            )
        )
    }

    // MARK: - Session

    var events: AsyncStream<AuthEvent> {
        let changes = client.auth.authStateChanges
        return AsyncStream { continuation in
            let task = Task {
                for await (event, session) in changes {
                    let user = session.map { AuthUser(id: $0.user.id, email: $0.user.email) }
                    switch (event, user) {
                    case (.initialSession, _): continuation.yield(.initial(user))
                    case (.signedIn, let user?): continuation.yield(.signedIn(user))
                    case (.tokenRefreshed, let user?), (.userUpdated, let user?):
                        continuation.yield(.refreshed(user))
                    case (.signedOut, _): continuation.yield(.signedOut)
                    default: break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func accessToken() async throws -> String {
        try await mapped { try await client.auth.session.accessToken }
    }

    func refreshSession() async throws {
        try await mapped { _ = try await client.auth.refreshSession() }
    }

    func signInWithApple(idToken: String, nonce: String, fullName: String?) async throws -> AuthUser {
        let session = try await client.auth.signInWithIdToken(
            credentials: .init(provider: .apple, idToken: idToken, nonce: nonce)
        )
        // Apple sends the name only the first time, and never in the token.
        if let fullName, !fullName.isEmpty {
            _ = try? await client.from("users")
                .update(["display_name": fullName])
                .eq("auth_id", value: session.user.id.uuidString.lowercased())
                .execute()
        }
        // Apple passes no metadata on, so the agreement stated under the button is recorded
        // here. An earlier one stands.
        _ = try? await client.from("users")
            .update(["agreed_to_terms_at": SyncDate.string(from: Date())])
            .eq("auth_id", value: session.user.id.uuidString.lowercased())
            .is("agreed_to_terms_at", value: nil)
            .execute()
        return AuthUser(id: session.user.id, email: session.user.email)
    }

    func hasAppleIdentity() async -> Bool {
        // Asked fresh: the stored session doesn't know about an identity that was linked
        // on another device.
        let fresh = try? await client.auth.user()
        guard let user = fresh ?? client.auth.currentUser else { return false }
        return user.identities?.contains { $0.provider == Provider.apple.rawValue } ?? false
    }

    func signIn(email: String, password: String) async throws -> AuthUser {
        let session = try await client.auth.signIn(email: email, password: password)
        return AuthUser(id: session.user.id, email: session.user.email)
    }

    func signUp(email: String, password: String, agreedToTermsAt: Date?) async throws -> AuthUser? {
        var data: [String: AnyJSON] = [:]
        if let agreedToTermsAt {
            data["agreed_to_terms_at"] = .string(SyncDate.string(from: agreedToTermsAt))
        }
        let response = try await client.auth.signUp(
            email: email, password: password, data: data, redirectTo: Self.confirmedURL
        )
        return response.session.map { AuthUser(id: $0.user.id, email: $0.user.email) }
    }

    func sendPasswordReset(email: String) async throws {
        try await client.auth.resetPasswordForEmail(email, redirectTo: Self.resetPasswordURL)
    }

    func resendConfirmation(email: String) async throws {
        try await client.auth.resend(email: email, type: .signup, emailRedirectTo: Self.confirmedURL)
    }

    func signOut() async {
        // The SDK drops the stored session before it calls the server, so a failed
        // request still signs this device out. Other devices stay signed in.
        try? await client.auth.signOut(scope: .local)
    }

    // MARK: - Profile and device

    func profileId(for authId: UUID) async throws -> UUID {
        struct Profile: Decodable { let id: UUID }
        let rows: [Profile] = try await mapped {
            try await client.from("users")
                .select("id")
                .eq("auth_id", value: authId.uuidString.lowercased())
                .limit(1)
                .execute()
                .value
        }
        // The server makes the profile with the account and deletes it with the
        // account, in the same transaction. A token without one is a deleted account's.
        guard let profile = rows.first else { throw SyncFailure.accountGone }
        return profile.id
    }

    func updateReminderProfile(_ profile: ReminderProfile, for authId: UUID) async throws {
        try await mapped {
            _ = try await client.from("users")
                .update(profile, returning: .minimal)
                .eq("auth_id", value: authId.uuidString.lowercased())
                .execute()
        }
    }

    func registerDevice(token: String, name: String) async throws {
        try await mapped {
            _ = try await client.rpc(
                "register_device",
                params: ["p_token": token, "p_platform": "ios", "p_device_name": name]
            ).execute()
        }
    }

    func unregisterDevice(token: String) async throws {
        try await mapped {
            _ = try await client.rpc("unregister_device", params: ["p_token": token]).execute()
        }
    }

    // MARK: - Sync

    func pull<Row: SyncRow>(
        _: Row.Type, userId: UUID, from position: PullPosition, limit: Int
    ) async throws -> [Row] {
        try await mapped {
            var query = client.from(Row.table.rawValue)
                .select()
                .eq("user_id", value: userId.uuidString.lowercased())
            if case .since(let date) = position {
                query = query.gte("updated_at", value: SyncDate.string(from: date))
            }
            if let filter = position.orFilter {
                query = query.or(filter)
            }
            return try await query
                .order("updated_at")
                .order("id")
                .limit(limit)
                // `RetryPolicy` decides about retries.
                .retry(enabled: false)
                .execute()
                .value
        }
    }

    func push<Row: SyncRow>(_ rows: [Row]) async throws {
        try await mapped {
            _ = try await client.from(Row.table.rawValue)
                .upsert(rows, onConflict: "id", returning: .minimal)
                .execute()
        }
    }

    // MARK: - Errors

    private func mapped<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            throw Self.failure(from: error)
        }
    }

    static func failure(from error: any Error) -> SyncFailure {
        switch error {
        case let failure as SyncFailure:
            return failure
        case is CancellationError:
            return .cancelled
        case let error as URLError:
            return .from(urlError: error.code)
        case let error as PostgrestError:
            return .from(postgrestCode: error.code)
        case let error as HTTPError:
            return .from(httpStatus: error.response.statusCode)
        case let error as AuthError:
            return failure(fromAuth: error)
        case is DecodingError:
            return .permanent("decoding")
        default:
            return .transient(String(describing: type(of: error)))
        }
    }

    private static func failure(fromAuth error: AuthError) -> SyncFailure {
        switch error {
        case .sessionMissing:
            return .unauthorized
        case .refreshDiscarded:
            // Someone signed out or in while the refresh was running.
            return .cancelled
        case .api(_, let code, _, let response):
            if code == .userNotFound { return .accountGone }
            let ended: Set<ErrorCode> = [
                .refreshTokenNotFound, .refreshTokenAlreadyUsed, .sessionNotFound, .sessionExpired,
                .userBanned, .badJWT, .invalidJWT,
            ]
            return ended.contains(code) ? .unauthorized : .from(httpStatus: response.statusCode)
        default:
            return .permanent("auth")
        }
    }
}
