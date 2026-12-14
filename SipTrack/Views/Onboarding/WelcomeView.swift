import SwiftUI
import AuthenticationServices
import GoogleSignIn
import FirebaseAuth

/// The first screen while signed out, at every cold start and after a sign-out
/// (`RootScreen.welcome`): Continue with Apple, Continue with Google, Use email, and a
/// small "Not now" that leaves the tabs' signed-out screens. Signing in moves RootView
/// on by itself, to the guided sign-up or straight to the app.
struct WelcomeView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showsEmail = false
    /// The three lines under the name fade in once, as the launch logo steps aside.
    @State private var featuresShown = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    hero
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            // The ways in stay at the bottom, in reach of a thumb, whatever the text size.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actions
            }
            .background(AppColors.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showsEmail) {
                AuthView(startOnSignUp: true, showsProviders: false)
            }
        }
        .tint(AppColors.accent)
        .onAppear {
            guard !featuresShown else { return }
            if reduceMotion {
                featuresShown = true
            } else {
                withAnimation(.easeOut(duration: 0.5).delay(0.3)) { featuresShown = true }
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 28) {
            VStack(spacing: 14) {
                Image("LaunchLogo")
                    .accessibilityHidden(true)
                Text("Tracksip")
                    .font(.largeTitle.bold())
                    .foregroundStyle(AppColors.text)
                Text("Track your nights, pace yourself and share the good moments with friends.")
                    .font(.body)
                    .foregroundStyle(AppColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                feature("chart.line.uptrend.xyaxis", "See your estimated BAC as the night goes on")
                feature("drop.fill", "Get water and pace reminders before it's too much")
                feature("person.2.fill", "Post photos from your nights for your friends")
            }
            .opacity(featuresShown ? 1 : 0)
            .offset(y: featuresShown ? 0 : 10)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppColors.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .foregroundStyle(AppColors.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(AppColors.danger)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SignInProviderButtons(isLoading: $isLoading, errorMessage: $errorMessage) {
                appState.shouldShowAuth = false
            }

            Button {
                errorMessage = nil
                showsEmail = true
            } label: {
                Label("Use email", systemImage: "envelope.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(AppColors.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(isLoading)

            Button {
                appState.shouldShowAuth = false
            } label: {
                Text("Not now")
                    .font(.body)
                    .foregroundStyle(AppColors.textSecondary)
                    .frame(minWidth: 88, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLoading)

            Text(legal)
                .font(.footnote)
                .foregroundStyle(AppColors.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(AppColors.background)
    }

    /// "By continuing, you agree to the Terms of Use and Privacy Policy.", both linked.
    private var legal: AttributedString {
        var terms = AttributedString("Terms of Use")
        terms.link = SettingsLinks.termsOfUse
        var privacy = AttributedString("Privacy Policy")
        privacy.link = SettingsLinks.privacyPolicy
        var text = AttributedString("By continuing, you agree to the ")
        text.append(terms)
        text.append(AttributedString(" and "))
        text.append(privacy)
        text.append(AttributedString("."))
        return text
    }
}

/// "Continue with Apple" and "Continue with Google", on the welcome and on the sign-in
/// form. Backing out of either sheet is a choice, never an error.
struct SignInProviderButtons: View {
    @EnvironmentObject private var firebase: FirebaseManager
    @Binding var isLoading: Bool
    @Binding var errorMessage: String?
    /// Firebase has the account. RootView moves on by itself; a pushed form pops here.
    var onSignedIn: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            SignInWithAppleButton(.continue) { request in
                AppleSignInCoordinator.shared.configure(request: request)
            } onCompletion: { result in
                Task { await finishApple(result) }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: 50)
            .cornerRadius(14)
            .disabled(isLoading)

            Button {
                Task { await signInWithGoogle() }
            } label: {
                HStack(spacing: 10) {
                    GoogleGLogo()
                        .frame(width: 20, height: 20)
                    Text("Continue with Google")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color(red: 0.26, green: 0.26, blue: 0.26))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Color.white)
                .cornerRadius(14)
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
        }
    }

    private func finishApple(_ result: Result<ASAuthorization, Error>) async {
        isLoading = true
        errorMessage = nil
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
        isLoading = false
    }

    private func signInWithGoogle() async {
        isLoading = true
        errorMessage = nil
        do {
            let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
            let plistDict = plistPath.flatMap { NSDictionary(contentsOfFile: $0) }
            guard let clientID = plistDict?["CLIENT_ID"] as? String else {
                errorMessage = "CLIENT_ID not found in GoogleService-Info.plist — make sure the plist is added to the app target."
                isLoading = false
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
                isLoading = false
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
        isLoading = false
    }
}
