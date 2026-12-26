import Supabase
import SwiftData
import XCTest
@testable import LastLogged

@MainActor
final class AccountTests: XCTestCase {
    private var database: FakeDatabase!

    override func setUp() async throws {
        database = FakeDatabase()
    }

    // MARK: - Session state

    func testNeverSignedInIsNotAnError() async throws {
        let phone = try Phone(database)
        await phone.service.handle(.initial(nil))
        await phone.service.sync()

        XCTAssertEqual(phone.service.session, .signedOut)
        XCTAssertFalse(phone.service.showsExpiryNotice)
        XCTAssertNil(phone.service.lastFailure)
        XCTAssertEqual(phone.gateway.tokenRequests, 0)
        XCTAssertEqual(database.pullCount, 0)
    }

    func testBeingOfflineDoesNotSignAnyoneOut() async throws {
        let phone = try Phone(database)
        await phone.signIn(Account())
        _ = try phone.addTracker("Oil")
        phone.gateway.tokenFailure = .offline
        await phone.service.sync()

        XCTAssertTrue(phone.service.isSignedIn)
        XCTAssertFalse(phone.service.showsExpiryNotice)
        XCTAssertEqual(phone.service.lastFailure, .offline)
        XCTAssertEqual(phone.service.unsentCount, 1)
    }

    func testARevokedRefreshTokenEndsTheSessionAndKeepsTheData() async throws {
        let phone = try Phone(database)
        let account = Account()
        await phone.signIn(account)
        _ = try phone.addTracker("Oil")
        phone.gateway.tokenFailure = .unauthorized
        phone.gateway.refreshFailure = .unauthorized
        await phone.service.sync()

        XCTAssertEqual(phone.service.session, .expired(account.user))
        XCTAssertTrue(phone.service.showsExpiryNotice)
        XCTAssertEqual(try phone.trackers().count, 1)

        phone.service.dismissExpiryNotice()
        XCTAssertFalse(phone.service.showsExpiryNotice)
        XCTAssertTrue(phone.service.session.isExpired)

        // Signing back in to the same account picks up where it left off.
        phone.gateway.tokenFailure = nil
        await phone.signIn(account)
        XCTAssertEqual(database.rows(.trackers).count, 1)
    }

    func testARefusedTokenIsRefreshedOnce() async throws {
        let phone = try Phone(database)
        await phone.signIn(Account())
        database.pullFailures[.categories] = [.unauthorized]
        await phone.service.sync()
        XCTAssertEqual(phone.gateway.refreshes, 1)
        XCTAssertTrue(phone.service.isSignedIn)
        XCTAssertNil(phone.service.lastFailure)
    }

    func testASessionThatVanishedBetweenLaunchesIsExpired() {
        let owner = UUID()
        XCTAssertEqual(
            SessionState.unknown.reduce(.initial(nil), localOwner: owner), .expired(AuthUser(id: owner))
        )
        XCTAssertEqual(SessionState.unknown.reduce(.initial(nil)), .signedOut)
        let user = AuthUser(id: owner)
        XCTAssertEqual(SessionState.unknown.reduce(.initial(user)), .signedIn(user))
        XCTAssertEqual(SessionState.signedIn(user).reduce(.signedOut), .expired(user))
        XCTAssertEqual(SessionState.signedIn(user).reduce(.signedOut, isRequested: true), .signedOut)
    }

    func testTwoCallersShareOnePass() async throws {
        let phone = try Phone(database)
        await phone.signIn(Account())
        database.resetCounters()
        var overlapping = 0
        phone.gateway.beforeToken = { [service = phone.service] in
            overlapping += 1
            XCTAssertTrue(service.isSyncing)
            XCTAssertEqual(overlapping, 1)
            await Task.yield()
            overlapping -= 1
        }
        async let first: Void = phone.service.sync()
        async let second: Void = phone.service.sync()
        _ = await (first, second)
        XCTAssertFalse(phone.service.isSyncing)
        XCTAssertLessThanOrEqual(database.pullCount, 6, "one pass, plus one for the second request")
    }

    // MARK: - Two people, one phone

