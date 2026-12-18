import SwiftUI
import AuthenticationServices
import GoogleSignIn
import FirebaseAuth

/// "Continue with Apple" and "Continue with Google", on the welcome and on the sign-in
/// form. Backing out of either sheet is a choice, never an error. Kept out of
/// `Features/`: it reaches the Apple and Google sign-in singletons, until `AuthService`
/// takes them over.
struct SignInProviderButtons: View {
    @EnvironmentObject private var firebase: FirebaseManager
    @Binding var isLoading: Bool
    @Binding var errorMessage: String?
    /// Firebase has the account. RootView moves on by itself; a pushed form pops here.
    var onSignedIn: () -> Void = {}

    /// One height for both buttons. Apple's own button keeps its title on one line and
    /// sizes it from the button's height, so Google's label follows the same rule: it
    /// grows with large text up to half again the usual height, then shrinks to fit on
    /// one line instead of wrapping. Never below the usual height, at small text too.
    @ScaledMetric(relativeTo: .headline) private var scaledHeight = DSSize.button
    private var height: CGFloat { max(DSSize.button, min(scaledHeight, DSSize.button * 1.5)) }

    var body: some View {
        VStack(spacing: DSSpacing.xs) {
            // Apple's own button, white: the screen's primary one.
            SignInWithAppleButton(.continue) { request in
                AppleSignInCoordinator.shared.configure(request: request)
            } onCompletion: { result in
                Task { await finishApple(result) }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .disabled(isLoading)

            Button {
                Task { await signInWithGoogle() }
            } label: {
                HStack(spacing: DSSpacing.xs) {
                    // Google's own G, as its branding rules ask: a vector in the asset catalog.
                    Image("GoogleG")
                        .resizable()
                        .scaledToFit()
                        .frame(width: DSSize.buttonMark, height: DSSize.buttonMark)
                        .accessibilityHidden(true)
                    Text("Continue with Google")
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                // Takes the height offered below, so the background is exactly `height`.
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(.dsSecondary)
            .frame(height: height)
            .disabled(isLoading)
        }
    }

    private func finishApple(_ result: Result<ASAuthorization, Error>) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let credential = try AppleSignInCoordinator.shared.handle(result: result)
            try await firebase.signInWithCredential(credential)
            onSignedIn()
        } catch {
            let nsError = error as NSError
            if nsError.domain != ASAuthorizationError.errorDomain
                || nsError.code != ASAuthorizationError.canceled.rawValue {
                errorMessage = friendlyAuthError(error)
            }
        }
    }

    private func signInWithGoogle() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
            let plistDict = plistPath.flatMap { NSDictionary(contentsOfFile: $0) }
            guard let clientID = plistDict?["CLIENT_ID"] as? String else {
                errorMessage = "CLIENT_ID not found in GoogleService-Info.plist — make sure the plist is added to the app target."
                return
            }
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            // Same anchor the delete-account re-auth uses: the top-most controller, once
            // anything mid-dismissal has gone. The root alone is wrong whenever this view
            // is itself inside a sheet.
            let anchor = try await FirebaseManager.presentationAnchor()
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: anchor)
            guard let idToken = result.user.idToken?.tokenString else {
                errorMessage = "Google did not return an ID token. Please try again."
                return
            }
            let credential = GoogleAuthProvider.credential(
                withIDToken: idToken,
                accessToken: result.user.accessToken.tokenString
            )
            try await firebase.signInWithCredential(credential)
            onSignedIn()
        } catch let error as NSError
            where error.domain == googleSignInErrorDomain && error.code == -5 {
            // Backing out of the Google sheet is a choice, not a failure.
        } catch {
            errorMessage = friendlyAuthError(error)
        }
    }
}
