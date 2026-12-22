import AuthenticationServices
import SwiftUI

/// "Continue with Apple" and "Continue with Google", on the welcome and on the sign-in
/// form. Backing out of either sheet is a choice, never an error.
struct SignInProviderButtons: View {
    @Environment(SessionStore.self) private var session
    @Binding var isLoading: Bool
    @Binding var errorMessage: String?
    /// The account is in. RootView moves on by itself; a pushed form pops here.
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
                session.configureApple(request)
            } onCompletion: { result in
                Task { await signIn { try await session.signInWithApple(result) } }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .disabled(isLoading)

            Button {
                Task { await signIn { try await session.signInWithGoogle() } }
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

    /// `provider` answers false when the person backed out of its sheet.
    private func signIn(_ provider: () async throws -> Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            if try await provider() { onSignedIn() }
        } catch {
            errorMessage = friendlyAuthError(error)
        }
    }
}
