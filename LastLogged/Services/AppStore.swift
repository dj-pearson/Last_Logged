import Foundation
import Observation
import SwiftData

/// Opens the database, and holds the way back when that fails. The app once crashed
/// here on every launch, with the user's history out of reach.
@MainActor
@Observable
final class AppStore {
    enum State {
        case ready(ModelContainer)
        case failed
    }

    private(set) var state = State.failed
    private(set) var resetFailed = false

    @ObservationIgnored private let url: URL?
    @ObservationIgnored private let open: () throws -> ModelContainer
    @ObservationIgnored private let onOpen: (ModelContainer) -> Void

    /// - Parameter onOpen: starts everything that needs the database. Runs once, after
    ///   the first time it opens.
    init(url: URL?, open: @escaping () throws -> ModelContainer, onOpen: @escaping (ModelContainer) -> Void) {
        self.url = url
        self.open = open
        self.onOpen = onOpen
        retry()
    }

    func retry() {
        guard case .failed = state else { return }
        do {
            let container = try open()
            state = .ready(container)
            onOpen(container)
        } catch {
            AnalyticsService.shared.trackError("store_open", error: error)
        }
    }

    /// SQLite keeps recent changes in the two files beside the main one.
    var files: [URL] {
        guard let url else { return [] }
        return ["", "-wal", "-shm"]
            .map { URL(filePath: url.path(percentEncoded: false) + $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    /// Deletes the database and starts over with an empty one.
    func reset() {
        do {
            for file in files { try FileManager.default.removeItem(at: file) }
            resetFailed = false
        } catch {
            resetFailed = true
            AnalyticsService.shared.trackError("store_reset", error: error)
            return
        }
        retry()
    }
}
