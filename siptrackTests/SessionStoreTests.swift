import Foundation
import Testing
@testable import siptrack

/// Pins what the session did in `AppState` before it moved to `SessionStore`: how a launch
/// or a sign-in waits for the account before deciding new or returning, that the wait is
/// bounded, that one account's data never lands in another, what a sign-out clears and
/// what the email check's quiet sign-outs do not, and deleting the account.
@MainActor
struct SessionStoreTests {

    // MARK: - Helpers

    /// The account's data coming down, held until the test lets it land.
    @MainActor
    final class Pulls {
        private(set) var asked: [String] = []
        var applied: [(uid: String?, full: Bool)] = []
        var afterFull: [String] = []
        var signedOut = 0
        var ready = true
        /// False: each pull waits for `land()`.
        var instant = true
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func pull(_ uid: String) async -> FirebaseManager.PulledData {
            asked.append(uid)
            if !instant {
                await withCheckedContinuation { waiting.append($0) }
            }
            return FirebaseManager.PulledData(events: [], entries: [], drinkTypes: [], challenges: [],
                                              profile: nil, coachReports: [])
        }

        /// Lets the oldest pull still out come back.
        func land() {
            guard !waiting.isEmpty else { return }
            waiting.removeFirst().resume()
        }

        var outstanding: Int { waiting.count }
    }

    /// The restore deadline's clock: it only moves when a test advances it, so no test
    /// sees the deadline pass because the run was slow.
    private let clock = ManualClock()

    private func session(_ auth: FakeAuthService, _ pulls: Pulls) -> SessionStore {
        let session = SessionStore(auth: auth, restoreDeadline: .seconds(8), clock: clock)
        session.connect(SessionSync(
            isReady: { pulls.ready },
            pull: { await pulls.pull($0) },
            apply: { [weak session] _, full in pulls.applied.append((session?.currentUserId, full)) },
            afterFullPull: { pulls.afterFull.append($0) },
            signedOut: { pulls.signedOut += 1 }
        ))
        return session
    }

    // MARK: - Launch and sign-in

    @Test func aLaunchSignedInWaitsForTheAccountBeforeDecidingNewOrReturning() async {
        let auth = FakeAuthService(uid: "u1")
        let pulls = Pulls()
        pulls.instant = false
        let session = session(auth, pulls)
        #expect(session.currentUserId == "u1")

        session.start()
        #expect(await settle(until: { pulls.outstanding == 1 }))
        #expect(session.isRestoringCloudProfile)
        #expect(pulls.asked == ["u1"])

        pulls.land()
        #expect(await settle(until: { !session.isRestoringCloudProfile }))
        #expect(pulls.applied.count == 1)
        #expect(pulls.applied.first?.full == true)
        #expect(pulls.afterFull == ["u1"])
    }

    @Test func theWaitForTheAccountIsBounded() async {
        let auth = FakeAuthService(uid: "u1")
        let pulls = Pulls()
        pulls.instant = false
        let session = session(auth, pulls)
        session.start()
        #expect(await settle(until: { clock.sleeping == 1 && pulls.outstanding == 1 }))
        #expect(session.isRestoringCloudProfile)

        clock.advance(by: .seconds(7))
        await settle()
        #expect(session.isRestoringCloudProfile)

        clock.advance(by: .seconds(1))
        // Offline, the pull is still out: nobody stays on the spinner.
        #expect(await settle(until: { !session.isRestoringCloudProfile }))
        #expect(pulls.applied.isEmpty)
        pulls.land()
        await settle()
    }

    @Test func aLaunchSignedOutPullsNothingAndDoesNotWait() async {
        let pulls = Pulls()
        let session = session(FakeAuthService(), pulls)
        session.start()
        session.refresh()
        await settle()
        #expect(session.currentUserId == nil)
        #expect(!session.isRestoringCloudProfile)
        #expect(pulls.asked.isEmpty)
    }

    /// Before the first unlock after a restart the phone's files are unread: merging into
    /// them would write over them.
    @Test func nothingIsPulledBeforeThePhonesFilesAreRead() async {
        let pulls = Pulls()
        pulls.ready = false
        let session = session(FakeAuthService(uid: "u1"), pulls)
        session.refresh()
        await settle()
        #expect(pulls.asked.isEmpty)
    }