    func testTheNextPersonSeesNoneOfTheLastPersonsData() async throws {
        let phone = try Phone(database)
        let a = Account(), b = Account()
        await phone.signIn(a)
        let secret = try phone.addTracker("A's medication")
        TrackerStore.logCompletion(for: secret, in: phone.context)
        phone.service.scheduleSync()

        let result = await phone.service.signOut()
        XCTAssertEqual(result, .done)
        XCTAssertEqual(phone.service.session, .signedOut)
        XCTAssertEqual(try phone.trackers().count, 0)
        XCTAssertNil(try SyncState.existing(in: phone.context))
        XCTAssertGreaterThan(phone.device.clears, 0)

        await phone.signIn(b)
        XCTAssertEqual(try phone.trackers().count, 0)
        XCTAssertEqual(try phone.logs().count, 0)
        for table in SyncTable.allCases {
            XCTAssertTrue(
                database.rows(table).filter { ($0["user_id"] as? String) == b.profileId.uuidString }
                    .allSatisfy { ($0["name"] as? String) != "A's medication" }
            )
        }
        XCTAssertEqual(database.liveRows(.trackers).count, 1, "A's copy is still in A's account")
    }

    func testSignOutUnregistersThisPhoneBeforeEndingTheSession() async throws {
        let phone = try Phone(database)
        phone.device.pushToken = "abc"
        await phone.signIn(Account())
        XCTAssertEqual(phone.gateway.devices, ["abc"])
        _ = await phone.service.signOut()
        XCTAssertEqual(phone.gateway.devices, [])
        XCTAssertEqual(phone.gateway.calls, ["register", "unregister", "signOut"])
    }

    func testSignOutAsksBeforeLosingChanges() async throws {
        let phone = try Phone(database)
        await phone.signIn(Account())
        _ = try phone.addTracker("Oil")
        phone.service.networkDidChange(isAvailable: false)

        let asked = await phone.service.signOut()
        XCTAssertEqual(asked, .unsentChanges(waiting: 1, refused: 0))
        XCTAssertTrue(phone.service.isSignedIn)
        XCTAssertEqual(try phone.trackers().count, 1)

        let forced = await phone.service.signOut(discardingUnsent: true)
        XCTAssertEqual(forced, .done)
        XCTAssertFalse(phone.service.isSignedIn)
        XCTAssertEqual(try phone.trackers().count, 0)
    }

    func testAnotherAccountsUnsentChangesWaitForADecision() async throws {
        let phone = try Phone(database)
        let a = Account(), b = Account()
        await phone.signIn(a)
        _ = try phone.addTracker("A's tracker")
        await phone.service.handle(.signedOut)
        await phone.signIn(b)

        XCTAssertEqual(phone.service.accountConflict?.unsentCount, 1)
        XCTAssertTrue(database.rows(.trackers).isEmpty)

        await phone.service.resolveConflictByKeeping()
        XCTAssertNil(phone.service.accountConflict)
        XCTAssertFalse(phone.service.isSignedIn)
        XCTAssertEqual(try phone.trackers().count, 1)

        // Plain Sign Out is just as careful.
        await phone.signIn(b)
        let result = await phone.service.signOut()
        XCTAssertEqual(result, .done)
        XCTAssertEqual(try phone.trackers().count, 1)

        await phone.signIn(b)
        await phone.service.resolveConflictByReplacing()
        await phone.service.sync()
        XCTAssertEqual(try phone.trackers().count, 0)
        XCTAssertEqual(try SyncState.current(in: phone.context).ownerAuthId, b.user.id)
        XCTAssertTrue(database.rows(.trackers).isEmpty)
    }

    // MARK: - Deleting the account

