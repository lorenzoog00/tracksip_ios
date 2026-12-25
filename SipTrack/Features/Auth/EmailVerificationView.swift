import SwiftUI

// Mobbin references, for the layout only:
// - N26 verify email: a large left-aligned title and the address the link went to
//   (https://mobbin.com/screens/2fd5d43d-fdf4-4c46-865c-551742ac7fe5).
// - foodpanda: an icon tile, and a disabled "Resend in N s" button
//   (https://mobbin.com/screens/6313b0b7-ad00-4c3c-941a-47dc37259444).
// - Eight Sleep login: the primary button pinned at the bottom
//   (https://mobbin.com/screens/08392777-eae0-4b47-86e4-c5f3eb8e3bf1).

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
    @Environment(\.clock) private var clock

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
        /// The call before this one never came back, so what was tapped was not sent.
        static let noAnswer = Status.failed(String(localized: "Connection error. Check your internet and try again."))
    }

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
        _resendReadyAt = State(initialValue: justSent ? Date().addingTimeInterval(ResendCountdown.delay)
                                                      : .distantPast)
    }

    var body: some View {
        OnboardingScrollingLayout {
            DSIconTile(systemName: "envelope.open.fill")
            OnboardingHeading(title: String(localized: "Check your email"), message: nil)
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                AuthSentAddress(label: String(localized: "We sent a link to"), address: email)
                Text("Tap the link in that email and come back. We'll take it from there.")
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                statusLine
                    .dsText(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                resendButton
                OnboardingTextButton(String(localized: "Use a different email"), isLoading: leaving) {
                    Task { await changeEmail() }
                }
                .disabled(leaving)
            }
        } footer: {
            Button(action: openMail) {
                Label("Open Mail", systemImage: "envelope.fill")
            }
            .buttonStyle(.dsPrimary)

            // Off only for what the person started: a quiet check never dims a button.
            Button("I've tapped the link") { Task { await checkNow() } }
                .buttonStyle(.dsSecondary)
                .disabled(isChecking || isResending || leaving)
        }
        // Restarts with every change: a return to the front checks at once.
        .task(id: scenePhase) { await watch() }
    }

    // MARK: - Pieces

    @ViewBuilder
    private var statusLine: some View {
        if isChecking {
            HStack(spacing: DSSpacing.xs) {
                ProgressView().tint(DSColor.textSecondary)
                Text("Checking…")
                    .foregroundStyle(DSColor.textSecondary)
            }
        } else {
            switch status {
            case .waiting:
                Text("Can't find it? Check your spam folder.")
                    .foregroundStyle(DSColor.textTertiary)
            case .notYet:
                Text("Not verified yet. Tap the link in the email first.")
                    .foregroundStyle(DSColor.danger)
            case .resent:
                Text("Sent again. It can take a minute, and it may land in spam.")
                    .foregroundStyle(DSColor.success)
            case .noMailApp:
                Text("Open your email app and look for the message from Tracksip.")
                    .foregroundStyle(DSColor.textSecondary)
            case .failed(let message):
                Text(message)
                    .foregroundStyle(DSColor.danger)
            }
        }
    }

    /// Locked, with the seconds left, for `ResendCountdown.delay` after each email.
    private var resendButton: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = ResendCountdown.seconds(until: resendReadyAt, now: context.date)
            OnboardingTextButton(wait > 0 ? String(localized: "Resend email in \(wait) s") : String(localized: "Resend email"),
                                 isLoading: isResending) {
                Task { await resend() }
            }
            // Digits of one width: the centred line holds still as they count down.
            .monospacedDigit()
            .disabled(wait > 0 || isChecking || isResending || leaving)
        }
    }

    // MARK: - Checking

    /// In front: check at once if it's a return from another app, then every
    /// `pollInterval` for a while. Backgrounded: remember to check on the way back.
    private func watch() async {
        guard checksForTheLink else { return }
        if scenePhase == .background { wentToBackground = true }
        guard scenePhase == .active else { return }
        if wentToBackground {
            wentToBackground = false
            await checkNow()
        }
        for _ in 0..<Self.pollCount {
            try? await clock.sleep(for: Self.pollInterval)
            if Task.isCancelled || verified || leaving { return }
            await check(shown: false)
        }
    }

    /// The check the person asked for, with a tap or by coming back from Mail: it says so
    /// at once, and lets a quiet check still out land first.
    private func checkNow() async {
        isChecking = true
        let landed = await EmailVerificationWait.untilLanded(on: clock) { busy }
        if landed, !Task.isCancelled { await check(shown: true) }
        if !landed, !Task.isCancelled { status = .noAnswer }
        isChecking = false
    }

    /// Firebase only tells a signed-in user whether the address is verified, so this
    /// signs in with the new password, reads it and signs out again unless it is
    /// (`checkEmailVerified`). `shown`: the user is waiting on it, so it says so, and
    /// says what came back; the quiet checks only act on a yes.
    private func check(shown: Bool) async {
        guard !busy, !verified, !leaving else { return }
        busy = true
        if shown { isChecking = true }
        defer { busy = false }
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
        guard !isResending else { return }
        isResending = true
        defer { isResending = false }
        // A quiet check still out signs in and out too: let it land first.
        let landed = await EmailVerificationWait.untilLanded(on: clock) { busy }
        guard !verified, !leaving else { return }
        guard landed else { status = .noAnswer; return }
        busy = true
        defer { busy = false }
        do {
            try await firebase.resendVerificationEmail(email: email, password: password)
            resendReadyAt = Date().addingTimeInterval(ResendCountdown.delay)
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
        await EmailVerificationWait.untilLanded(on: clock) { busy }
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
