import SwiftUI

// Mobbin references, for the layout only:
// - Eight Sleep login: a left-aligned heading, a filled field, the primary button pinned
//   at the bottom (https://mobbin.com/screens/08392777-eae0-4b47-86e4-c5f3eb8e3bf1).
// - foodpanda: an icon tile over the title
//   (https://mobbin.com/screens/6313b0b7-ad00-4c3c-941a-47dc37259444).

/// "Forgot password?" on the sign-in form, in a sheet: the email, then where the reset
/// link went.
struct ForgotPasswordView: View {
    @EnvironmentObject var firebase: FirebaseManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var email      = ""
    @State private var isLoading  = false
    @State private var errorMsg: String? = nil
    @State private var sent       = false

    var body: some View {
        OnboardingScrollingLayout {
            DSIconTile(systemName: sent ? "checkmark.circle.fill" : "lock.rotation",
                       tint: sent ? DSColor.success : nil)
                // A tile of its own once sent, so the lock fades into the check.
                .id(sent)

            if sent {
                OnboardingHeading(title: String(localized: "Check your inbox"), message: nil)
                AuthSentAddress(label: String(localized: "We sent a reset link to"), address: email)
                OnboardingFieldNote(String(localized: "Can't find it? Check your spam folder."))
            } else {
                OnboardingHeading(title: String(localized: "Reset Password"),
                                  message: String(localized: "Enter your email and we'll send you a link to reset your password."))
                VStack(alignment: .leading, spacing: DSSpacing.s) {
                    TextField("Email", text: $email)
                        .emailEntry()
                        .onboardingField()
                    if let errorMsg {
                        OnboardingFieldError(errorMsg)
                    }
                }
            }
        } footer: {
            if sent {
                Button("Back to Sign In") { dismiss() }
                    .buttonStyle(.dsPrimary)
            } else {
                OnboardingPrimaryButton(String(localized: "Send Reset Link"), isLoading: isLoading) {
                    Task { await sendReset() }
                }
                .disabled(email.isEmpty || isLoading)
                OnboardingTextButton(String(localized: "Cancel")) { dismiss() }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sendReset() async {
        let motion = reduceMotion ? DSMotion.fade : DSMotion.settle
        withAnimation(motion) { isLoading = true; errorMsg = nil }
        var failure: String?
        do {
            try await firebase.resetPassword(email: email)
        } catch {
            failure = friendlyAuthError(error)
        }
        withAnimation(motion) {
            sent = failure == nil
            errorMsg = failure
            isLoading = false
        }
    }
}
