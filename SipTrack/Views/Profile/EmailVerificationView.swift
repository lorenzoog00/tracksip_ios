import SwiftUI

/// After "Create Account" with an email, or signing in to an account whose address isn't
/// verified yet: says where the link went and goes on by itself once it's tapped. It
/// checks each time the app comes back to the front (the usual way back from Mail), and
/// now and then while it stays open (a link tapped on a computer). "Open Mail", Resend
/// and "Use a different email" are always at hand, so it is never a dead end. Changing
/// the email deletes the unverified account first, so its address is free again.
struct EmailVerificationView: View {
    @EnvironmentObject var firebase: FirebaseManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    let email: String
    let password: String
    let onVerified: () -> Void
    /// Back to the form, to fix the address.
    let onChangeEmail: () -> Void

    /// A check the user is waiting on: a tap, or coming back from Mail.
    @State private var isChecking = false
    @State private var isResending = false
    /// A Firebase call is out. One at a time: checking and Resend both sign in and out.
    @State private var busy = false
    @State private var verified = false
    /// "Use a different email" was tapped: the account goes, then the form opens.
    @State private var leaving = false
    @State private var status: Status = .waiting
    @State private var resendReadyAt: Date
    /// Left for another app (Mail, Safari): check as soon as it's back.
    @State private var wentToBackground = false
    /// False only in the screenshot tests: the page is drawn without asking Firebase.
    private let checksForTheLink: Bool

    private enum Status: Equatable {
        case waiting
        case notYet
        case resent
        case noMailApp
        case failed(String)
    }

    /// Resend stays locked this long after each email: Firebase limits how many go out.
    private static let resendDelay: TimeInterval = 30
    /// Checks made while the screen stays in front, one every `pollInterval`.
    private static let pollCount = 8
    private static let pollInterval: Duration = .seconds(15)

    /// `justSent`: the sign-up has just sent the email, so Resend waits a little first.
    /// `checksForTheLink` is given only by the screenshot tests, to draw the page offline.
    init(email: String, password: String, justSent: Bool,
         onVerified: @escaping () -> Void, onChangeEmail: @escaping () -> Void,
         checksForTheLink: Bool = true) {
        self.email = email
        self.password = password
        self.onVerified = onVerified
        self.onChangeEmail = onChangeEmail
        self.checksForTheLink = checksForTheLink
        _resendReadyAt = State(initialValue: justSent
                               ? Date().addingTimeInterval(Self.resendDelay)
                               : .distantPast)
    }

    /// Whole seconds until Resend unlocks, rounded up; 0 once it has.
    nonisolated static func resendWait(until readyAt: Date, now: Date) -> Int {
        max(0, Int(readyAt.timeIntervalSince(now).rounded(.up)))
    }