    @Test func refreshesWhileAPullIsOutShareIt() async {
        let pulls = Pulls()
        pulls.instant = false
        let session = session(FakeAuthService(uid: "u1"), pulls)
        session.refresh()
        await settle()
        session.refresh()
        session.refreshQuietly()
        await settle()
        #expect(pulls.asked == ["u1"])
        pulls.land()
        await settle()
        #expect(pulls.applied.count == 1)
    }

    @Test func aForegroundPullDoesNotRedoTheSignInWork() async {
        let pulls = Pulls()
        let session = session(FakeAuthService(uid: "u1"), pulls)
        session.refreshQuietly()
        await settle()
        #expect(pulls.asked == ["u1"])
        #expect(pulls.applied.map(\.full) == [false])
        #expect(pulls.afterFull.isEmpty)
    }

    /// The account changed while its pull was out: what came back is never merged into the
    /// new one, which gets its own pull once the first lands.
    @Test func oneAccountsDataNeverLandsInAnother() async {
        let auth = FakeAuthService(uid: "u1")
        let pulls = Pulls()
        pulls.instant = false
        let session = session(auth, pulls)
        session.start()
        await settle()

        auth.signOutByHand()
        auth.signIn(uid: "u2")
        await settle()
        pulls.land()
        await settle()
        #expect(pulls.applied.isEmpty)
        #expect(pulls.asked == ["u1", "u2"])

        pulls.land()
        await settle()
        #expect(pulls.applied.map(\.uid) == ["u2"])
    }

    // MARK: - Signing out

    @Test func signingOutClearsTheAccountAndShowsTheWelcomeAgain() async {
        let auth = FakeAuthService(uid: "u1")
        let pulls = Pulls()
        let session = session(auth, pulls)
        session.start()
        await settle()
        session.shouldShowAuth = false

        await session.signOut()
        #expect(auth.calls == ["signOut"])
        #expect(session.currentUserId == nil)
        #expect(session.shouldShowAuth)
        #expect(pulls.signedOut == 1)
    }

    /// Creating an account with an email signs in and out behind the scenes until the
    /// link is opened. That is not a sign-out: nothing on the phone is wiped.
    @Test func theEmailChecksQuietSignOutWipesNothing() async {
        let auth = FakeAuthService(uid: "u1")
        let pulls = Pulls()
        let session = session(auth, pulls)
        session.start()
        await settle()
        session.shouldShowAuth = false

        auth.dropSessionQuietly()
        await settle()
        #expect(session.currentUserId == nil)
        #expect(pulls.signedOut == 0)
        #expect(!session.shouldShowAuth)
    }

    @Test func signingInPullsTheAccount() async throws {
        let auth = FakeAuthService()
        let pulls = Pulls()
        let session = session(auth, pulls)
        session.start()
        await settle()
        #expect(pulls.asked.isEmpty)

        try await session.signIn(email: "a@b.c", password: "secret1")
        await settle()
        #expect(session.currentUserId == "uid-a@b.c")
        #expect(pulls.asked == ["uid-a@b.c"])
        #expect(pulls.afterFull == ["uid-a@b.c"])
    }

    @Test func backingOutOfGoogleOrAppleIsNoSignIn() async throws {
        let auth = FakeAuthService()
        auth.providerCompletes = false
        let session = session(auth, Pulls())
        session.start()
        #expect(try await session.signInWithGoogle() == false)
        #expect(session.currentUserId == nil)
        auth.providerCompletes = true
        #expect(try await session.signInWithGoogle() == true)
        #expect(session.currentUserId == "uid-google")
    }

    // MARK: - Deleting the account

    @Test func aDeletedAccountSignsOutAndClearsThePhone() async {
        let auth = FakeAuthService(uid: "u1")
        let pulls = Pulls()
        let session = session(auth, pulls)
        session.start()
        await settle()

        let result = await session.deleteAccount(password: nil)
        guard case .deleted = result else {
            Issue.record("expected .deleted")
            return
        }
        #expect(session.currentUserId == nil)
        #expect(session.shouldShowAuth)
        #expect(pulls.signedOut == 1)
    }

    @Test func aDeletionThatNeedsThePasswordKeepsTheAccount() async {
        let auth = FakeAuthService(uid: "u1")
        auth.deletionResult = .needsPassword
        let pulls = Pulls()
        let session = session(auth, pulls)
        session.start()
        await settle()

        let result = await session.deleteAccount(password: nil)
        guard case .needsPassword = result else {
            Issue.record("expected .needsPassword")
            return
        }
        #expect(session.currentUserId == "u1")
        #expect(pulls.signedOut == 0)
    }
}
