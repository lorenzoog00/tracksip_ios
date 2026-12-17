import SwiftUI

// Mobbin references, for the layout only:
// - Eight Sleep login: a left-aligned heading, filled fields, the primary button pinned at
//   the bottom (https://mobbin.com/screens/08392777-eae0-4b47-86e4-c5f3eb8e3bf1).
// - DAZN: Apple and Google above an "or" divider
//   (https://mobbin.com/screens/0fcd7743-c5a0-4093-9e51-e05d96e872f3).
// - Matter: helper text under the field
//   (https://mobbin.com/screens/527bfb10-f273-44f1-a94b-f7d19a4a7fcc).

// MARK: - Auth View

struct AuthView: View {
    @EnvironmentObject var firebase: FirebaseManager
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    /// Which field the keyboard is on, so Return walks the form instead of
    /// dropping the keyboard on the user and leaving them to aim by hand.
    private enum Field { case name, email, password }
    @FocusState private var focused: Field?

    @State private var name             = ""
    @State private var email            = ""
    @State private var password         = ""
    @State private var isSignUp:        Bool
    @State private var isLoading        = false
    @State private var errorMsg: String? = nil
    @State private var showVerification   = false
    /// The verification screen opened right after sign-up sent its email, rather than
    /// for an older unverified account (Resend then waits a little first).
    @State private var verificationJustSent = false
    /// "Use a different email" on the verification screen: the email field takes the
    /// keyboard once the screen has gone.
    @State private var changingEmail = false
    @State private var showForgotPassword = false
    /// False when reached from the welcome's "Use email": Apple and Google were
    /// right there, so the form is only the form.
    private let showsProviders: Bool

    /// `startOnSignUp` comes from whichever button got the user here, so
    /// "Create Account" opens the create-account form. See `Route.auth`.
    init(startOnSignUp: Bool = false, showsProviders: Bool = true) {
        _isSignUp = State(initialValue: startOnSignUp)
        self.showsProviders = showsProviders
    }

    // MARK: - Form rules
    //
    // Kept static and free of view state so the tests can reach them; the
    // view owns only the storage. Same shape as `FirebaseManager.isUsableSession`.