    var body: some View {
        ZStack {
            AppColors.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 28) {
                    header
                    statusLine
                        .font(.system(size: 15))
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 20)
                    buttons
                }
                .padding(.horizontal, 24)
                .padding(.top, 56)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
        }
        // Restarts with every change: a return to the front checks at once.
        .task(id: scenePhase) { await watch() }
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "envelope.open.fill")
                .font(.system(size: 56))
                .foregroundStyle(AppColors.accent)
                .accessibilityHidden(true)
            Text("Check your email")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(AppColors.text)
            VStack(spacing: 4) {
                Text("We sent a link to")
                    .font(.system(size: 17))
                    .foregroundStyle(AppColors.textSecondary)
                Text(email)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text("Tap the link in that email and come back. We'll take it from there.")
                .font(.system(size: 17))
                .foregroundStyle(AppColors.textSecondary)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if isChecking {
            HStack(spacing: 8) {
                ProgressView().tint(AppColors.textSecondary)
                Text("Checking…")
                    .foregroundStyle(AppColors.textSecondary)
            }
        } else {
            switch status {
            case .waiting:
                Text("Can't find it? Check your spam folder.")
                    .foregroundStyle(AppColors.textTertiary)
            case .notYet:
                Text("Not verified yet. Tap the link in the email first.")
                    .foregroundStyle(AppColors.danger)
            case .resent:
                Text("Sent again. It can take a minute, and it may land in spam.")
                    .foregroundStyle(AppColors.success)
            case .noMailApp:
                Text("Open your email app and look for the message from Tracksip.")
                    .foregroundStyle(AppColors.textSecondary)
            case .failed(let message):
                Text(message)
                    .foregroundStyle(AppColors.danger)
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button(action: openMail) {
                Label("Open Mail", systemImage: "envelope.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(AppColors.accent, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)

            Button {
                Task { await check(shown: true) }
            } label: {
                Text("I've tapped the link")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppColors.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(AppColors.surface, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(busy || leaving)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                let wait = Self.resendWait(until: resendReadyAt, now: context.date)
                Button {
                    Task { await resend() }
                } label: {
                    HStack(spacing: 8) {
                        if isResending { ProgressView().tint(AppColors.accent) }
                        Text(wait > 0 ? "Resend email in \(wait) s" : "Resend email")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(wait > 0 ? AppColors.textTertiary : AppColors.accent)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(wait > 0 || busy || leaving)
            }

            Button {
                Task { await changeEmail() }
            } label: {
                HStack(spacing: 8) {
                    if leaving { ProgressView().tint(AppColors.textSecondary) }
                    Text("Use a different email")
                        .font(.system(size: 17))
                        .foregroundStyle(AppColors.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(leaving)
        }
    }

    // MARK: - Checking

    /// In front: check at once if it's a return from another app, then every
    /// `pollInterval` for a while. Backgrounded: remember to check on the way back.
    private func watch() async {
        guard checksForTheLink else { return }
        switch scenePhase {
        case .background:
            wentToBackground = true
            return
        case .active:
            break
        default:
            return
        }
        if wentToBackground {
            wentToBackground = false
            // A quiet check that left with the app may still be out: let it land first.
            for _ in 0..<50 where busy {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if Task.isCancelled { return }
            await check(shown: true)
        }
        for _ in 0..<Self.pollCount {
            try? await Task.sleep(for: Self.pollInterval)
            if Task.isCancelled || verified || leaving { return }
            await check(shown: false)
        }
    }

    /// Firebase only tells a signed-in user whether the address is verified, so this
    /// signs in with the new password, reads it and signs out again unless it is
    /// (`checkEmailVerified`). `shown`: the user is waiting on it, so it says so, and
    /// says what came back; the quiet checks only act on a yes.
    private func check(shown: Bool) async {
        guard !busy, !verified, !leaving else { return }
        busy = true
        if shown { isChecking = true }
        defer {
            busy = false
            isChecking = false
        }
        do {
            if try await firebase.checkEmailVerified(email: email, password: password) {
                verified = true
                onVerified()
            } else if shown {
                status = .notYet
            }
        } catch {
            if shown { status = .failed(friendlyAuthError(error)) }
        }
    }

    private func resend() async {
        guard !busy, !leaving else { return }
        busy = true
        isResending = true
        defer {
            busy = false
            isResending = false
        }
        do {
            try await firebase.resendVerificationEmail(email: email, password: password)
            resendReadyAt = Date().addingTimeInterval(Self.resendDelay)
            status = .resent
        } catch {
            status = .failed(friendlyAuthError(error))
        }
    }

    /// The address may be mistyped, and an account left on it would tell whoever owns
    /// it that it's taken: it goes first (`dropUnverifiedAccount`), then the form opens.
    private func changeEmail() async {
        guard !leaving, !verified else { return }
        leaving = true
        // A check or Resend still out signs in and out too: let it land first.
        for _ in 0..<50 where busy {
            try? await Task.sleep(for: .milliseconds(200))
        }
        // That check found the link tapped: the app is opening instead.
        if verified { return }
        busy = true
        await firebase.dropUnverifiedAccount(email: email, password: password)
        onChangeEmail()
    }

    private func openMail() {
        guard let url = URL(string: "message://") else { return }
        openURL(url) { accepted in
            if !accepted { status = .noMailApp }
        }
    }
}
