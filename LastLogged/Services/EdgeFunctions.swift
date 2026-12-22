import Foundation

/// The app's own HTTP service, which runs on a different host from Supabase.
struct EdgeFunctions: Sendable {
    enum Route: String {
        case deleteAccount = "delete-account"
        case checkRateLimit = "auth/check-rate-limit"
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// nil when this build has no `EDGE_FUNCTIONS_URL`.
    let baseURL: URL?
    var transport: Transport = { try await URLSession.shared.data(for: $0) }

    static func configured() -> EdgeFunctions {
        EdgeFunctions(baseURL: AppSecrets.edgeFunctionsURL)
    }

    func url(for route: Route) -> URL? {
        baseURL?.appending(path: route.rawValue)
    }

    /// Succeeds only when the server confirms with a 200. Anything else leaves the
    /// account, and the local data, as they were.
    ///
    /// - Parameter appleCode: lets the server revoke the user's Apple token. Apple's
    ///   codes work once and for five minutes, so ask for a new one each time.
    func deleteAccount(accessToken: String, appleCode: String? = nil) async throws {
        guard let url = url(for: .deleteAccount) else { throw AccountError.notAvailable }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let appleCode {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["apple_authorization_code": appleCode])
        }

        let status: Int
        do {
            let (_, response) = try await transport(request)
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch let error as URLError {
            throw AccountError(SyncFailure.from(urlError: error.code))
        }
        switch status {
        case 200: return
        case 401: throw AccountError.sessionExpired
        default: throw AccountError.server
        }
    }

    /// Only an explicit 429 blocks. If the check itself fails, Supabase's own
    /// limits still apply, so nobody is locked out by an outage here.
    func isSignInAllowed() async -> Bool {
        guard let url = url(for: .checkRateLimit) else { return true }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (_, response) = try? await transport(request) else { return true }
        return (response as? HTTPURLResponse)?.statusCode != 429
    }
}

/// Account problems, in words the user can act on.
enum AccountError: Error, Equatable {
    case offline
    case server
    case sessionExpired
    case notAvailable

    init(_ failure: SyncFailure) {
        switch failure {
        case .offline: self = .offline
        case .unauthorized: self = .sessionExpired
        default: self = .server
        }
    }
}

extension AccountError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .offline: String(localized: "account.error.offline")
        case .server: String(localized: "account.error.server")
        case .sessionExpired: String(localized: "account.error.sessionExpired")
        case .notAvailable: String(localized: "account.error.notAvailable")
        }
    }
}