    private func edge(status: Int) -> EdgeFunctions {
        EdgeFunctions(baseURL: URL(string: "https://edge.example.com")) { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testDeletingTheAccountClearsThisPhone() async throws {
        let phone = try Phone(database, edge: edge(status: 200))
        let account = Account()
        await phone.signIn(account)
        _ = try phone.addTracker("Oil")
        XCTAssertEqual(phone.purchases.user, account.user.id.uuidString.lowercased())

        try await phone.service.deleteAccount()
        XCTAssertEqual(phone.service.session, .signedOut)
        XCTAssertEqual(try phone.trackers().count, 0)
        XCTAssertEqual(try phone.categories().count, 6)
        XCTAssertNil(try SyncState.existing(in: phone.context))
        XCTAssertNil(phone.purchases.user)
        XCTAssertGreaterThan(phone.device.clears, 0)
    }

    /// What the server was asked, in order.
    private final class Requests: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [[String: String]] = []
        var bodies: [[String: String]] { lock.withLock { stored } }

        func record(_ request: URLRequest) {
            let body = request.httpBody.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
            lock.withLock { stored.append(body ?? [:]) }
        }

        func edge() -> EdgeFunctions {
            EdgeFunctions(baseURL: URL(string: "https://edge.example.com")) { request in
                self.record(request)
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
    }

    private struct Cancelled: Error {}

    func testAnAppleAccountSendsAFreshCode() async throws {
        let requests = Requests()
        let phone = try Phone(database, edge: requests.edge())
        phone.gateway.usesApple = true
        await phone.signIn(Account())
        let settings = SettingsViewModel(modelContext: phone.context, account: phone.service)

        XCTAssertNil(settings.deleteAccount { "early" }, "DELETE wasn't typed")
        settings.deleteConfirmationText = "DELETE"
        await settings.deleteAccount { "fresh-code" }?.value
        XCTAssertEqual(requests.bodies, [["apple_authorization_code": "fresh-code"]])
        XCTAssertFalse(phone.service.isSignedIn)
        XCTAssertFalse(settings.isDeletingAccount)
        XCTAssertNotNil(settings.noticeMessage)
    }

    func testCancellingApplesSheetAsksFirst() async throws {
        let requests = Requests()
        let phone = try Phone(database, edge: requests.edge())
        phone.gateway.usesApple = true
        await phone.signIn(Account())
        _ = try phone.addTracker("Oil")
        let settings = SettingsViewModel(modelContext: phone.context, account: phone.service)
        settings.deleteConfirmationText = "DELETE"
        await settings.deleteAccount { throw Cancelled() }?.value

        XCTAssertTrue(settings.asksToDeleteWithoutApple)
        XCTAssertNil(settings.lastError)
        XCTAssertFalse(settings.isDeletingAccount)
        XCTAssertTrue(requests.bodies.isEmpty)
        XCTAssertTrue(phone.service.isSignedIn)
        XCTAssertEqual(try phone.trackers().count, 1)

        await settings.deleteAccountWithoutApple()?.value
        XCTAssertEqual(requests.bodies, [[:]])
        XCTAssertFalse(phone.service.isSignedIn)
    }

    func testAnEmailAccountNeverSeesApplesSheet() async throws {
        let requests = Requests()
        let phone = try Phone(database, edge: requests.edge())
        await phone.signIn(Account())
        let settings = SettingsViewModel(modelContext: phone.context, account: phone.service)
        settings.deleteConfirmationText = "DELETE"
        await settings.deleteAccount {
            XCTFail("asked Apple")
            return ""
        }?.value
        XCTAssertEqual(requests.bodies, [[:]])
        XCTAssertFalse(phone.service.isSignedIn)
    }

    func testOfflineFailsBeforeApplesSheet() async throws {
        let phone = try Phone(database, edge: edge(status: 200))
        phone.gateway.usesApple = true
        await phone.signIn(Account())
        phone.service.networkDidChange(isAvailable: false)
        let settings = SettingsViewModel(modelContext: phone.context, account: phone.service)
        settings.deleteConfirmationText = "DELETE"
        await settings.deleteAccount {
            XCTFail("asked Apple")
            return ""
        }?.value
        XCTAssertEqual(settings.lastError, AccountError.offline.localizedDescription)
        XCTAssertTrue(phone.service.isSignedIn)
    }

    // MARK: - Clear All Data

    func testClearAllDataClearsTheAccountToo() async throws {
        let phone = try Phone(database), account = Account()
        await phone.signIn(account)
        TrackerStore.logCompletion(for: try phone.addTracker("Oil"), in: phone.context)
        await phone.service.sync()
        XCTAssertEqual(database.liveRows(.logs).count, 1)

        SettingsViewModel(modelContext: phone.context, account: phone.service).clearAllData()
        await phone.service.sync()
        XCTAssertTrue(database.liveRows(.trackers).isEmpty)
        XCTAssertTrue(database.liveRows(.logs).isEmpty)
        XCTAssertEqual(database.rows(.trackers).count, 1, "a tombstone, for the other devices")
        XCTAssertEqual(database.liveRows(.categories).count, 6)
        XCTAssertTrue(phone.service.isSignedIn)
    }

    /// Only what is on the phone can be deleted. An account it has never read would come
    /// back whole at the first sync.
    func testClearAllDataReadsAnAccountItHasNeverSeen() async throws {
        let account = Account()
        let first = try Phone(database)
        await first.signIn(account)
        _ = try first.addTracker("Oil")
        await first.service.sync()

        let second = try Phone(database)
        second.gateway.tokenFailure = .offline
        await second.signIn(account)
        _ = try second.addTracker("Mine")
        let settings = SettingsViewModel(modelContext: second.context, account: second.service)
        await settings.clearAllData()?.value
        XCTAssertNotNil(settings.lastError)
        XCTAssertFalse(settings.isClearingData)
        XCTAssertEqual(try second.trackers().map(\.name), ["Mine"], "nothing was cleared")

        second.gateway.tokenFailure = nil
        settings.dismissAlert()
        await settings.clearAllData()?.value
        await second.service.sync()
        XCTAssertNil(settings.lastError)
        XCTAssertTrue(try second.trackers().isEmpty)
        XCTAssertTrue(database.liveRows(.trackers).isEmpty)
    }

    func testAFailedDeletionChangesNothing() async throws {
        let phone = try Phone(database, edge: edge(status: 500))
        await phone.signIn(Account())
        _ = try phone.addTracker("Oil")
        do {
            try await phone.service.deleteAccount()
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? AccountError, .server)
        }
        XCTAssertTrue(phone.service.isSignedIn)
        XCTAssertEqual(try phone.trackers().count, 1)
    }

    /// The server deleted the account, and the answer never arrived.
    func testADeletionWhoseAnswerWasLostEndsTheSession() async throws {
        let account = Account()
        let phone = try Phone(database, edge: edge(status: 504))
        await phone.signIn(account)
        _ = try phone.addTracker("Oil")
        phone.gateway.deletedAccounts = [account.user.id]

        try await phone.service.deleteAccount()
        XCTAssertEqual(phone.service.session, .signedOut)
        XCTAssertEqual(try phone.trackers().count, 0)
        XCTAssertNil(try SyncState.existing(in: phone.context))
    }

    /// The same, when the deletion finishes only after the app has given up asking.
    func testAnAccountFoundGoneAtTheNextSyncEndsTheSession() async throws {
        let account = Account()
        let phone = try Phone(database, edge: edge(status: 504))
        await phone.signIn(account)
        _ = try phone.addTracker("Oil")
        do {
            try await phone.service.deleteAccount()
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? AccountError, .server)
        }
        XCTAssertTrue(phone.service.isSignedIn)

        phone.gateway.deletedAccounts = [account.user.id]
        await phone.service.sync()
        XCTAssertEqual(phone.service.session, .signedOut)
        XCTAssertFalse(phone.service.showsExpiryNotice)
        XCTAssertEqual(try phone.trackers().count, 0)
        XCTAssertEqual(phone.gateway.calls.last, "signOut")
    }

    func testAMissingUserIsAGoneAccountNotAnExpiredSession() {
        let response = HTTPURLResponse(
            url: URL(string: "https://supabase.example.com")!, statusCode: 403, httpVersion: nil, headerFields: nil
        )!
        let missing = AuthError.api(message: "", errorCode: .userNotFound, underlyingData: Data(), underlyingResponse: response)
        XCTAssertEqual(SupabaseGateway.failure(from: missing), .accountGone)
        let revoked = AuthError.api(
            message: "", errorCode: .refreshTokenNotFound, underlyingData: Data(), underlyingResponse: response
        )
        XCTAssertEqual(SupabaseGateway.failure(from: revoked), .unauthorized)
    }

    // MARK: - Refused changes

    func testRefusedChangesAreTheirOwnStateAndCanBeSentAgain() async throws {
        let phone = try Phone(database)
        await phone.signIn(Account())
        let item = try phone.addTracker("Oil")
        database.refusedIds = [item.id]
        await phone.service.sync()

        XCTAssertNil(phone.service.lastFailure)
        XCTAssertEqual(phone.service.refusedCount, 1)
        XCTAssertEqual(phone.service.statusText, "1 change wasn't accepted")
        XCTAssertEqual(phone.service.statusIcon, "xmark.icloud")
        let settings = SettingsViewModel(modelContext: phone.context, account: phone.service)
        XCTAssertEqual(settings.refusedCount, 1)

        // The reason went away, say a limit was raised.
        database.refusedIds = []
        await settings.retryRefusedChanges().value
        XCTAssertEqual(phone.service.refusedCount, 0)
        XCTAssertEqual(phone.service.unsentCount, 0)
        XCTAssertEqual(database.liveRows(.trackers).count, 1)
        XCTAssertTrue(phone.service.statusText.hasPrefix("Synced"))
    }

    func testDiscardingRefusedChangesGoesBackToWhatTheServerHas() async throws {
        let phone = try Phone(database)
        await phone.signIn(Account())
        let kept = try phone.addTracker("Oil")
        await phone.service.sync()
        kept.name = "Refused name"
        kept.markEdited()
        let fresh = try phone.addTracker("Never accepted")
        try phone.context.save()
        database.refusedIds = [kept.id, fresh.id]
        await phone.service.sync()
        XCTAssertEqual(phone.service.refusedCount, 2)

        database.refusedIds = []
        await SettingsViewModel(modelContext: phone.context, account: phone.service).discardRefusedChanges().value
        XCTAssertEqual(phone.service.refusedCount, 0)
        XCTAssertEqual(phone.service.unsentCount, 0)
        XCTAssertEqual(try phone.trackers().map(\.name), ["Oil"])
        XCTAssertEqual(database.liveRows(.trackers).map { $0["name"] as? String }, ["Oil"])
        XCTAssertNil(phone.service.lastFailure)
    }

    func testSigningOutAfterARefusalSaysWhatWouldBeLost() async throws {
        let phone = try Phone(database)
        await phone.signIn(Account())
        let refused = try phone.addTracker("Oil")
        database.refusedIds = [refused.id]
        await phone.service.sync()

        let settings = SettingsViewModel(modelContext: phone.context, account: phone.service)
        await settings.signOut().value
        XCTAssertEqual(settings.unsentAtSignOut, .init(waiting: 0, refused: 1))
        XCTAssertTrue(settings.signOutWarning.contains("didn't accept 1 change"), settings.signOutWarning)
        XCTAssertTrue(phone.service.isSignedIn)

        _ = try phone.addTracker("Haircut")
        phone.service.networkDidChange(isAvailable: false)
        let asked = await phone.service.signOut()
        XCTAssertEqual(asked, .unsentChanges(waiting: 1, refused: 1))
        settings.unsentAtSignOut = .init(waiting: 1, refused: 1)
        XCTAssertTrue(settings.signOutWarning.contains("1 the server didn't accept"), settings.signOutWarning)
        settings.unsentAtSignOut = .init(waiting: 2, refused: 0)
        XCTAssertTrue(settings.signOutWarning.hasPrefix("2 changes haven't been backed up yet"), settings.signOutWarning)

        await settings.signOut(discardingUnsent: true).value
        XCTAssertFalse(phone.service.isSignedIn)
        XCTAssertEqual(try phone.trackers().count, 0)
    }
}

// MARK: - Edge functions

final class EdgeFunctionsTests: XCTestCase {
    private let base = URL(string: "https://edge.example.com")

