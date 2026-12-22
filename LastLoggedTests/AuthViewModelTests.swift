import XCTest
@testable import LastLogged

/// Validation rules only — nothing here touches Supabase.
@MainActor
final class AuthViewModelTests: XCTestCase {

    private var viewModel: AuthViewModel!

    override func setUp() async throws {
        viewModel = AuthViewModel()
    }

    override func tearDown() async throws {
        viewModel = nil
    }

    // MARK: - Email

    func testValidEmailAddressesAreAccepted() {
        for address in [
            "user@example.com",
            "first.last@example.co.uk",
            "user+tag@example.com",
            "user_name@sub.example.io",
            "u@e.io",
        ] {
            viewModel.email = address
            XCTAssertTrue(viewModel.isEmailValid, "\(address) should be valid")
        }
    }

    func testInvalidEmailAddressesAreRejected() {
        for address in [
            "not-an-email",
            "@example.com",
            "user@",
            "user@example",
            "user @example.com",
            "user@exam ple.com",
        ] {
            viewModel.email = address
            XCTAssertFalse(viewModel.isEmailValid, "\(address) should be invalid")
        }
    }

    func testSurroundingWhitespaceIsToleratedOnEmail() {
        viewModel.email = "  user@example.com  "
        XCTAssertTrue(viewModel.isEmailValid)
    }

    func testEmptyEmailIsInvalidButShowsNoErrorYet() {
        viewModel.email = ""
        XCTAssertFalse(viewModel.isEmailValid)
        // No nagging before the user has typed anything.
        XCTAssertNil(viewModel.emailValidationMessage)
    }

    func testInvalidEmailProducesAMessage() {
        viewModel.email = "nope"
        XCTAssertNotNil(viewModel.emailValidationMessage)
    }

    func testValidEmailProducesNoMessage() {
        viewModel.email = "user@example.com"
        XCTAssertNil(viewModel.emailValidationMessage)
    }

    // MARK: - Password complexity

    func testPasswordMeetingEveryRuleIsValid() {
        viewModel.password = "Passw0rdd"
        XCTAssertTrue(viewModel.isPasswordValid)
    }

    func testPasswordShorterThanEightCharactersIsInvalid() {
        viewModel.password = "Pass0rd"
        XCTAssertFalse(viewModel.isPasswordValid)
    }

    func testPasswordWithoutAnUppercaseLetterIsInvalid() {
        viewModel.password = "passw0rdd"
        XCTAssertFalse(viewModel.isPasswordValid)
    }

    func testPasswordWithoutALowercaseLetterIsInvalid() {
        viewModel.password = "PASSW0RDD"
        XCTAssertFalse(viewModel.isPasswordValid)
    }

    func testPasswordWithoutADigitIsInvalid() {
        viewModel.password = "Passwordd"
        XCTAssertFalse(viewModel.isPasswordValid)
    }

    func testValidationMessagesNameEveryUnmetRule() {
        viewModel.isSignUp = true
        viewModel.password = "abc"

        let messages = viewModel.passwordValidationMessages

        XCTAssertEqual(messages.count, 3)
        XCTAssertTrue(messages.contains("At least 8 characters"))
        XCTAssertTrue(messages.contains("One uppercase letter"))
        XCTAssertTrue(messages.contains("One number"))
        XCTAssertFalse(messages.contains("One lowercase letter"))
    }

    func testValidationMessagesAreEmptyOnceThePasswordIsValid() {
        viewModel.isSignUp = true
        viewModel.password = "Passw0rdd"
        XCTAssertTrue(viewModel.passwordValidationMessages.isEmpty)
    }

    func testValidationMessagesAreSuppressedWhenSigningIn() {
        // Sign-in must not lecture an existing user about their old password.
        viewModel.isSignUp = false
        viewModel.password = "abc"
        XCTAssertTrue(viewModel.passwordValidationMessages.isEmpty)
    }

    // MARK: - Form validity

    func testSignUpRequiresAgreeingToTerms() {
        viewModel.isSignUp = true
        viewModel.email = "user@example.com"
        viewModel.password = "Passw0rdd"

        viewModel.hasAgreedToTerms = false
        XCTAssertFalse(viewModel.isFormValid)

        viewModel.hasAgreedToTerms = true
        XCTAssertTrue(viewModel.isFormValid)
    }

    func testSignInDoesNotRequireTheTermsCheckbox() {
        viewModel.isSignUp = false
        viewModel.email = "user@example.com"
        viewModel.password = "Passw0rdd"
        viewModel.hasAgreedToTerms = false

        XCTAssertTrue(viewModel.isFormValid)
    }

