import AuthenticationServices
import Foundation
@testable import siptrack

/// The account, without Firebase: it records what it was asked and answers what the test
/// set. `signIn(uid:)`, `signOutByHand()` and `deleteAccount` play what Firebase would tell
/// the app, at once instead of on the next turn of the main loop.
@MainActor
final class FakeAuthService: AuthService {
    private(set) var phoneNumber: String?
    private(set) var refreshes = 0
    /// Runs inside each refresh: a test changes the number here to play one changed on
    /// another phone.
    var onRefresh: (() -> Void)?
    private var handler: (() -> Void)?

    private(set) var currentUserId: String?
    private var signedInHandler: ((Bool) -> Void)?
    private var signOutHandler: (() -> Void)?

    /// What each call was, in order: "signIn:a@b.c", "google", "signOut", "delete"...
    private(set) var calls: [String] = []
    /// Thrown by the next sign-in of any kind.
    var signInError: Error?
    /// False: the person backed out of the Apple or Google sheet.
    var providerCompletes = true
    /// What `deleteAccount` answers. `.deleted` also signs out, as the real one does.
    var deletionResult: FirebaseManager.AccountDeletionResult = .deleted

    init(phoneNumber: String? = nil, uid: String? = nil) {
        self.phoneNumber = phoneNumber
        self.currentUserId = uid
    }

    func refreshPhoneNumber() async {
        refreshes += 1
        onRefresh?()
    }

    func onPhoneNumberChange(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    /// Changes the number and tells the listener, as a real change does.
    func setPhoneNumber(_ number: String?) {
        guard number != phoneNumber else { return }
        phoneNumber = number
        handler?()
    }

    // MARK: Session

    func onSignedInChange(_ handler: @escaping (Bool) -> Void) {
        signedInHandler = handler
        // Firebase says where the session stands as soon as it is asked.
        handler(currentUserId != nil)
    }

    func onSignOut(_ handler: @escaping () -> Void) {
        signOutHandler = handler
    }

    /// An account is signed in (a sign-in, or one Firebase restored).
    func signIn(uid: String) {
        currentUserId = uid
        signedInHandler?(true)
    }

    /// The account went away without the person signing out: what the email check does
    /// behind the scenes between creating an account and its link being opened.
    func dropSessionQuietly() {
        currentUserId = nil
        signedInHandler?(false)
    }

    /// The person signed out: the session goes, then the sign-out is announced.
    func signOutByHand() {
        currentUserId = nil
        signedInHandler?(false)
        signOutHandler?()
    }

    // MARK: Signing in and out

    func signIn(email: String, password: String) async throws {
        calls.append("signIn:\(email)")
        if let signInError { throw signInError }
        signIn(uid: "uid-\(email)")
    }

    func signUp(email: String, password: String, displayName: String) async throws -> Bool {
        calls.append("signUp:\(email)")
        if let signInError { throw signInError }
        return true
    }

    func resetPassword(email: String) async throws {
        calls.append("reset:\(email)")
    }

    func configureAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        calls.append("appleRequest")
    }

    func signInWithApple(_ result: Result<ASAuthorization, Error>) async throws -> Bool {
        calls.append("apple")
        if let signInError { throw signInError }
        guard providerCompletes else { return false }
        signIn(uid: "uid-apple")
        return true
    }

    func signInWithGoogle() async throws -> Bool {
        calls.append("google")
        if let signInError { throw signInError }
        guard providerCompletes else { return false }
        signIn(uid: "uid-google")
        return true
    }

    func sendPhoneCode(to e164: String) async throws -> String {
        calls.append("sendCode")
        return "verification-id"
    }

    func confirmPhoneCode(_ code: String, verificationID: String) async throws {
        calls.append("confirmCode")
    }

    func removePhoneNumber() async throws {
        calls.append("removePhone")
        setPhoneNumber(nil)
    }

    func deleteAccount(password: String?) async -> FirebaseManager.AccountDeletionResult {
        calls.append("delete")
        if case .deleted = deletionResult { signOutByHand() }
        return deletionResult
    }

    func signOut() async {
        calls.append("signOut")
        signOutByHand()
    }
}