    func testBothCallsUseTheEdgeHost() {
        let edge = EdgeFunctions(baseURL: base)
        XCTAssertEqual(edge.url(for: .deleteAccount)?.absoluteString, "https://edge.example.com/delete-account")
        XCTAssertEqual(
            edge.url(for: .checkRateLimit)?.absoluteString, "https://edge.example.com/auth/check-rate-limit"
        )
    }

    func testDeletionSendsTheUsersToken() async throws {
        let edge = EdgeFunctions(baseURL: base) { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
            XCTAssertEqual(request.timeoutInterval, 60)
            XCTAssertNil(request.httpBody)
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        try await edge.deleteAccount(accessToken: "abc")
    }

    func testErrorsTellOfflineFromServerTrouble() async {
        let offline = EdgeFunctions(baseURL: base) { _ in throw URLError(.notConnectedToInternet) }
        await assertDeletion(offline, throws: .offline)
        await assertDeletion(EdgeFunctions(baseURL: nil), throws: .notAvailable)
        XCTAssertNotEqual(AccountError.offline.errorDescription, AccountError.server.errorDescription)
    }

    private func assertDeletion(_ edge: EdgeFunctions, throws expected: AccountError) async {
        do {
            try await edge.deleteAccount(accessToken: "abc")
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? AccountError, expected)
        }
    }

    func testOnlyAnExplicitLimitBlocksSignIn() async {
        for (status, allowed) in [(200, true), (429, false), (500, true)] {
            let edge = EdgeFunctions(baseURL: base) { request in
                (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            let result = await edge.isSignInAllowed()
            XCTAssertEqual(result, allowed, "\(status)")
        }
        let unconfigured = await EdgeFunctions(baseURL: nil).isSignInAllowed()
        XCTAssertTrue(unconfigured)
    }

    func testPlaceholdersAreNotAddresses() {
        XCTAssertNil(AppSecrets.serviceURL(""))
        XCTAssertNil(AppSecrets.serviceURL("https://YOUR_PROJECT.supabase.co"))
        XCTAssertNil(AppSecrets.serviceURL("http://edge.example.com"))
        XCTAssertNotNil(AppSecrets.serviceURL("https://edge.example.com"))
    }
}
