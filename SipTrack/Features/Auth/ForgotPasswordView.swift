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

    @State private var email      = ""
    @State private var isLoading  = false
    @State private var errorMsg: String? = nil
    @State private var sent       = false

    var body: some View {
        OnboardingScrollingLayout {
            DSIconTile(systemName: sent ? "checkmark.circle.fill" : "lock.rotation",
                       tint: sent ? DSColor.success : nil)

            if sent {
                OnboardingHeading(title: "Check your inbox", message: nil)
                AuthSentAddress(label: "We sent a reset link to", address: email)
                Text("Can't find it? Check your spam folder.")
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                OnboardingHeading(title: "Reset Password",
                                  message: "Enter your email and we'll send you a link to reset your password.")
                VStack(alignment: .leading, spacing: DSSpacing.s) {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                        .onboardingField()

                    if let err = errorMsg {
                        OnboardingFieldError(err)
                    }
                }
            }
        } footer: {
            if sent {
                Button("Back to Sign In") {
                    dismiss()
                }
                .buttonStyle(.dsPrimary)
            } else {
                Button {
                    Task { await sendReset() }
                } label: {
                    HStack(spacing: DSSpacing.xs) {
                        if isLoading { ProgressView().tint(DSColor.onPrimary) }
                        Text("Send Reset Link")
                    }
                }
                .buttonStyle(.dsPrimary)
                .disabled(email.isEmpty || isLoading)

                OnboardingTextButton("Cancel") {
                    dismiss()
                }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sendReset() async {
        isLoading = true; errorMsg = nil
        do {
            try await firebase.resetPassword(email: email)
            sent = true
        } catch {
            errorMsg = friendlyAuthError(error)
        }
        isLoading = false
    }
}