    func testFormIsInvalidWhenEitherFieldFails() {
        viewModel.isSignUp = false
        viewModel.email = "bad"
        viewModel.password = "Passw0rdd"
        XCTAssertFalse(viewModel.isFormValid)

        viewModel.email = "user@example.com"
        viewModel.password = "short"
        XCTAssertFalse(viewModel.isFormValid)
    }

    func testAnOldPasswordThatBreaksTodaysRulesCanStillSignIn() {
        viewModel.email = "user@example.com"
        viewModel.password = "correct horse"
        XCTAssertTrue(viewModel.isFormValid)
        viewModel.isSignUp = true
        viewModel.hasAgreedToTerms = true
        XCTAssertFalse(viewModel.isFormValid)
    }

    // MARK: - Rate limiting

    func testOnlyWrongGuessesLeadToAWait() async throws {
        let phone = try Phone(FakeDatabase())
        let viewModel = AuthViewModel(account: phone.service)
        viewModel.email = "user@example.com"
        viewModel.password = "Passw0rdd"
        func submit() async {
            viewModel.submitEmailForm()
            await wait { !viewModel.isLoading }
        }

        phone.gateway.signInFailure = URLError(.notConnectedToInternet)
        for _ in 0..<6 { await submit() }
        XCTAssertFalse(viewModel.isLockedOut)
        XCTAssertNotNil(viewModel.errorMessage)

        phone.gateway.signInFailure = ServerError(errorDescription: "Invalid login credentials")
        for _ in 0..<4 { await submit() }
        XCTAssertFalse(viewModel.isLockedOut)
        await submit()
        XCTAssertEqual(viewModel.cooldownSecondsRemaining, 30)
        // The number on screen counts down by itself.
        for _ in 0..<60 where viewModel.cooldownSecondsRemaining == 30 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertLessThan(viewModel.cooldownSecondsRemaining, 30)
        XCTAssertTrue(viewModel.isLockedOut)
    }

    func testNoCooldownIsActiveInitially() {
        XCTAssertEqual(viewModel.cooldownSecondsRemaining, 0)
        XCTAssertFalse(viewModel.isLockedOut)
    }

    // MARK: - Apple's name

    func testAnEmptyAppleNameIsNoName() {
        XCTAssertNil(AuthViewModel.displayName(from: nil))
        XCTAssertNil(AuthViewModel.displayName(from: PersonNameComponents()))
        var name = PersonNameComponents()
        name.givenName = "Ada"
        name.familyName = "Lovelace"
        XCTAssertEqual(AuthViewModel.displayName(from: name), "Ada Lovelace")
    }

    // MARK: - Email links

    private struct ServerError: LocalizedError {
        let errorDescription: String?
    }

    private func wait(until isDone: @MainActor () -> Bool) async {
        for _ in 0..<400 where !isDone() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isDone())
    }

    func testSigningInBeforeConfirmingOffersANewLink() async throws {
        let phone = try Phone(FakeDatabase())
        let viewModel = AuthViewModel(account: phone.service)
        phone.gateway.signInFailure = ServerError(errorDescription: "Email not confirmed")
        viewModel.email = "user@example.com"
        viewModel.password = "Passw0rdd"
        viewModel.submitEmailForm()
        await wait { !viewModel.isLoading }
        XCTAssertTrue(viewModel.showingEmailConfirmation)
        XCTAssertFalse(viewModel.confirmationWasSent)
        XCTAssertNil(viewModel.errorMessage)

        viewModel.resendConfirmationEmail()
        await wait { !viewModel.isLoading }
        XCTAssertTrue(phone.gateway.calls.contains("resend user@example.com"))
        XCTAssertTrue(viewModel.confirmationWasSent)
        XCTAssertGreaterThan(viewModel.resendCooldownSeconds, 0)

        viewModel.dismissEmailConfirmation()
        XCTAssertEqual(viewModel.email, "user@example.com")
        XCTAssertFalse(viewModel.isSignUp)
    }

    func testAPasswordResetCanBeSentAgainAfterAWait() async throws {
        let phone = try Phone(FakeDatabase())
        let viewModel = AuthViewModel(account: phone.service)
        viewModel.email = " user@example.com "
        phone.gateway.emailFailure = ServerError(errorDescription: "nope")
        viewModel.resetPassword()
        await wait { !viewModel.isLoading }
        XCTAssertFalse(viewModel.resetPasswordSent)
        XCTAssertNotNil(viewModel.errorMessage)

        phone.gateway.emailFailure = nil
        viewModel.resetPassword()
        await wait { !viewModel.isLoading }
        XCTAssertTrue(viewModel.resetPasswordSent)
        XCTAssertNil(viewModel.errorMessage)

        viewModel.resetPassword()
        XCTAssertFalse(viewModel.isLoading)
        XCTAssertEqual(phone.gateway.calls.filter { $0.hasPrefix("reset") }, ["reset user@example.com"])
    }
}