    /// Keyboards, password managers and pasted text all like to leave a space
    /// on the end of an address. Firebase rejects that as a malformed email and
    /// the user sees no reason why, so normalise before it ever goes out.
    nonisolated static func normalizedEmail(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Firebase will not accept a password under six characters, so say that
    /// up front rather than leaving a dead grey button and no explanation.
    nonisolated static let minimumPasswordLength = 6

    nonisolated static func canSubmit(
        email: String, password: String, name: String,
        isSignUp: Bool, isLoading: Bool
    ) -> Bool {
        guard !isLoading, !normalizedEmail(email).isEmpty else { return false }
        if isSignUp {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return password.count >= minimumPasswordLength
        }
        // Signing in only has to match what is already stored; holding an
        // existing user to today's minimum would lock them out of their account.
        return !password.isEmpty
    }

    /// Shown under the password field while signing up, so the disabled button
    /// is never a mystery.
    nonisolated static func passwordHint(password: String, isSignUp: Bool) -> String? {
        guard isSignUp, !password.isEmpty, password.count < minimumPasswordLength else { return nil }
        return "Use at least \(minimumPasswordLength) characters."
    }

    var body: some View {
        OnboardingScrollingLayout {
            // Which form, said up front and one tap to change: the old link to
            // the other form sat under the fold, below the keyboard.
            DSSegmentedControl<Bool>(selection: $isSignUp, segments: [
                (value: true, title: "Create Account"),
                (value: false, title: "Sign In"),
            ])
            .accessibilityLabel("Account")

            OnboardingHeading(title: isSignUp ? "Create your account" : "Welcome back",
                              message: isSignUp ? "Save your nights and find your friends."
                                                : "Pick up where you left off.")

            if showsProviders {
                // MARK: Apple and Google
                SignInProviderButtons(isLoading: $isLoading, errorMessage: $errorMsg) {
                    appState.shouldShowAuth = false
                    dismiss()
                }
                orDivider
            }

            // MARK: Email / Password
            fields
        } footer: {
            // No "Not now" here any more: signed out, the welcome is the gate
            // and has its own, and this form is always pushed, with Back.
            Button { Task { await submit() } } label: {
                HStack(spacing: DSSpacing.xs) {
                    if isLoading { ProgressView().tint(DSColor.onPrimary) }
                    Text(isSignUp ? "Create Account" : "Sign In")
                }
            }
            .buttonStyle(.dsPrimary)
            .disabled(!canSubmit)
        }
        .animation(.easeInOut(duration: 0.2), value: isSignUp)
        .navigationTitle(isSignUp ? "Create Account" : "Sign In")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: isSignUp) { _, _ in errorMsg = nil }
        .sheet(isPresented: $showForgotPassword) {
            ForgotPasswordView()
                .environmentObject(firebase)
        }
        .fullScreenCover(isPresented: $showVerification, onDismiss: {
            guard changingEmail else { return }
            changingEmail = false
            focused = .email
        }) {
            // The account was created under the normalized address, so the
            // verification screen has to sign in with that one, not what is
            // still sitting in the field.
            EmailVerificationView(
                email: Self.normalizedEmail(email),
                password: password,
                justSent: verificationJustSent,
                onVerified: {
                    Task {
                        appState.shouldShowAuth = false
                        showVerification = false
                        dismiss()
                    }
                },
                onChangeEmail: {
                    changingEmail = true
                    showVerification = false
                }
            )
            .environmentObject(firebase)
        }
    }

    // MARK: - Pieces

    /// Between Apple and Google and the email form.
    private var orDivider: some View {
        HStack(spacing: DSSpacing.s) {
            DSSeparator()
            Text("or")
                .dsText(.footnote)
                .foregroundStyle(DSColor.textTertiary)
            DSSeparator()
        }
    }

    /// The fields, then what is said under them: the password hint while signing up, what
    /// went wrong, and "Forgot password?" while signing in.
    private var fields: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            if isSignUp {
                TextField("Name", text: $name)
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .focused($focused, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focused = .email }
                    .onboardingField()
            }
            TextField("Email", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused, equals: .email)
                .submitLabel(.next)
                .onSubmit { focused = .password }
                .onboardingField()
            SecureField("Password", text: $password)
                .textContentType(isSignUp ? .newPassword : .password)
                .focused($focused, equals: .password)
                .submitLabel(.go)
                .onSubmit { if canSubmit { Task { await submit() } } }
                .onboardingField()

            if let hint = Self.passwordHint(password: password, isSignUp: isSignUp) {
                Text(hint)
                    .dsText(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let err = errorMsg {
                OnboardingFieldError(err)
            }

            if !isSignUp {
                OnboardingTextButton("Forgot password?") {
                    showForgotPassword = true
                }
            }
        }
    }

    private var canSubmit: Bool {
        Self.canSubmit(email: email, password: password, name: name,
                       isSignUp: isSignUp, isLoading: isLoading)
    }

    private func submit() async {
        focused = nil
        isLoading = true; errorMsg = nil
        let address = Self.normalizedEmail(email)
        do {
            if isSignUp {
                try await firebase.signUp(
                    email: address, password: password,
                    displayName: name.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                verificationJustSent = true
                showVerification = true
            } else {
                try await firebase.signIn(email: address, password: password)
                appState.shouldShowAuth = false
                dismiss()
            }
        } catch {
            let msg = friendlyAuthError(error)
            if msg.contains("verify your email") {
                verificationJustSent = false
                showVerification = true
            } else {
                errorMsg = msg
            }
        }
        isLoading = false
    }
}
