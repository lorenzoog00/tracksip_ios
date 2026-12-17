import SwiftUI
import UIKit
import GoogleSignIn
import FirebaseAuth
import AuthenticationServices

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
        ZStack {
            AppColors.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 24) {
                    // Which form, said up front and one tap to change: the old link to
                    // the other form sat under the fold, below the keyboard.
                    Picker("Account", selection: $isSignUp) {
                        Text("Create Account").tag(true)
                        Text("Sign In").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 12)

                    if showsProviders {
                        // MARK: Apple and Google
                        SignInProviderButtons(isLoading: $isLoading, errorMessage: $errorMsg) {
                            appState.shouldShowAuth = false
                            dismiss()
                        }

                        HStack {
                            Rectangle().fill(AppColors.border).frame(height: 1)
                            Text("or").font(.system(size: 15)).foregroundStyle(AppColors.textTertiary)
                            Rectangle().fill(AppColors.border).frame(height: 1)
                        }
                    }

                    // MARK: Email / Password
                    VStack(spacing: 12) {
                        if isSignUp {
                            TextField("Name", text: $name)
                                .textContentType(.name)
                                .textInputAutocapitalization(.words)
                                .focused($focused, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { focused = .email }
                                .authInput()
                        }
                        TextField("Email", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focused, equals: .email)
                            .submitLabel(.next)
                            .onSubmit { focused = .password }
                            .authInput()
                        SecureField("Password", text: $password)
                            .textContentType(isSignUp ? .newPassword : .password)
                            .focused($focused, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { if canSubmit { Task { await submit() } } }
                            .authInput()

                        if let hint = Self.passwordHint(password: password, isSignUp: isSignUp) {
                            Text(hint)
                                .font(.system(size: 15))
                                .foregroundStyle(AppColors.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if let err = errorMsg {
                        Text(err).font(.system(size: 16)).foregroundStyle(AppColors.danger).multilineTextAlignment(.center)
                    }

                    Button { Task { await submit() } } label: {
                        HStack(spacing: 8) {
                            if isLoading { ProgressView().tint(.black).scaleEffect(0.8) }
                            Text(isSignUp ? "Create Account" : "Sign In")
                                .font(.system(size: 18, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(canSubmit ? AppColors.accent : AppColors.accentDim)
                        .foregroundStyle(.black)
                        .cornerRadius(14)
                    }
                    .disabled(!canSubmit)

                    if !isSignUp {
                        Button {
                            showForgotPassword = true
                        } label: {
                            Text("Forgot password?")
                                .font(.system(size: 17))
                                .foregroundStyle(AppColors.textSecondary)
                                .frame(minHeight: 44)
                        }
                    }

                    // No "Not now" here any more: signed out, the welcome is the gate
                    // and has its own, and this form is always pushed, with Back.
                    Spacer(minLength: 40)
                }
                .padding()
                .animation(.easeInOut(duration: 0.2), value: isSignUp)
            }
        }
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

private extension View {
    func authInput() -> some View {
        self
            .padding(14)
            .background(AppColors.surface)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(AppColors.border, lineWidth: 1))
            .foregroundStyle(AppColors.text)
    }
}
