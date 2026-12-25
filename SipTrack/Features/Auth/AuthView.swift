import SwiftUI

// Mobbin references, for the layout only:
// - Eight Sleep login: a left-aligned heading, filled fields, the primary button pinned at
//   the bottom (https://mobbin.com/screens/08392777-eae0-4b47-86e4-c5f3eb8e3bf1).
// - DAZN: Apple and Google above an "or" divider
//   (https://mobbin.com/screens/0fcd7743-c5a0-4093-9e51-e05d96e872f3).
// - Matter: helper text under the field
//   (https://mobbin.com/screens/527bfb10-f273-44f1-a94b-f7d19a4a7fcc).

struct AuthView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    var body: some View {
        OnboardingScrollingLayout {
            // Which form, said up front and one tap to change: the old link to
            // the other form sat under the fold, below the keyboard.
            DSSegmentedControl<Bool>(selection: $isSignUp, segments: [
                (value: true, title: String(localized: "Create Account")),
                (value: false, title: String(localized: "Sign In")),
            ])
            .accessibilityLabel("Account")

            OnboardingHeading(title: isSignUp ? String(localized: "Create your account") : String(localized: "Welcome back"),
                              message: isSignUp ? String(localized: "Save your nights and find your friends.")
                                                : String(localized: "Pick up where you left off."))

            if showsProviders {
                // MARK: Apple and Google
                SignInProviderButtons(isLoading: $isLoading, errorMessage: $errorMsg) {
                    session.shouldShowAuth = false
                    dismiss()
                }
                orDivider
            }

            // MARK: Email / Password
            fields
        } footer: {
            // No "Not now" here any more: signed out, the welcome is the gate
            // and has its own, and this form is always pushed, with Back.
            OnboardingPrimaryButton(isSignUp ? String(localized: "Create Account") : String(localized: "Sign In"), isLoading: isLoading) {
                Task { await submit() }
            }
            .disabled(!canSubmit)
        }
        .animation(motion, value: isSignUp)
        // No title in the bar: the segmented control and the heading under it already
        // say which form this is.
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: isSignUp) { _, _ in errorMsg = nil }
        .sheet(isPresented: $showForgotPassword) {
            ForgotPasswordView()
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
                        session.shouldShowAuth = false
                        showVerification = false
                        close()
                    }
                },
                onChangeEmail: {
                    changingEmail = true
                    showVerification = false
                }
            )
        }
    }

    /// How the form makes room for a field or a line, and closes up after it.
    private var motion: Animation { reduceMotion ? DSMotion.fade : DSMotion.settle }
    private var hint: String? { Self.passwordHint(password: password, isSignUp: isSignUp) }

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
                .emailEntry()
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

            if let hint {
                OnboardingFieldNote(hint)
            }
            if let errorMsg {
                OnboardingFieldError(errorMsg)
            }
            if !isSignUp {
                OnboardingTextButton(String(localized: "Forgot password?")) {
                    showForgotPassword = true
                }
            }
        }
        .animation(motion, value: [hint, errorMsg])
    }

    private var canSubmit: Bool {
        Self.canSubmit(email: email, password: password, name: name,
                       isSignUp: isSignUp, isLoading: isLoading)
    }

    /// Signed in. From the welcome the next screen fades in over the form, which stays put.
    private func close() { if showsProviders { dismiss() } }

    private func submit() async {
        focused = nil
        isLoading = true; errorMsg = nil
        let address = Self.normalizedEmail(email)
        do {
            if isSignUp {
                try await session.signUp(
                    email: address, password: password,
                    displayName: name.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                verificationJustSent = true
                showVerification = true
            } else {
                try await session.signIn(email: address, password: password)
                session.shouldShowAuth = false
                close()
            }
        } catch {
            if (error as NSError).domain == "FirebaseManager", (error as NSError).code == 17095 {
                verificationJustSent = false
                showVerification = true
            } else {
                errorMsg = friendlyAuthError(error)
            }
        }
        isLoading = false
    }
}
