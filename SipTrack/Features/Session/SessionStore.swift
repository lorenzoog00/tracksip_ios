import AuthenticationServices
import Foundation
import Observation

/// What the session asks of the app's data, which `AppLifecycle` connects: whether the
/// phone's files are read, the account's data coming down and its merge, the work after a
/// sign-in's pull, and wiping the account from the phone on a sign-out.
@MainActor
struct SessionSync {
    /// False before the first unlock after a restart: the files are unread, and merging
    /// the account into them would write over them.
    var isReady: @MainActor () -> Bool
    var pull: @MainActor (String) async -> FirebaseManager.PulledData
    /// Merges a pull. `full`: a launch's or a sign-in's, not a foreground's.
    var apply: @MainActor (FirebaseManager.PulledData, _ full: Bool) -> Void
    /// After a launch's or a sign-in's pull is merged, for this uid.
    var afterFullPull: @MainActor (String) -> Void
    /// The person signed out or deleted the account: this account's data leaves the phone.
    var signedOut: @MainActor () -> Void
}

/// The signed-in session: who is signed in, the ways in and out, waiting for the account's
/// data after a launch or a sign-in, one pull at a time, and the welcome after a sign-out.
/// Built by `AppContainer`; connected by `AppLifecycle`.
@MainActor
@Observable
final class SessionStore {
    /// The signed-in account's uid; nil signed out.
    var currentUserId: String?
    /// The welcome is wanted while signed out: at every cold start and after a sign-out.
    /// "Not now" on it sets this false for the rest of the run (`RootScreen.welcome`).
    var shouldShowAuth = true
    /// True between signing in and the account's data arriving, while it is not yet known
    /// whether this is a returning person or a new one.
    private(set) var isRestoringCloudProfile = false
    /// A write to the account failed; Nights offers to try again.
    var syncFailed = false

    @ObservationIgnored private let auth: any AuthService
    /// How long a launch or a sign-in waits for the account, on `clock`, before deciding.
    @ObservationIgnored private let restoreDeadline: Duration
    @ObservationIgnored private let clock: any Clock<Duration>
    /// nil until `AppLifecycle` connects it: nothing is pulled before.
    @ObservationIgnored private var sync: SessionSync?
    @ObservationIgnored private var restoreTimeout: Task<Void, Never>?

    /// The uid of the pull in flight, if any. The launch, the sign-in and the foreground
    /// share it, so one pull runs at a time and a cold launch pulls once.
    @ObservationIgnored private var pullUid: String?
    /// Whether the pull in flight should also do the post-sign-in work.
    @ObservationIgnored private var pullIsFull = false
    /// A refresh for a different account arrived while a pull was in flight.
    @ObservationIgnored private var pullQueued = false

    init(auth: any AuthService, restoreDeadline: Duration = .seconds(8),
         clock: any Clock<Duration> = ContinuousClock()) {
        self.auth = auth
        self.restoreDeadline = restoreDeadline
        self.clock = clock
        currentUserId = auth.currentUserId
    }

    /// Connects the session to the app's data. Before `start`.
    func connect(_ sync: SessionSync) {
        self.sync = sync
    }

    /// Listens to the account. Signing in pulls the account's data down. Clearing it is
    /// driven by the explicit sign-out, never inferred from a signed-in → signed-out
    /// change: the email check makes that exact change on every sign-up, and treating it as
    /// a sign-out wiped the profile and trapped the person on the welcome.
    func start() {
        auth.onSignedInChange { [weak self] signedIn in
            guard let self else { return }
            currentUserId = auth.currentUserId
            guard signedIn else { return }
            // Signing out cleared the profile, so at this instant a returning person is
            // indistinguishable from a new one. Hold that question open until the account
            // answers it, or the gate sends them to the guided sign-up and a fast typist
            // overwrites the measurements they already had.
            beginRestore()
            refresh()
        }
        auth.onSignOut { [weak self] in
            guard let self else { return }
            currentUserId = nil
            sync?.signedOut()
            shouldShowAuth = true
        }
    }

    // MARK: - The account's data

    /// A launch's or a sign-in's pull: merged, then the work after it.
    func refresh() {
        guard let sync, sync.isReady() else { return }
        guard let uid = currentUserId else {
            endRestore()
            return
        }
        if let inFlight = pullUid {
            // Same account: the pull in flight answers this too. Another account (switched
            // while it ran): pull again once it lands.
            if inFlight == uid { pullIsFull = true } else { pullQueued = true }
            return
        }
        startPull(uid: uid, full: true)
    }

    /// A foreground's pull: merged only, and never while another is out.
    func refreshQuietly() {
        guard let uid = currentUserId, pullUid == nil else { return }
        startPull(uid: uid, full: false)
    }

    private func startPull(uid: String, full: Bool) {
        guard let sync else { return }
        pullUid = uid
        pullIsFull = full
        Task {
            let data = await sync.pull(uid)
            let wasFull = pullIsFull
            pullUid = nil
            pullIsFull = false
            // Another account's data must never be merged into this one.
            if currentUserId == uid {
                sync.apply(data, wasFull)
                if wasFull {
                    // Whatever came back (a profile, no profile, or a pull that failed),
                    // "is this someone new?" is now answerable.
                    endRestore()
                    sync.afterFullPull(uid)
                }
            }
            if pullQueued {
                pullQueued = false
                refresh()
            }
        }
    }

    /// Opens "new or returning?", with a deadline. Offline, the pull can sit for a long
    /// time: sending a returning person to the guided sign-up is bad, stranding anyone on a
    /// spinner with no way forward is worse.
    private func beginRestore() {
        isRestoringCloudProfile = true
        restoreTimeout?.cancel()
        restoreTimeout = Task { [weak self, clock, restoreDeadline] in
            do { try await clock.sleep(for: restoreDeadline) } catch { return }
            self?.isRestoringCloudProfile = false
        }
    }

    private func endRestore() {
        restoreTimeout?.cancel()
        restoreTimeout = nil
        isRestoringCloudProfile = false
    }

    // MARK: - Signing in and out

    func signIn(email: String, password: String) async throws {
        try await auth.signIn(email: email, password: password)
    }

    /// Creates the account and sends the link; it stays signed out until the link is opened.
    @discardableResult
    func signUp(email: String, password: String, displayName: String) async throws -> Bool {
        try await auth.signUp(email: email, password: password, displayName: displayName)
    }

    func configureApple(_ request: ASAuthorizationAppleIDRequest) {
        auth.configureAppleRequest(request)
    }

    /// False: the person backed out of Apple's sheet.
    func signInWithApple(_ result: Result<ASAuthorization, Error>) async throws -> Bool {
        try await auth.signInWithApple(result)
    }

    /// False: the person backed out of Google's sheet.
    func signInWithGoogle() async throws -> Bool {
        try await auth.signInWithGoogle()
    }

    func deleteAccount(password: String?) async -> FirebaseManager.AccountDeletionResult {
        await auth.deleteAccount(password: password)
    }

    func signOut() async {
        await auth.signOut()
    }
}
