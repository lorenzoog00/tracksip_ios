import AuthenticationServices
import Combine
import FirebaseAuth
import Foundation
import GoogleSignIn

/// The signed-in account: who it is, the ways in and out (email, Apple, Google), the
/// SMS-verified phone number, and deleting it. `SessionStore` is the one that signs in and
/// out through it; Friends reads the phone number.
@MainActor
protocol AuthService: AnyObject {
    /// The SMS-verified number of the account (E.164), nil without one.
    var phoneNumber: String? { get }
    /// Re-reads the account, so a number added, changed or removed on another phone shows
    /// here. A failure keeps the number already known.
    func refreshPhoneNumber() async
    /// Calls `handler` after each time the number is added, changed or removed, with
    /// `phoneNumber` already holding the new one. One listener: a second call replaces it.
    func onPhoneNumberChange(_ handler: @escaping () -> Void)

    /// The uid of the account Firebase holds, verified or not; nil signed out.
    var currentUserId: String? { get }
    /// Calls `handler` with whether a usable account is signed in: once for where the
    /// session stands now, then after every change. One listener.
    func onSignedInChange(_ handler: @escaping (Bool) -> Void)
    /// Calls `handler` when the person signs out or deletes the account. Never for the
    /// sign-outs the email check makes behind the scenes while an account waits for its
    /// link: those must not wipe the phone. One listener.
    func onSignOut(_ handler: @escaping () -> Void)

    func signIn(email: String, password: String) async throws
    /// Creates the account and sends the link; it stays signed out until the link is opened.
    func signUp(email: String, password: String, displayName: String) async throws -> Bool
    func resetPassword(email: String) async throws
    /// Readies Apple's request (its nonce) as the button asks for it.
    func configureAppleRequest(_ request: ASAuthorizationAppleIDRequest)
    /// Signs in with what Apple's sheet answered. False: the person backed out.
    func signInWithApple(_ result: Result<ASAuthorization, Error>) async throws -> Bool
    /// Shows Google's sheet and signs in with its answer. False: the person backed out.
    func signInWithGoogle() async throws -> Bool
    /// Texts a code; returns the verification id `confirmPhoneCode` needs.
    func sendPhoneCode(to e164: String) async throws -> String
    func confirmPhoneCode(_ code: String, verificationID: String) async throws
    func removePhoneNumber() async throws
    func deleteAccount(password: String?) async -> FirebaseManager.AccountDeletionResult
    func signOut() async
}

/// `AuthService` over `FirebaseManager`, Apple's coordinator and Google's SDK.
final class FirebaseAuthService: AuthService {
    private var phoneSubscription: AnyCancellable?
    private var sessionSubscription: AnyCancellable?
    private var signOutSubscription: AnyCancellable?

    private var firebase: FirebaseManager { FirebaseManager.shared }

    var phoneNumber: String? { firebase.phoneNumber }

    func refreshPhoneNumber() async {
        await firebase.refreshPhoneNumber()
    }

    func onPhoneNumberChange(_ handler: @escaping () -> Void) {
        phoneSubscription = firebase.$phoneNumber
            // Today's value comes first and is not a change. Set again to the same number
            // (every sign-in does) is not one either.
            .removeDuplicates()
            .dropFirst()
            // A published value arrives before the property holds it: wait for that.
            .receive(on: RunLoop.main)
            .sink { _ in handler() }
    }

    var currentUserId: String? { firebase.currentUserId() }

    func onSignedInChange(_ handler: @escaping (Bool) -> Void) {
        // Today's value too, on the next turn of the main loop, as AppState heard it.
        sessionSubscription = firebase.$isSignedIn
            .receive(on: RunLoop.main)
            .sink { handler($0) }
    }

    func onSignOut(_ handler: @escaping () -> Void) {
        signOutSubscription = firebase.userDidSignOut
            .receive(on: RunLoop.main)
            .sink { _ in handler() }
    }

    func signIn(email: String, password: String) async throws {
        try await firebase.signIn(email: email, password: password)
    }

    func signUp(email: String, password: String, displayName: String) async throws -> Bool {
        try await firebase.signUp(email: email, password: password, displayName: displayName)
    }

    func resetPassword(email: String) async throws {
        try await firebase.resetPassword(email: email)
    }

    func configureAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        AppleSignInCoordinator.shared.configure(request: request)
    }

    func signInWithApple(_ result: Result<ASAuthorization, Error>) async throws -> Bool {
        do {
            let credential = try AppleSignInCoordinator.shared.handle(result: result)
            try await firebase.signInWithCredential(credential)
            return true
        } catch let error as NSError
            where error.domain == ASAuthorizationError.errorDomain
               && error.code == ASAuthorizationError.canceled.rawValue {
            // Backing out of Apple's sheet is a choice, never an error.
            return false
        }
    }

    func signInWithGoogle() async throws -> Bool {
        let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
        let plistDict = plistPath.flatMap { NSDictionary(contentsOfFile: $0) }
        guard let clientID = plistDict?["CLIENT_ID"] as? String else {
            throw Self.failure("CLIENT_ID not found in GoogleService-Info.plist — make sure the plist is added to the app target.")
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        do {
            // Same anchor the delete-account re-auth uses: the top-most controller, once
            // anything mid-dismissal has gone. The root alone is wrong whenever the button
            // is itself inside a sheet.
            let anchor = try await FirebaseManager.presentationAnchor()
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: anchor)
            guard let idToken = result.user.idToken?.tokenString else {
                throw Self.failure("Google did not return an ID token. Please try again.")
            }
            let credential = GoogleAuthProvider.credential(
                withIDToken: idToken,
                accessToken: result.user.accessToken.tokenString
            )
            try await firebase.signInWithCredential(credential)
            return true
        } catch let error as NSError
            where error.domain == googleSignInErrorDomain && error.code == -5 {
            // Backing out of the Google sheet is a choice, not a failure.
            return false
        }
    }

    func sendPhoneCode(to e164: String) async throws -> String {
        try await firebase.sendPhoneCode(to: e164)
    }

    func confirmPhoneCode(_ code: String, verificationID: String) async throws {
        try await firebase.confirmPhoneCode(code, verificationID: verificationID)
    }

    func removePhoneNumber() async throws {
        try await firebase.removePhoneNumber()
    }

    func deleteAccount(password: String?) async -> FirebaseManager.AccountDeletionResult {
        await firebase.deleteAccount(password: password)
    }

    func signOut() async {
        await firebase.signOut()
    }

    /// An error whose message `friendlyAuthError` shows as it is (domain "FirebaseManager").
    private static func failure(_ message: String) -> NSError {
        NSError(domain: "FirebaseManager", code: 0, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
