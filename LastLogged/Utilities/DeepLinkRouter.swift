import Foundation
import Observation

/// Parses the URLs that can open the app and holds the pending destination
/// until a view is ready to navigate.
///
/// Mirrors `util/DeepLinks.kt` on Android — keep the accepted paths in sync with
/// `APP_LINK_PATHS` in `website/src/config/app-association.ts`, which is what
/// the served `apple-app-site-association` advertises.
@MainActor
@Observable
final class DeepLinkRouter {
    static let shared = DeepLinkRouter()

    enum Target: Equatable {
        case trackerDetail(UUID)
        case home
        /// From a widget only Premium can fill. Not reachable from the web.
        case premium
    }

    /// Set when a link arrives; cleared by whichever view consumes it.
    var pendingTarget: Target?

    private init() {}

    nonisolated static let webHost = "lastlogged.com"
    nonisolated static let customScheme = "lastlogged"

    nonisolated static let premiumURL = URL(string: "lastlogged://premium")!

    nonisolated static func trackerURL(_ id: UUID) -> URL {
        URL(string: "lastlogged://tracker/\(id.uuidString)")!
    }

    func handle(_ url: URL) {
        guard let target = Self.parse(url) else { return }
        pendingTarget = target
    }

    func consume() -> Target? {
        defer { pendingTarget = nil }
        return pendingTarget
    }

    /// Returns nil for anything unrecognised so a malformed or hostile link
    /// leaves the user on Home instead of routing somewhere unexpected.
    nonisolated static func parse(_ url: URL) -> Target? {
        let scheme = url.scheme?.lowercased()

        if scheme == customScheme {
            // lastlogged://tracker/<uuid> — the host carries the first component.
            switch url.host?.lowercased() {
            case "tracker":
                return url.pathComponents
                    .first { $0 != "/" }
                    .flatMap(trackerTarget)
            case "open":
                return .home
            case "premium":
                return .premium
            default:
                return nil
            }
        }

        guard scheme == "https", url.host?.lowercased() == webHost else { return nil }

        // https://lastlogged.com/tracker/<uuid>
        let components = url.pathComponents.filter { $0 != "/" }
        guard let first = components.first?.lowercased() else { return nil }

        switch first {
        case "tracker", "share":
            return components.dropFirst().first.flatMap(trackerTarget)
        case "open":
            return .home
        default:
            return nil
        }
    }

    private nonisolated static func trackerTarget(_ rawId: String) -> Target? {
        guard let uuid = UUID(uuidString: rawId.trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        return .trackerDetail(uuid)
    }
}
