import Foundation
import UIKit
import FirebaseAuth
import FirebaseFirestore
import Combine
import AuthenticationServices
import GoogleSignIn
import FirebaseCore

@MainActor
final class FirebaseManager: ObservableObject {
    /// Configures Firebase first if nothing has yet: `auth` below calls `Auth.auth()`
    /// as the instance is built. The app delegate normally configured it already.
    static let shared: FirebaseManager = {
        #if DEBUG
        if let demo = DemoWorld.uid { return FirebaseManager(offlineAs: demo, phoneNumber: DemoAccount.phoneNumber) }
        #endif
        FirebaseSetup.configureIfNeeded()
        return FirebaseManager()
    }()

    // Lazy, so the demo's offline account never builds them.
    private lazy var auth = Auth.auth()
    private lazy var db = Firestore.firestore()
    /// The demo's account (`Demo/`): signed in without Firebase, which stays unconfigured.
    /// Every call that would reach the server returns first; one that still did would stop
    /// the app, never reach the project.
    private var offlineUid: String?
    /// The project and App Check token every callable is made with.
    private let appCheck: any AppCheckTokenProvider = FirebaseAppCheckTokenProvider()

    @Published var isSignedIn = false
    /// Firebase has said whether someone is signed in: false until the auth listener's
    /// first call at launch, while `isSignedIn` is false either way.
    @Published private(set) var sessionKnown = false
    @Published var userEmail: String? = nil
    /// The SMS-verified number linked to this account (E.164), used only to find
    /// friends from contacts. Set in `applySession` and after every link, update
    /// or unlink, since none of those fire the auth state listener.
    @Published private(set) var phoneNumber: String? = nil
    /// True while `deleteAccount` runs. The server removes the social profile before the
    /// call returns, so Social holds its screen meanwhile: otherwise its root flips to
    /// "Choose a username" and pops Settings and the Account page mid-delete.
    @Published private(set) var isDeletingAccount = false
    /// When `warmPostNightPhoto` last went out.
    private var lastPostWarmUp: Date?
    /// Set by `AppContainer` before anything calls the backend. Silent until then.
    var monitoring: any Monitoring = SilentMonitoring() {
        didSet { monitoring.setUser(isSignedIn ? currentUserId() : nil) }
    }

    /// Fires only when the *user* ends their session — Sign Out or Delete Account.
    /// The verification flow signs in and out behind the scenes (see `signUp`);
    /// those transitions are not sign-outs and must not wipe local data.
    let userDidSignOut = PassthroughSubject<Void, Never>()

    private var authStateHandle: AuthStateDidChangeListenerHandle?

    private init() {
        applySession(auth.currentUser)
    }

    private init(offlineAs uid: String, phoneNumber: String) {
        offlineUid = uid
        isSignedIn = true
        sessionKnown = true
        self.phoneNumber = phoneNumber
    }

    func startListening() {
        guard offlineUid == nil else { return }
        authStateHandle = auth.addStateDidChangeListener { [weak self] auth, _ in
            // Read the live user rather than the callback's snapshot: the
            // callback can be delivered after a reload() has already flipped
            // isEmailVerified, and a stale snapshot would sign the user back out.
            Task { @MainActor in
                self?.applySession(auth.currentUser)
            }
        }
    }

    /// A session only counts as signed in once the account is actually reachable.
    /// Email/password accounts stay unusable until the verification link is
    /// clicked; Apple and Google vouch for the address themselves, and Firebase
    /// reports `isEmailVerified == false` for Apple's private relay addresses.
    /// A linked phone number vouches for nothing: it is only there to find
    /// friends, so an unverified password account stays unusable with one.
    nonisolated static func isUsableSession(providerIDs: [String], isEmailVerified: Bool) -> Bool {
        guard !providerIDs.isEmpty else { return false }
        if providerIDs.contains(where: { $0 != "password" && $0 != "phone" }) { return true }
        return isEmailVerified
    }

    private func applySession(_ user: User?) {
        let usable = Self.isUsableSession(
            providerIDs: user?.providerData.map(\.providerID) ?? [],
            isEmailVerified: user?.isEmailVerified ?? false
        )
        isSignedIn = usable
        userEmail = usable ? user?.email : nil
        phoneNumber = usable ? user?.phoneNumber : nil
        monitoring.setUser(usable ? user?.uid : nil)
        if !sessionKnown { sessionKnown = true }
    }

    func currentUserId() -> String? {
        offlineUid ?? auth.currentUser?.uid
    }

    /// What the offline account answers a call that only the server could carry out.
    private func refuseOffline() throws {
        guard offlineUid != nil else { return }
        throw NSError(domain: "FirebaseManager", code: -1,
                      userInfo: [NSLocalizedDescriptionKey: "Not available in the demo."])
    }

    // MARK: - Email/Password Auth

    func signIn(email: String, password: String) async throws {
        let result = try await auth.signIn(withEmail: email, password: password)
        guard result.user.isEmailVerified else {
            try? auth.signOut()
            throw NSError(domain: "FirebaseManager", code: 17095,
                          userInfo: [NSLocalizedDescriptionKey: "Please verify your email before signing in. Check your inbox for the verification link."])
        }
        isSignedIn = true
        userEmail = result.user.email
        monitoring.setUser(result.user.uid)
    }

    @discardableResult
    func signUp(email: String, password: String, displayName: String = "") async throws -> Bool {
        let result = try await auth.createUser(withEmail: email, password: password)
        if !displayName.isEmpty {
            let request = result.user.createProfileChangeRequest()
            request.displayName = displayName
            try? await request.commitChanges()
        }
        try? await result.user.sendEmailVerification()
        try? auth.signOut()
        return true
    }

    func resetPassword(email: String) async throws {
        try await auth.sendPasswordReset(withEmail: email)
    }

    func resendVerificationEmail(email: String, password: String) async throws {
        let result = try await auth.signIn(withEmail: email, password: password)
        try await result.user.sendEmailVerification()
        try? auth.signOut()
    }

    func checkEmailVerified(email: String, password: String) async throws -> Bool {
        let result = try await auth.signIn(withEmail: email, password: password)
        try await result.user.reload()
        if result.user.isEmailVerified {
            isSignedIn = true
            userEmail = result.user.email
            return true
        }
        try? auth.signOut()
        return false
    }

    /// What "Use a different email" does with the account the verification screen waits on.
    nonisolated enum ChangeEmailCleanup: Equatable, Sendable {
        /// A password account whose address was never verified: it goes.
        case delete
        /// A real account: only its session on this phone ends.
        case signOut
        /// Nobody is signed in.
        case nothing
    }

    /// "Use a different email" on the verification screen. The address may be
    /// mistyped, and an account left on it tells whoever owns it that it is taken.
    /// One that only has a password and was never verified has nothing to lose: it
    /// never reaches `isSignedIn`, which every sync, the profile and the username
    /// wait for. So it goes. A verified account, one with Apple, Google or a phone
    /// on it, or one whose state is unknown (nil), is never deleted.
    /// `providerIDs` nil: nobody is signed in.
    nonisolated static func changeEmailCleanup(providerIDs: [String]?,
                                               isEmailVerified: Bool?) -> ChangeEmailCleanup {
        guard let providerIDs else { return .nothing }
        let passwordOnly = !providerIDs.isEmpty && providerIDs.allSatisfy { $0 == "password" }
        return passwordOnly && isEmailVerified == false ? .delete : .signOut
    }

    /// "Use a different email": deletes the account the screen waits on when
    /// `changeEmailCleanup` says so. Nobody stays signed in between the screen's
    /// checks, so this signs in with its address and password as they do, which is
    /// also the recent sign-in `delete()` needs. Silent and best effort: when the
    /// account can't go, its session still ends. Waits at most `timeout`, then the
    /// form opens anyway and this finishes on its own.
    func dropUnverifiedAccount(email: String, password: String,
                               timeout: Duration = .seconds(10)) async {
        let drop = Task { @MainActor in
            await self.dropUnverifiedAccountNow(email: email, password: password)
        }
        await Self.waitAtMost(timeout) { await drop.value }
    }

    private func dropUnverifiedAccountNow(email: String, password: String) async {
        // Fails offline, or when the account is gone already: nobody signed in, then.
        let user = try? await auth.signIn(withEmail: email, password: password).user
        // Asked fresh: a link tapped a moment ago makes it a real account.
        var verified: Bool?
        if let user, (try? await user.reload()) != nil { verified = user.isEmailVerified }
        let cleanup = Self.changeEmailCleanup(providerIDs: user?.providerData.map(\.providerID),
                                              isEmailVerified: verified)
        guard let user, cleanup != .nothing else { return }
        // Refused all the same (requires-recent-login), or offline: the account
        // stays, and only its session ends, below.
        if cleanup == .delete, (try? await user.delete()) != nil { return }
        // Its own session only: past the timeout the user may be on another by now.
        if auth.currentUser?.uid == user.uid { try? auth.signOut() }
    }

    /// `unregisterPush` is false after account deletion, which already removed the token.
    func signOut(unregisterPush: Bool = true) async {
        guard offlineUid == nil else { return }
        // While still signed in: the callable needs this account's ID token.
        if unregisterPush { await unregisterPushToken() }
        monitoring.setUser(nil)
        try? auth.signOut()
        userDidSignOut.send()
    }

    // MARK: - OAuth (Google, Apple)

    func signInWithCredential(_ credential: AuthCredential) async throws {
        let result = try await auth.signIn(with: credential)
        isSignedIn = true
        userEmail = result.user.email
        monitoring.setUser(result.user.uid)
    }

    /// "Continue with Google": Google's sheet over the top-most screen, then that account
    /// in Firebase. Backing out of the sheet throws Google's cancel error
    /// (`googleSignInErrorDomain`, code -5).
    func signInWithGoogle() async throws {
        // The top-most controller, once anything mid-dismissal has gone: the root alone is
        // wrong whenever the button is itself inside a sheet.
        let anchor = try await Self.presentationAnchor()
        try await signInWithCredential(Self.googleCredential(presenting: anchor))
    }

    /// Google's sheet over `anchor`, and the Firebase credential of the account picked in it.
    private static func googleCredential(presenting anchor: UIViewController) async throws -> AuthCredential {
        let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist")
        let plistDict = plistPath.flatMap { NSDictionary(contentsOfFile: $0) }
        guard let clientID = plistDict?["CLIENT_ID"] as? String else {
            throw NSError(domain: "FirebaseManager", code: 500,
                          userInfo: [NSLocalizedDescriptionKey: "Google sign-in is not configured in this build."])
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: anchor)
        guard let idToken = result.user.idToken?.tokenString else {
            throw NSError(domain: "FirebaseManager", code: 400,
                          userInfo: [NSLocalizedDescriptionKey: "Google did not return an ID token. Please try again."])
        }
        return GoogleAuthProvider.credential(withIDToken: idToken, accessToken: result.user.accessToken.tokenString)
    }

    // MARK: - Phone number (finding friends)

    /// Texts a code to `e164` and returns the verification id that
    /// `confirmPhoneCode` needs. Firebase tries a silent APNs check first and
    /// falls back to a reCAPTCHA page it presents itself. The SMS is written in
    /// the phone's language (see `smsLanguageCode`).
    func sendPhoneCode(to e164: String) async throws -> String {
        try refuseOffline()
        monitoring.event(.smsCodeRequested)
        do {
            let verificationID = try await requestPhoneCode(to: e164)
            monitoring.event(.smsCodeSent)
            return verificationID
        } catch {
            reportSMSFailure(step: "send", error)
            throw error
        }
    }

    /// An event for the funnel and a non-fatal for Crashlytics: domain and code only, as
    /// Firebase's own description can quote the number.
    private func reportSMSFailure(step: String, _ error: Error) {
        monitoring.event(.smsFailed(step: step, code: MonitoringPrivacy.code(of: error)))
        monitoring.error(error, where: "sms.\(step)")
    }

    private func requestPhoneCode(to e164: String) async throws -> String {
        // Every phone-auth call traps inside Firebase when its managers are missing
        // (see `phoneAuth`): say "not available" instead of crashing.
        guard let phoneAuth = await preparePhoneAuth() else {
            throw NSError(domain: AuthErrors.domain, code: AuthErrorCode.appNotAuthorized.rawValue)
        }
        passPendingAPNSToken()
        if let language = Self.smsLanguageCode(preferred: Locale.preferredLanguages) {
            phoneAuth.languageCode = language
        }
        return try await PhoneAuthProvider.provider(auth: phoneAuth)
            .verifyPhoneNumber(e164, uiDelegate: nil)
    }

    /// The language part of the phone's first preferred language, lowercased:
    /// "es-MX" → "es", "zh-Hans-CN" → "zh". Nil for an empty list, which leaves
    /// Firebase's own choice alone.
    nonisolated static func smsLanguageCode(preferred: [String]) -> String? {
        guard let first = preferred.first,
              let language = first.split(whereSeparator: { $0 == "-" || $0 == "_" }).first else { return nil }
        return language.lowercased()
    }

    /// Adds the number to the signed-in account, or replaces the one it has. A
    /// phone is never a way to sign in here, only a second identity on the
    /// Apple, Google or email account.
    func confirmPhoneCode(_ code: String, verificationID: String) async throws {
        try refuseOffline()
        do {
            try await linkPhone(code: code, verificationID: verificationID)
            monitoring.event(.smsVerified)
        } catch {
            reportSMSFailure(step: "verify", error)
            throw error
        }
    }

    private func linkPhone(code: String, verificationID: String) async throws {
        guard let user = auth.currentUser else {
            throw NSError(domain: "FirebaseManager", code: 401,
                          userInfo: [NSLocalizedDescriptionKey: "Please sign in and try again."])
        }
        // The code came from the phone-auth app (see `phoneAuth`); the credential
        // is plain data, linked here onto the signed-in user of the main app.
        let credential = PhoneAuthProvider.provider(auth: phoneAuthInstance ?? auth).credential(
            withVerificationID: verificationID, verificationCode: code
        )
        // Another device may have added, changed or removed the number since
        // this one last looked, and linking onto an account that has one (or
        // updating one that has none) fails. Ask the server first; offline,
        // the local copy is the best guess left.
        try? await user.reload()
        if user.phoneNumber == nil {
            try await user.link(with: credential)
        } else {
            do {
                try await user.updatePhoneNumber(credential)
            } catch let error as NSError
                where error.domain == AuthErrors.domain
                   && error.code == AuthErrorCode.requiresRecentLogin.rawValue {
                // Replacing a number needs a sign-in from the last few minutes, and
                // sessions last weeks. Removing and adding need none, and the code
                // the user just typed is still unused: swap the numbers that way
                // instead of asking them to sign in again (and paying another SMS).
                _ = try await user.unlink(fromProvider: PhoneAuthProvider.id)
                phoneNumber = nil
                try await user.link(with: credential)
            }
        }
        phoneNumber = auth.currentUser?.phoneNumber
        // A fresh token carries the new number. The number is already linked at
        // this point, so a failed refresh must not report the whole step as
        // failed: retrying would only spend the used code and fail for real.
        _ = try? await user.getIDToken(forcingRefresh: true)
    }

    func removePhoneNumber() async throws {
        try refuseOffline()
        guard let user = auth.currentUser else {
            throw NSError(domain: "FirebaseManager", code: 401,
                          userInfo: [NSLocalizedDescriptionKey: "Please sign in and try again."])
        }
        _ = try await user.unlink(fromProvider: PhoneAuthProvider.id)
        phoneNumber = auth.currentUser?.phoneNumber
    }

    /// Phone verification runs on its own Firebase app, "phone-auth".
    ///
    /// Firebase Auth sets up its phone-auth managers on a background queue the
    /// moment an app is configured, and skips them for good if it can't reach
    /// `UIApplication` from that queue then. SwiftUI builds the app's state
    /// objects before `didFinishLaunching`, so the main app is configured that
    /// early and its managers stay nil (seen in CI and on iPhone, iOS 26;
    /// firebase-ios-sdk #16273). `setAPNSToken`, `canHandleNotification` and
    /// `verifyPhoneNumber` then force-unwrap nil: TestFlight 1.0.9's launch crash.
    ///
    /// A second app with the same options, configured once the app is running,
    /// gets working managers. Its verification id is valid for the whole
    /// project, so the code is still linked onto the main app's signed-in user.
    /// If a future SDK sets up the main app properly, that one is used instead.
    private var phoneAuthInstance: Auth?

    nonisolated static let phoneAuthAppName = "phone-auth"

    /// The Auth to verify phones with, once its managers exist; nil if they
    /// don't come up within a few seconds (the screens then say "not available").
    func preparePhoneAuth() async -> Auth? {
        guard offlineUid == nil else { return nil }
        if Self.managersReady(in: auth) { return auth }
        if phoneAuthInstance == nil, let options = FirebaseApp.app()?.options {
            if FirebaseApp.app(name: Self.phoneAuthAppName) == nil {
                FirebaseApp.configure(name: Self.phoneAuthAppName, options: options)
            }
            if let app = FirebaseApp.app(name: Self.phoneAuthAppName) {
                phoneAuthInstance = Auth.auth(app: app)
            }
        }
        guard let phoneAuth = phoneAuthInstance else { return nil }
        // Its managers are set on Firebase's own queue right after creation.
        for _ in 0..<60 {
            if Self.managersReady(in: phoneAuth) {
                passPendingAPNSToken()
                return phoneAuth
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// The Auth instances whose phone-auth managers exist right now. Only these
    /// may be handed an APNs token, a remote notification or a URL.
    private var readyPhoneAuths: [Auth] {
        [auth, phoneAuthInstance].compactMap { $0 }.filter { Self.managersReady(in: $0) }
    }

    nonisolated static let phoneAuthManagerNames: Set<String> =
        ["tokenManager", "notificationManager", "appCredentialManager"]

    /// True only when `object` has every manager property and none is nil.
    /// Read by reflection: Firebase exposes no such check. If the names ever
    /// change, this says false (no SMS, no crash).
    nonisolated static func managersReady(in object: Any) -> Bool {
        let found = Mirror(reflecting: object).children.filter {
            phoneAuthManagerNames.contains($0.label ?? "")
        }
        guard found.count == phoneAuthManagerNames.count else { return false }
        return found.allSatisfy { child in
            let value = Mirror(reflecting: child.value)
            return !(value.displayStyle == .optional && value.children.isEmpty)
        }
    }

    /// The APNs token iOS handed over, kept until a phone-auth instance is ready.
    private var pendingAPNSToken: Data?

    /// Gives Firebase phone auth this phone's APNs token, now or once it's ready.
    func setAPNSToken(_ token: Data) {
        guard offlineUid == nil else { return }
        pendingAPNSToken = token
        passPendingAPNSToken()
    }

    private func passPendingAPNSToken() {
        guard let token = pendingAPNSToken else { return }
        let ready = readyPhoneAuths
        guard !ready.isEmpty else { return }
        // `.unknown`: Firebase reads sandbox or production from the provisioning profile.
        for phoneAuth in ready { phoneAuth.setAPNSToken(token, type: .unknown) }
        // Kept if the phone-auth app isn't up yet, so it gets the token too.
        if phoneAuthInstance.map({ Self.managersReady(in: $0) }) == true { pendingAPNSToken = nil }
    }

    /// Hands a remote notification to Firebase phone auth; true when it was
    /// Firebase's silent push. Only ready instances are asked, so it never traps.
    func handlesAuthNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        offlineUid == nil && readyPhoneAuths.contains { $0.canHandleNotification(userInfo) }
    }

    /// Whether the URL is a sign-in's return, and taken: Firebase phone auth's reCAPTCHA, then
    /// Google's.
    func handlesAuthURL(_ url: URL) -> Bool {
        guard offlineUid == nil else { return false }
        return [auth, phoneAuthInstance].compactMap { $0 }.contains { $0.canHandle(url) }
            || GIDSignIn.sharedInstance.handle(url)
    }

    /// Re-reads the account so a number added, changed or removed on another
    /// device shows here too. Called once each time Social or Find friends
    /// appears; a failure (offline, say) keeps the number already shown.
    func refreshPhoneNumber() async {
        guard offlineUid == nil, let user = auth.currentUser else { return }
        do {
            try await user.reload()
        } catch {
            return
        }
        // Signed out or switched account meanwhile: the auth listener owns that.
        guard isSignedIn, auth.currentUser?.uid == user.uid else { return }
        // Only a real change is published, so the observers don't all re-render
        // each time Social or Find friends appears.
        let current = auth.currentUser?.phoneNumber
        if current != phoneNumber { phoneNumber = current }
    }

    /// Copy for the phone screens, keyed by `AuthErrorCode` raw value. Nil means
    /// the error is not phone-specific: show `friendlyAuthError` instead.
    nonisolated static func phoneErrorMessage(code: Int) -> String? {
        switch code {
        case AuthErrorCode.invalidVerificationCode.rawValue:
            return "That code isn't right. Check the SMS and try again."
        case AuthErrorCode.sessionExpired.rawValue:
            return "That code expired. Tap Resend for a new code."
        case AuthErrorCode.credentialAlreadyInUse.rawValue:
            return "This number already belongs to another TrackSip account. If it's your other account, sign in there and remove it under Social → Phone number."
        case AuthErrorCode.tooManyRequests.rawValue:
            return "Too many tries. Try again later."
        case AuthErrorCode.requiresRecentLogin.rawValue:
            return "To change your number, remove it under Social → Phone number, then add the new one."
        case AuthErrorCode.invalidPhoneNumber.rawValue:
            return "That number doesn't look right."
        // The project's SMS quota, or phone auth itself being off or not set up
        // for this app: nothing the user can fix by trying again now.
        case AuthErrorCode.quotaExceeded.rawValue,
             AuthErrorCode.missingAppCredential.rawValue,
             AuthErrorCode.operationNotAllowed.rawValue,
             AuthErrorCode.appNotAuthorized.rawValue:
            return "Adding a number isn't available right now. Try again later."
        default:
            return nil
        }
    }

    /// The user closed Firebase's reCAPTCHA page. Nothing went wrong, so the
    /// phone screens show nothing for it.
    nonisolated static func isPhoneCancel(code: Int) -> Bool {
        code == AuthErrorCode.webContextCancelled.rawValue
    }

    /// What the phone screens show for any error: nil for a cancelled reCAPTCHA
    /// page, the copy above for a Firebase Auth error that has some, else
    /// `friendlyAuthError` (which covers no network). The domain is checked
    /// first: the codes only mean Auth codes inside Auth's domain.
    static func phoneErrorText(_ error: Error) -> String? {
        let nsError = error as NSError
        if nsError.domain == AuthErrors.domain {
            if isPhoneCancel(code: nsError.code) { return nil }
            if let message = phoneErrorMessage(code: nsError.code) { return message }
        }
        return friendlyAuthError(error)
    }

    // MARK: - Firestore helpers

    /// The value, or a delete of the field when there is none (`setData(merge:)`).
    private static func orDelete(_ value: Any?) -> Any {
        value ?? FieldValue.delete()
    }

    private func col(_ name: String) -> CollectionReference? {
        guard offlineUid == nil, let uid = currentUserId() else { return nil }
        return db.collection("users").document(uid).collection(name)
    }

    // MARK: - Retry wrapper

    @discardableResult
    func attempt(_ operation: () async throws -> Void, retries: Int = 3) async -> Bool {
        for attempt in 0..<retries {
            do {
                try await operation()
                return true
            } catch {
                if attempt < retries - 1 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        }
        return false
    }

    // MARK: - Push

    /// `incognito` is only sent when true, or when the user just turned it off
    /// (`explicitIncognito`). An ordinary push from a device whose copy is stale must
    /// never downgrade a night another device made incognito; merge keeps the cloud value.
    /// The night's water and food (`logs`) ride on its document: they belong to it and go with it.
    func pushEvent(_ event: NightEvent, logs: CloudNightLogs, explicitIncognito: Bool = false) async throws {
        guard let col = col("night_events") else { return }
        var data: [String: Any] = [
            "started_at": event.startTime.timeIntervalSince1970 * 1000,
            "driving_mode": event.drivingMode,
            "created_at": event.createdAt.timeIntervalSince1970 * 1000
        ]
        // A field emptied here is deleted there, or the next pull would bring the old value
        // back (`setData(merge:)` leaves the fields it is not given). `ended_at` only ever
        // goes on: a stale copy of a running night must not reopen one ended elsewhere.
        data["name"]      = Self.orDelete(event.name)
        data["bac_limit"] = Self.orDelete(event.bacLimit)
        data["notes"]     = Self.orDelete(event.notes)
        if let e = event.endTime       { data["ended_at"]   = e.timeIntervalSince1970 * 1000 }
        if event.isIncognito || explicitIncognito { data["incognito"] = event.isIncognito }
        let legacy = data
        data["stomach_state"] = Self.orDelete(event.stomachState?.rawValue)
        data["stomach_at"]    = Self.orDelete(event.stomachStateTimestamp.map { $0.timeIntervalSince1970 * 1000 })
        data["target_bac"]    = Self.orDelete(event.targetBAC)
        data["water"] = logs.water.map { ["id": $0.id, "at": $0.timestamp.timeIntervalSince1970 * 1000, "ml": $0.volumeMl] }
        data["food"]  = logs.food.map { ["id": $0.id, "at": $0.timestamp.timeIntervalSince1970 * 1000, "type": $0.type.rawValue] }
        do {
            try await col.document(event.id).setData(data, merge: true)
        } catch let error as NSError where error.domain == FirestoreErrorDomain
            && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            // Rules from before these fields (a build ahead of the backend deploy) reject the
            // whole write: the night goes again without them.
            try await col.document(event.id).setData(legacy, merge: true)
        }
    }

    /// A night's water and food from its document; nil when an older app wrote it without them.
    static func nightLogs(_ d: [String: Any], eventId: String) -> CloudNightLogs? {
        guard let water = d["water"] as? [[String: Any]], let food = d["food"] as? [[String: Any]] else { return nil }
        func at(_ item: [String: Any]) -> Date? { (item["at"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } }
        return CloudNightLogs(
            water: water.compactMap { w in
                guard let id = w["id"] as? String, let time = at(w), let ml = w["ml"] as? Double else { return nil }
                return WaterEntry(id: id, eventId: eventId, timestamp: time, volumeMl: ml)
            },
            food: food.compactMap { f in
                guard let id = f["id"] as? String, let time = at(f),
                      let type = (f["type"] as? String).flatMap(StomachState.init(rawValue:)) else { return nil }
                return FoodEntry(id: id, eventId: eventId, type: type, timestamp: time)
            })
    }

    /// The running night's last activity (`LiveNightController.idleSince`), which the server's
    /// `endIdleNights` reads to end a night after 7 quiet hours when this phone never
    /// opens the app again. `updateData`: it never creates a night document by itself.
    /// Callers ignore its errors: it is its own write, so a server whose rules don't
    /// know `active_at` yet refuses only this.
    func touchNight(_ eventId: String, lastActivity: Date) async throws {
        guard offlineUid == nil, let col = col("night_events") else { return }
        try await col.document(eventId).updateData(["active_at": lastActivity.timeIntervalSince1970 * 1000])
    }

    /// The nights the server ended for being idle (`ended_by: "idle"`).
    nonisolated static func idleEndedIds(_ docs: [(id: String, data: [String: Any])]) -> Set<String> {
        Set(docs.compactMap { $0.data["ended_by"] as? String == "idle" ? $0.id : nil })
    }

    /// Full replace (no merge) so removed keys such as a stale `ended_at` cannot linger.
    /// An ended night is also copied, in the same batch, to
    /// `shared_nights/{uid}/ended/{startedAtMs}`: the main doc is overwritten when the
    /// next night starts, and the copy keeps the ended night (and its photos) on
    /// friends' feeds for its full 24 h.
    func writeSharedNight(_ night: SharedNight) async throws {
        guard let uid = currentUserId() else { return }
        let main = db.collection("shared_nights").document(uid)
        let data = FirestoreValues.encoded(night.firestoreData())
        let batch = db.batch()
        batch.setData(data, forDocument: main)
        if night.endedAt != nil {
            batch.setData(data, forDocument: endedSharedNight(uid: uid, startedAtMs: night.startedAtMs))
        }
        try await batch.commit()
    }

    /// Deletes the shared night and, when its start is known, that night's ended copy.
    /// Earlier nights' copies stay on friends' feeds until they expire.
    func deleteSharedNight(startedAt: Date?) async throws {
        guard let uid = currentUserId() else { return }
        let batch = db.batch()
        batch.deleteDocument(db.collection("shared_nights").document(uid))
        if let startedAt {
            batch.deleteDocument(endedSharedNight(uid: uid, startedAtMs: SharedNight.startMs(ofLocalNight: startedAt)))
        }
        try await batch.commit()
    }

    /// Writes only an ended night's copy (full replace, so idempotent), never the main
    /// doc. An open night has no copy.
    func writeEndedSharedNight(_ night: SharedNight) async throws {
        guard let uid = currentUserId(), night.endedAt != nil else { return }
        try await endedSharedNight(uid: uid, startedAtMs: night.startedAtMs).setData(FirestoreValues.encoded(night.firestoreData()))
    }

    /// Takes one earlier night's ended copy off friends' feeds (that night was deleted or
    /// made incognito after a newer night replaced it in the main doc).
    func deleteEndedSharedNight(startedAt: Date) async throws {
        guard let uid = currentUserId() else { return }
        try await endedSharedNight(uid: uid, startedAtMs: SharedNight.startMs(ofLocalNight: startedAt)).delete()
    }

    private func endedSharedNight(uid: String, startedAtMs: Int64) -> DocumentReference {
        db.collection("shared_nights").document(uid).collection("ended").document(String(startedAtMs))
    }

    // MARK: - Profile stats

    /// When this account was created: the stats card's "member since". Nil signed out.
    func accountCreationDate() -> Date? {
        auth.currentUser?.metadata.creationDate
    }

    /// `profile_stats/{uid}`, which only the owner and their friends can read. Full
    /// replace (no merge): the rules allow exactly the stats keys, and a favorite drink
    /// that is gone must not linger from an earlier write. `uid` is the account the stats
    /// were computed for; nothing is written once another account (or none) is signed in.
    func writeProfileStats(_ stats: ProfileStats, uid: String) async throws {
        guard currentUserId() == uid else { return }
        try await db.collection("profile_stats").document(uid).setData(stats.firestoreData)
    }

    /// Skipped, like the write, once `uid` is no longer the signed-in account.
    func deleteProfileStats(uid: String) async throws {
        guard currentUserId() == uid else { return }
        try await db.collection("profile_stats").document(uid).delete()
    }

    /// Someone's stats card, read once for their profile screen. Nil when there is no
    /// doc (sharing off, or a build without stats) or it doesn't parse. Only the owner
    /// and their friends may read it, so a denied read (not friends, or no longer) is
    /// nil too, not an error.
    func fetchProfileStats(uid: String) async throws -> ProfileStats? {
        do {
            let snap = try await db.collection("profile_stats").document(uid).getDocument()
            return snap.data().flatMap { ProfileStats(firestore: $0) }
        } catch let error as NSError
            where error.domain == FirestoreErrorDomain
               && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            return nil
        }
    }

    /// Someone's `public_profiles` card (any signed-in user may read it), read again
    /// when their profile screen opens or is pulled to refresh. Nil when there is none.
    func fetchPublicProfile(uid: String) async throws -> FriendProfile? {
        let snap = try await db.collection("public_profiles").document(uid).getDocument()
        return snap.data().flatMap { FriendProfile.parse($0, uid: uid) }
    }

    // MARK: - Notification switches

    /// `notification_prefs/{uid}`: which social pushes the server sends me. A missing
    /// doc or key means on.
    func notificationPrefs() async throws -> NotificationPrefs {
        guard offlineUid == nil, let uid = currentUserId() else { return .allOn }
        let data = try await db.collection("notification_prefs").document(uid).getDocument().data() ?? [:]
        return NotificationPrefs(data: data)
    }

    /// `key` is "reactions", "comments", "replies", "friend_nights" or "app_news";
    /// the rules reject anything else.
    func setNotificationPref(_ key: String, on: Bool) async throws {
        guard offlineUid == nil, let uid = currentUserId() else { return }
        try await db.collection("notification_prefs").document(uid).setData([key: on], merge: true)
    }

    /// The night and its drinks, in one batch: drinks left behind stayed in the account and
    /// came down with every pull.
    func deleteEvent(_ id: String) async throws {
        guard let nights = col("night_events"), let drinks = col("drink_entries") else { return }
        let batch = db.batch()
        for drink in try await drinks.whereField("event_id", isEqualTo: id).getDocuments().documents {
            batch.deleteDocument(drink.reference)
        }
        batch.deleteDocument(nights.document(id))
        try await batch.commit()
    }

    func pushEntry(_ entry: DrinkEntry) async throws {
        guard let col = col("drink_entries") else { return }
        var data: [String: Any] = [
            "event_id":      entry.eventId,
            "drink_type_id": entry.drinkTypeId,
            "timestamp_ms":  entry.timestamp.timeIntervalSince1970 * 1000,
            "quantity":      entry.quantity
        ]
        // An emptied field is deleted there, as in `pushEvent`: a cleared ABV would otherwise
        // come back with the next pull and change the night's BAC.
        data["comment"]            = Self.orDelete(entry.comment)
        data["volume_override_ml"] = Self.orDelete(entry.volumeOverrideMl)
        data["abv_override"]       = Self.orDelete(entry.abvOverride)
        try await col.document(entry.id).setData(data, merge: true)
    }

    func deleteEntry(_ id: String) async throws {
        try await col("drink_entries")?.document(id).delete()
    }

    func pushDrinkType(_ dt: DrinkType) async throws {
        guard let col = col("drink_types") else { return }
        var data: [String: Any] = [
            "name":                dt.name,
            "alcohol_percent":     dt.defaultAbv,
            "volume_ml":           dt.defaultVolumeMl,
            "calories_per_serving": dt.caloriesPerServing,
            "is_preset":           dt.isPreset,
            "icon":                dt.icon
        ]
        if let c = dt.colorHex                          { data["color_hex"]                  = c }
        if let d = dt.defaultDrinkingDurationMinutes    { data["drinking_duration_minutes"]  = d }
        try await col.document(dt.id).setData(data, merge: true)
    }

    func deleteDrinkType(_ id: String) async throws {
        try await col("drink_types")?.document(id).delete()
    }

    /// `share_stats_with_friends` is only sent when false, or when the user just turned
    /// it on (`explicitShareStats`), like `incognito` in `pushEvent`. Ordinary pushes run
    /// before the pull is merged (every launch and foreground, a profile the cloud doesn't
    /// have yet), and Firestore lays pending writes over what the pull reads, so a stale
    /// or default "on" sent there would overwrite the account's off and republish the
    /// stats. A missing key reads as on.
    func pushProfile(_ profile: UserProfile, explicitShareStats: Bool = false) async throws {
        guard let uid = currentUserId() else { return }
        var data = Self.profilePayload(profile, explicitShareStats: explicitShareStats)
        let photoIntents = ProfilePhotoKeys.intents(showBAC: profile.showBACOnPhotos, noticeSeen: profile.photoPostsNoticeSeen)
        for (key, intent) in photoIntents {
            switch intent {
            case .set(let value): data[key] = value
            case .delete: data[key] = FieldValue.delete()
            }
        }
        let doc = db.collection("users").document(uid).collection("profiles").document(uid)
        do {
            try await doc.setData(data, merge: true)
        } catch let error as NSError where error.domain == FirestoreErrorDomain
            && error.code == FirestoreErrorCode.permissionDenied.rawValue && data["birth_year"] != nil {
            // Rules from before `birth_year` (a build ahead of the backend deploy) reject the
            // whole write: it goes again without it.
            data["birth_year"] = nil
            try await doc.setData(data, merge: true)
        }
    }

    /// The fields `pushProfile` merges into `users/{uid}/profiles/{uid}`. Pure, but on the
    /// main actor rather than nonisolated: `UserProfile` is main-actor isolated by
    /// default, as `SharedNight.build` is for the night's models.
    static func profilePayload(
        _ profile: UserProfile, explicitShareStats: Bool, now: Date = Date()
    ) -> [String: Any] {
        let currentYear = Calendar.current.component(.year, from: now)
        var data: [String: Any] = [
            "weight_kg":           profile.weightKg,
            "sex":                 profile.sex.rawValue,
            "onboarding_complete": profile.onboardingComplete
        ]
        if let h = profile.heightCm             { data["height_cm"]              = h }
        if let b = profile.birthYear            { data["age"]                    = currentYear - b }
        // Exact, as `age` alone drifts a year every year; `age` stays for older builds.
        if let b = profile.birthYear            { data["birth_year"]             = b }
        if let d = profile.disclaimerAcceptedAt { data["disclaimer_accepted_at"] = d.timeIntervalSince1970 * 1000 }
        if let c = profile.countryCode                           { data["country_code"]                       = c }
        if let d = profile.countryDetectionLastDismissedCode     { data["country_detection_last_dismissed"]   = d }
        data["country_detection_disabled"] = profile.countryDetectionDisabled
        data["favorite_drink_ids"] = profile.favoriteDrinkIds
        data["ai_reports_enabled"] = profile.aiReportsEnabled == true
        data["incognito_by_default"] = profile.incognitoByDefault
        if !profile.shareStatsWithFriends || explicitShareStats {
            data["share_stats_with_friends"] = profile.shareStatsWithFriends
        }
        return data
    }

    func pushChallenge(_ challenge: Challenge) async throws {
        guard let col = col("challenges") else { return }
        let data: [String: Any] = [
            "type":       challenge.type.rawValue,
            "target":     challenge.target,
            "start_date": challenge.startDate.timeIntervalSince1970 * 1000,
            "end_date":   challenge.endDate.timeIntervalSince1970 * 1000,
            "created_at": challenge.createdAt.timeIntervalSince1970 * 1000,
            "completed":  challenge.completed
        ]
        try await col.document(challenge.id).setData(data, merge: true)
    }

    func deleteChallenge(_ id: String) async throws {
        try await col("challenges")?.document(id).delete()
    }

    // MARK: - Pull

    struct PulledData {
        var events: [NightEvent]
        var entries: [DrinkEntry]
        var drinkTypes: [DrinkType]
        var challenges: [Challenge]
        var profile: UserProfile?
        var coachReports: [CoachReport]
        /// True only when the night_events read came from the server (signed in, no error,
        /// not served from the offline cache). A failed or cached read says nothing
        /// reliable about what another device did to incognito.
        var succeeded: Bool = false
        /// True only when the server itself says the account has no profile document:
        /// not when the read failed, and not from the offline cache.
        var profileMissing: Bool = false
        /// `CloudLedger.writeCount` when the read started: a record written here after it
        /// keeps this phone's copy (`CloudLedger.isBusy`).
        var writeFence: Int? = nil
        /// Nights the server ended after 7 quiet hours (`idleEndedIds`).
        var idleEndedIds: Set<String> = []
        /// The id of every night and drink document, read from the server (nil when the read
        /// failed or came from the offline cache): what is missing was deleted.
        var eventIds: Set<String>? = nil
        var entryIds: Set<String>? = nil
        /// The profile holds `birth_year`. Without it, its birth year is worked out from `age`
        /// and may be a year or more off: this phone's own wins (`ProfileStore.mergeAccountCopy`).
        var profileHasBirthYear: Bool = true
        /// Each night's water and food, by night; a night an older app wrote has none here.
        var nightLogs: [String: CloudNightLogs] = [:]
    }

    func pullUserData() async -> PulledData {
        guard let uid = currentUserId() else {
            return PulledData(events: [], entries: [], drinkTypes: [], challenges: [], profile: nil, coachReports: [])
        }
        let currentYear = Calendar.current.component(.year, from: Date())

        let eDocs   = try? await col("night_events")?.getDocuments()
        let entDocs = try? await col("drink_entries")?.getDocuments()
        let tDocs   = try? await col("drink_types")?.getDocuments()
        let cDocs   = try? await col("challenges")?.getDocuments()
        let crDocs  = try? await db.collection("users").document(uid)
            .collection("ai_coach_reports").getDocuments()
        let pDoc    = try? await db.collection("users").document(uid)
            .collection("profiles").document(uid).getDocument()

        let events: [NightEvent] = eDocs?.documents.compactMap { doc in
            let d = doc.data()
            guard let startMs = d["started_at"] as? Double else { return nil }
            return NightEvent(
                id: doc.documentID, userId: uid,
                name: d["name"] as? String,
                startTime: Date(timeIntervalSince1970: startMs / 1000),
                endTime: (d["ended_at"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) },
                drivingMode: d["driving_mode"] as? Bool ?? false,
                bacLimit: d["bac_limit"] as? Double,
                targetBAC: d["target_bac"] as? Double,
                notes: d["notes"] as? String,
                aiReport: d["ai_report"] as? String,
                createdAt: (d["created_at"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
                    ?? Date(timeIntervalSince1970: startMs / 1000),
                stomachState: (d["stomach_state"] as? String).flatMap(StomachState.init(rawValue:)),
                stomachStateTimestamp: (d["stomach_at"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) },
                incognito: d["incognito"] as? Bool
            )
        } ?? []
        let nightLogs = eDocs?.documents.reduce(into: [String: CloudNightLogs]()) { logs, doc in
            logs[doc.documentID] = Self.nightLogs(doc.data(), eventId: doc.documentID)
        } ?? [:]

        let entries: [DrinkEntry] = entDocs?.documents.compactMap { doc in
            let d = doc.data()
            guard let eventId  = d["event_id"] as? String,
                  let typeId   = d["drink_type_id"] as? String,
                  let tsMs     = d["timestamp_ms"] as? Double,
                  let qty      = d["quantity"] as? Int else { return nil }
            return DrinkEntry(
                id: doc.documentID, eventId: eventId, drinkTypeId: typeId,
                timestamp: Date(timeIntervalSince1970: tsMs / 1000),
                quantity: qty,
                comment: d["comment"] as? String,
                volumeOverrideMl: d["volume_override_ml"] as? Double,
                abvOverride: d["abv_override"] as? Double
            )
        } ?? []

        let drinkTypes: [DrinkType] = tDocs?.documents.compactMap { doc in
            let d = doc.data()
            guard let name = d["name"] as? String,
                  let abv  = d["alcohol_percent"] as? Double,
                  let vol  = d["volume_ml"] as? Double else { return nil }
            return DrinkType(
                id: doc.documentID, name: name,
                defaultVolumeMl: vol, defaultAbv: abv,
                caloriesPerServing: d["calories_per_serving"] as? Double ?? 0,
                isPreset: d["is_preset"] as? Bool ?? false,
                icon: d["icon"] as? String ?? "",
                colorHex: d["color_hex"] as? String,
                defaultDrinkingDurationMinutes: d["drinking_duration_minutes"] as? Int
            )
        } ?? []

        let challenges: [Challenge] = cDocs?.documents.compactMap { doc in
            let d = doc.data()
            guard let typeStr   = d["type"] as? String,
                  let type      = ChallengeType(rawValue: typeStr),
                  let target    = d["target"] as? Double,
                  let startMs   = d["start_date"] as? Double,
                  let endMs     = d["end_date"] as? Double,
                  let createdMs = d["created_at"] as? Double else { return nil }
            return Challenge(
                id: doc.documentID, type: type, target: target,
                startDate: Date(timeIntervalSince1970: startMs / 1000),
                endDate: Date(timeIntervalSince1970: endMs / 1000),
                createdAt: Date(timeIntervalSince1970: createdMs / 1000),
                completed: d["completed"] as? Bool ?? false
            )
        } ?? []

        var profile: UserProfile? = nil
        // A copy from the phone's cache may be older than an edit made here: only the server's.
        var profileHasBirthYear = false
        if let pDoc, pDoc.exists, !pDoc.metadata.isFromCache, let d = pDoc.data() {
            var up = UserProfile()
            if let s = d["sex"] as? String, let sex = Sex(rawValue: s) { up.sex = sex }
            if let w = d["weight_kg"] as? Double { up.weightKg = w }
            up.heightCm  = d["height_cm"] as? Double
            profileHasBirthYear = d["birth_year"] is Int
            up.birthYear = d["birth_year"] as? Int ?? (d["age"] as? Int).map { currentYear - $0 }
            up.onboardingComplete = d["onboarding_complete"] as? Bool ?? false
            if let ts  = d["disclaimer_accepted_at"] as? Double  { up.disclaimerAcceptedAt = Date(timeIntervalSince1970: ts / 1000) }
            up.countryCode = d["country_code"] as? String
            up.countryDetectionLastDismissedCode = d["country_detection_last_dismissed"] as? String
            up.countryDetectionDisabled = d["country_detection_disabled"] as? Bool ?? false
            up.favoriteDrinkIds = d["favorite_drink_ids"] as? [String] ?? []
            up.aiReportsEnabled = d["ai_reports_enabled"] as? Bool
            up.incognitoByDefault = d["incognito_by_default"] as? Bool ?? false
            // Missing in docs from builds before the switch synced: on, the default.
            up.shareStatsWithFriends = d["share_stats_with_friends"] as? Bool ?? true
            let photoKeys = ProfilePhotoKeys.decode(from: d)
            up.showBACOnPhotos = photoKeys.showBAC
            up.photoPostsNoticeSeen = photoKeys.noticeSeen
            profile = up
        }

        let coachReports: [CoachReport] = crDocs?.documents.compactMap { doc -> CoachReport? in
            let d = doc.data()
            guard let typeStr   = d["type"] as? String,
                  let type      = ReportType(rawValue: typeStr),
                  let startMs   = d["period_start"] as? Double,
                  let endMs     = d["period_end"] as? Double,
                  let createdMs = d["created_at"] as? Double else { return nil }
            return CoachReport(
                id: doc.documentID,
                type: type,
                periodStart: Date(timeIntervalSince1970: startMs / 1000),
                periodEnd: Date(timeIntervalSince1970: endMs / 1000),
                report: d["report"] as? String,
                createdAt: Date(timeIntervalSince1970: createdMs / 1000),
                eventAId: d["event_a_id"] as? String,
                eventBId: d["event_b_id"] as? String
            )
        } ?? []

        return PulledData(events: events, entries: entries, drinkTypes: drinkTypes,
                          challenges: challenges, profile: profile, coachReports: coachReports,
                          succeeded: eDocs.map { !$0.metadata.isFromCache } ?? false,
                          profileMissing: pDoc.map { !$0.exists && !$0.metadata.isFromCache } ?? false,
                          idleEndedIds: Self.idleEndedIds(eDocs?.documents.map { (id: $0.documentID, data: $0.data()) } ?? []),
                          eventIds: Self.serverIds(eDocs), entryIds: Self.serverIds(entDocs),
                          profileHasBirthYear: profileHasBirthYear, nightLogs: nightLogs)
    }

    /// Every document id of a server read; nil for a failed or cached one.
    private static func serverIds(_ snapshot: QuerySnapshot?) -> Set<String>? {
        guard let snapshot, !snapshot.metadata.isFromCache else { return nil }
        return Set(snapshot.documents.map(\.documentID))
    }

    // MARK: - AI Coach Report (Firestore trigger)

    func requestCoachReport(reportId: String, data: [String: Any]) async throws {
        try await requestReport(kind: data["type"] as? String ?? "", id: reportId,
                                payload: data["request_data"] as? [String: Any] ?? [:], metadata: data)
    }

    /// A night's old recovery brief, or nil while its doc still has a `status` (pending).
    func fetchRecoveryBrief(eventId: String) async -> String? {
        guard let uid = currentUserId() else { return nil }
        let doc = try? await db.collection("users").document(uid)
            .collection("night_recoveries").document(eventId).getDocument()
        guard let d = doc?.data(), d["status"] == nil else { return nil }
        return d["report"] as? String
    }

    // MARK: - Morning recovery plan

    /// Asks for a night's morning plan. The answer is the plan (with the free
    /// plans left, nil for Pro), or `pending` while another request for the
    /// same night is still being built. Server refusals throw with the
    /// callable's status (see `MorningCheckIn.outcome`).
    func requestMorningPlan(eventId: String, payload: [String: Any]) async throws
        -> (record: MorningRecord?, pending: Bool, remaining: Int?) {
        let result = try await requestReport(kind: "morning", id: eventId, payload: payload)
        return try MorningCheckIn.response(from: result, eventId: eventId)
    }

    /// The stored plan doc (`night_recoveries/{eventId}`, `type: "morning"`),
    /// or nil when it isn't there yet, is an old recovery brief, or can't be
    /// read.
    func fetchMorningPlan(eventId: String) async -> MorningRecord? {
        guard let uid = currentUserId() else { return nil }
        let doc = try? await db.collection("users").document(uid)
            .collection("night_recoveries").document(eventId).getDocument()
        guard let d = doc?.data() else { return nil }
        return MorningCheckIn.restoredPlan(eventId: eventId, doc: d)
    }

    /// This account's morning plans created since `since`, for a phone that
    /// doesn't have them yet (a reinstall or a new device). The query is a
    /// single-field range on `created_at`, so it needs no composite index;
    /// old recovery briefs in the same collection are dropped here, the way
    /// the server does. Empty when `uid` isn't signed in or the read fails.
    func pullMorningPlans(uid: String, since: Date) async -> [MorningRecord] {
        guard currentUserId() == uid else { return [] }
        let snap = try? await db.collection("users").document(uid)
            .collection("night_recoveries")
            .whereField("created_at", isGreaterThanOrEqualTo: since.timeIntervalSince1970 * 1000)
            .getDocuments()
        return snap?.documents.compactMap { doc in
            MorningCheckIn.restoredPlan(eventId: doc.documentID, doc: doc.data())
        } ?? []
    }

    /// Deletes a night's `night_recoveries/{eventId}` doc with the night: a
    /// morning plan holds that morning's symptoms. The rules let the owner
    /// delete it; a missing doc is not an error.
    func deleteNightRecovery(eventId: String) async throws {
        try await col("night_recoveries")?.document(eventId).delete()
    }

    func deleteCoachReport(reportId: String) async throws {
        guard let uid = currentUserId() else { return }
        try await db.collection("users").document(uid)
            .collection("ai_coach_reports").document(reportId).delete()
    }

    func fetchCoachReport(reportId: String) async -> String? {
        guard let uid = currentUserId() else { return nil }
        let doc = try? await db.collection("users").document(uid)
            .collection("ai_coach_reports").document(reportId).getDocument()
        return doc?.data()?["report"] as? String
    }

    // MARK: - Lock-screen live BAC

    /// Hands the server the lock screen's push token and this night's projected
    /// BAC curve so it can keep the number current while the app is asleep. A nil
    /// token or empty curve tells it to stop. Returns false on any failure; the
    /// lock screen then simply updates only when the app runs.
    func syncLiveActivity(token: String?, template: Any?, samples: [[String: Any]]) async -> Bool {
        guard offlineUid == nil, auth.currentUser != nil else { return false }
        var data: [String: Any] = ["samples": samples]
        #if DEBUG
        data["environment"] = "sandbox"
        #else
        data["environment"] = "production"
        #endif
        if let token { data["token"] = token }
        if let template { data["template"] = template }
        do {
            _ = try await callFunction("syncLiveActivity", data: data)
            return true
        } catch {
            #if DEBUG
            print("[LiveActivity] push sync failed: \(error.localizedDescription)")
            #endif
            return false
        }
    }

    @discardableResult
    private func requestReport(kind: String, id: String, payload: [String: Any],
                               metadata: [String: Any] = [:]) async throws -> [String: Any] {
        guard DataStore.shared.loadUserProfile().aiReportsEnabled == true else {
            throw NSError(domain: "FirebaseManager", code: 403,
                          userInfo: [NSLocalizedDescriptionKey: "Enable AI reports in Settings before sharing data with Anthropic."])
        }
        var data: [String: Any] = ["kind": kind, "id": id, "payload": payload]
        data["metadata"] = metadata.filter { ["period_start", "period_end", "event_a_id", "event_b_id"].contains($0.key) }
        monitoring.event(.reportRequested(kind: kind))
        return try await callFunction("requestReport", data: data)
    }

    /// Fill a new drink's numbers from a free-text description.
    ///
    /// Gated on the same consent as the reports: the query is the user's own
    /// text and it goes to Anthropic, which is exactly what that toggle is
    /// about.
    func lookupDrink(query: String) async throws -> (result: DrinkLookupResult, remaining: Int?) {
        guard DataStore.shared.loadUserProfile().aiReportsEnabled == true else {
            throw NSError(domain: "FirebaseManager", code: 403,
                          userInfo: [NSLocalizedDescriptionKey: "Enable AI features in Settings before sharing data with Anthropic."])
        }
        let data: [String: Any] = ["query": try DrinkLookup.normalizedQuery(query)]
        let payload = try await callFunction("lookupDrink", data: data)
        return try DrinkLookup.parse(payload)
    }

    // MARK: - Recovery photo review (admin)

    /// Library photos awaiting review, newest first, at most 50. The server
    /// answers `permission-denied` unless this uid is in its `ADMIN_UIDS`.
    func listPendingPhotos() async throws -> [PendingPhoto] {
        let result = try await callFunction("listPendingPhotos", data: [:])
        return PendingPhoto.list(from: result)
    }

    /// Approves, rejects or regenerates one library photo. A regeneration
    /// waits for the new photo (up to about two minutes) and returns what it
    /// left; a failed photo comes back as `photoStatus: "failed"`, not as an
    /// error. Nil for approve and reject.
    @discardableResult
    func reviewPhoto(id: String, action: PhotoReviewAction) async throws -> PhotoRegeneration? {
        let result = try await callFunction("reviewPhoto", data: ["itemId": id, "action": action.rawValue])
        guard action == .regenerate else { return nil }
        return PhotoRegeneration(result: result)
    }

    /// `idToken` lets a caller supply one it obtained earlier.
    ///
    /// Deleting an Apple account has to revoke Apple's authorisation, and
    /// revoking kills the refresh token — so asking for a fresh ID token here
    /// afterwards fails and the request never leaves the phone. `deleteAccount`
    /// takes its token before revoking and hands it over.
    ///
    /// The cached ID token is used by default: Firebase refreshes one that is
    /// expired or about to expire on its own, and forcing a refresh cost a
    /// network round trip before every call. No callable reads token claims
    /// (they read only the uid; `deleteAccount` reads `auth_time` from the
    /// token it is handed), so pass `forcingTokenRefresh: true` only for a
    /// call that needs claims minted after a sign-in or link.
    ///
    /// Every backend call goes through here, and so does every failure report: an event
    /// and a non-fatal named after the function, with its code (`shouldReportCallFailure`).
    private func callFunction(
        _ name: String, data: [String: Any], idToken: String? = nil,
        forcingTokenRefresh: Bool = false
    ) async throws -> [String: Any] {
        do {
            return try await performCall(name, data: data, idToken: idToken,
                                         forcingTokenRefresh: forcingTokenRefresh)
        } catch {
            if Self.shouldReportCallFailure(function: name, data: data, error: error) {
                monitoring.event(Self.callFailedEvent(function: name, error: error))
                monitoring.error(error, where: "backend.\(name)")
            }
            throw error
        }
    }

    /// Not the camera's warm-up, which would drown the real failures, nor a call the app
    /// itself gave up on, nor one made with the phone offline: nobody can fix those.
    nonisolated static func shouldReportCallFailure(function: String, data: [String: Any], error: Error) -> Bool {
        if function == "postNightPhoto", data["warm"] != nil { return false }
        if error is CancellationError { return false }
        let error = error as NSError
        guard error.domain == NSURLErrorDomain else { return true }
        return error.code != NSURLErrorCancelled && error.code != NSURLErrorNotConnectedToInternet
    }

    /// The callable's own code when it gave one ("INTERNAL"), else the error's domain and
    /// code; the HTTP status for our own errors, 0 for the others.
    nonisolated static func callFailedEvent(function: String, error: Error) -> MonitoringEvent {
        let nsError = error as NSError
        return .backendCallFailed(
            function: function,
            code: nsError.userInfo[callableStatusKey] as? String ?? MonitoringPrivacy.code(of: error),
            status: nsError.domain == "FirebaseManager" ? nsError.code : 0)
    }

    private func performCall(
        _ name: String, data: [String: Any], idToken: String?,
        forcingTokenRefresh: Bool
    ) async throws -> [String: Any] {
        guard let project = appCheck.projectID,
              let url = URL(string: "https://us-central1-\(project).cloudfunctions.net/\(name)") else {
            throw NSError(domain: "FirebaseManager", code: 500,
                          userInfo: [NSLocalizedDescriptionKey: "This build is misconfigured. Please reinstall the app."])
        }
        let token: String
        if let idToken {
            token = idToken
        } else {
            guard let user = auth.currentUser else {
                throw NSError(domain: "FirebaseManager", code: 401,
                              userInfo: [NSLocalizedDescriptionKey: "Please sign in and try again."])
            }
            token = try await user.getIDToken(forcingRefresh: forcingTokenRefresh)
        }
        let appCheckHeader = try await appCheckToken()
        var request = URLRequest(url: url, timeoutInterval: 130)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(appCheckHeader, forHTTPHeaderField: "X-Firebase-AppCheck")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["data": data])
        let (body, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // A function that is missing or not deployed answers with an HTML error
        // page rather than a callable envelope, so parsing must not be the thing
        // that fails: URLError reached the user as the catch-all "Something went
        // wrong. Please try again." and threw away the status code with it.
        let envelope = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if let error = envelope?["error"] as? [String: Any] {
            var info: [String: Any] = [NSLocalizedDescriptionKey: error["message"] as? String ?? "Please try again."]
            // The callable's own code ("NOT_FOUND", "PERMISSION_DENIED", ...), so callers
            // can tell an application answer from a missing function (also a 404).
            if let code = error["status"] as? String { info[Self.callableStatusKey] = code }
            throw NSError(domain: "FirebaseManager", code: status, userInfo: info)
        }
        guard (200..<300).contains(status),
              let result = (envelope?["result"] ?? envelope?["data"]) as? [String: Any] else {
            throw NSError(domain: "FirebaseManager", code: status,
                          userInfo: [NSLocalizedDescriptionKey: Self.serverErrorMessage(function: name, status: status)])
        }
        return result
    }

    nonisolated static let callableStatusKey = "FirebaseCallableStatus"

    /// True when a callable said the night is gone or not ours to see: `not-found` or
    /// `permission-denied` from the function itself (never a network failure or an
    /// undeployed function).
    nonisolated static func isNightUnavailable(_ error: Error) -> Bool {
        let code = (error as NSError).userInfo[callableStatusKey] as? String
        return code == "NOT_FOUND" || code == "PERMISSION_DENIED"
    }

    /// Shown when App Attest cannot vouch for this installation. It names App
    /// Check on purpose: this failure happens before the request is sent, so it
    /// leaves nothing in the server logs, and as the catch-all "Something went
    /// wrong" it was indistinguishable from a wrong password.
    nonisolated static let appCheckFailureMessage =
        "This app installation could not be verified (App Check). Please try again later."

    /// App Attest runs locally, so an app that is not registered for App Check
    /// in this Firebase project fails here rather than at the server.
    private func appCheckToken() async throws -> String {
        do {
            return try await appCheck.token()
        } catch {
            throw NSError(domain: "FirebaseManager", code: 419,
                          userInfo: [NSLocalizedDescriptionKey: Self.appCheckFailureMessage])
        }
    }

    /// Message for a response that carried no callable error envelope. These are
    /// infrastructure answers rather than application errors, so the status code
    /// is the only thing that tells them apart.
    nonisolated static func serverErrorMessage(function: String, status: Int) -> String {
        switch status {
        case 404:
            return "\(function) is not available on the server. This build's backend has not been deployed."
        case 401, 403:
            return "The server rejected this request. Please sign in again and try again."
        case 500..<600:
            return "The server could not complete this request. Please try again in a moment."
        default:
            return "Unexpected server response (\(status)). Please try again."
        }
    }

    // MARK: - Account deletion

    enum AccountDeletionResult { case deleted, cancelled, needsPassword, failed(String) }

    /// The backend only accepts a delete whose ID token was minted in the last
    /// five minutes, so every provider has to re-authenticate first. Apple and
    /// Google can do that interactively; a password account cannot without the
    /// password, so the caller has to collect it and call again.
    nonisolated static func requiresPasswordReauth(providerIDs: [String]) -> Bool {
        if providerIDs.contains("apple.com") || providerIDs.contains("google.com") { return false }
        return providerIDs.contains("password")
    }

    func deleteAccount(password: String? = nil) async -> AccountDeletionResult {
        guard offlineUid == nil else { return .cancelled }
        guard let user = auth.currentUser else { return .failed("Not signed in") }
        if password == nil,
           Self.requiresPasswordReauth(providerIDs: user.providerData.map(\.providerID)) {
            return .needsPassword
        }
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        do {
            // Firebase requires recent auth for account deletion — re-authenticate first.
            let appleAuthorizationCode = try await reauthenticate(user: user, password: password)

            // Take the token now, while the session is still whole. Revoking
            // Apple's authorisation below invalidates the refresh token, and
            // the callable cannot mint a new one after that.
            let idToken = try await user.getIDToken(forcingRefresh: true)

            // Apple requires the authorisation to be revoked when the account
            // goes. This used to happen inside `reauthenticate`, before the
            // call below — which is why deleting an Apple account never reached
            // the backend at all, while Google, having no revoke step, worked.
            if let appleAuthorizationCode {
                do {
                    try await auth.revokeToken(withAuthorizationCode: appleAuthorizationCode)
                } catch {
                    // Losing the revoke is bad, losing the account deletion is
                    // worse. Keep going and leave a trace.
                    recordUnclassifiedAuthError(error as NSError)
                }
            }

            let result = try await callFunction("deleteAccount", data: [:], idToken: idToken)
            guard result["deleted"] as? Bool == true else { return .failed("Deletion did not complete. Please try again.") }
            // The saved contacts check (matched profiles and numbers), the
            // Invited marks and the answered phone prompt go with the account.
            // A plain sign-out keeps them: signing back in the same day must
            // not spend another check.
            ContactMatchCache.clear(uid: user.uid)
            Invite.clear(uid: user.uid)
            PhonePrompt.clear(uid: user.uid)
            // So do this phone's night photos, with their stories. The sign-out
            // below keeps them, for an account that comes back; this one will not.
            DataStore.shared.deleteNightMedia()
            await signOut(unregisterPush: false)
            return .deleted
        } catch let error as NSError
            where error.domain == ASAuthorizationError.errorDomain
               && error.code == ASAuthorizationError.canceled.rawValue {
            return .cancelled
        } catch let error as NSError where error.domain == kGIDSignInErrorDomain && error.code == -5 {
            return .cancelled
        } catch {
            return .failed(friendlyAuthError(error))
        }
    }

    // Switches on the whole provider set, not providerData.first: a password
    // account that later linked Google has both, and picking the wrong one
    // decides whether the user gets an interactive prompt or a password field.
    // Every failure path here throws — a silent `return` left auth_time stale
    // and the backend then refused the delete with advice the user could not
    // act on from that screen. A linked phone number ("phone") is never the
    // re-auth method: only the sign-in providers below are matched.
    /// Returns Apple's authorisation code when the account is an Apple one, for
    /// the caller to revoke **after** the account has actually been deleted.
    /// Revoking here would cut the session out from under the request that does
    /// the deleting.
    @discardableResult
    private func reauthenticate(user: FirebaseAuth.User, password: String?) async throws -> String? {
        let providerIDs = user.providerData.map(\.providerID)
        // Everything below opens a system sheet, and the caller is a button
        // inside a confirmation dialog that is still dismissing when the action
        // fires. See `presentationAnchor()`.
        let anchor = try await Self.presentationAnchor()
        if providerIDs.contains("apple.com") {
            let credential = try await AppleSignInCoordinator.shared.signIn()
            try await user.reauthenticate(with: credential)
            guard let code = AppleSignInCoordinator.shared.authorizationCode else {
                throw NSError(domain: "FirebaseManager", code: 400,
                              userInfo: [NSLocalizedDescriptionKey: "Apple authorization did not complete. Please try again."])
            }
            return code
        } else if providerIDs.contains("google.com") {
            try await user.reauthenticate(with: Self.googleCredential(presenting: anchor))
        } else if providerIDs.contains("password") {
            guard let email = user.email, let password, !password.isEmpty else {
                throw NSError(domain: "FirebaseManager", code: 401,
                              userInfo: [NSLocalizedDescriptionKey: "Please enter your password to delete your account."])
            }
            try await user.reauthenticate(
                with: EmailAuthProvider.credential(withEmail: email, password: password)
            )
        }
        return nil
    }

    // MARK: - Presentation

    /// Kept as a name the sign-in paths read well with. The logic itself lives
    /// in `PresentationAnchor`, which the share paths use too — they all
    /// had their own broken copy of this lookup.
    static func presentationAnchor() async throws -> UIViewController {
        try await PresentationAnchor.waitingForDismissal()
    }
}

// MARK: - Firebase error → user-friendly string

/// Tied to the SDK's own constant so the tests can name the domain without the
/// test target having to link GoogleSignIn — and so they keep matching reality
/// if Google ever changes it.
let googleSignInErrorDomain = kGIDSignInErrorDomain

func friendlyAuthError(_ error: Error) -> String {
    let nsError = error as NSError

    // Errors we raise ourselves carry a description written for the user.
    // `PresentationAnchor` is in this list because moving that lookup out of
    // this file in #11 quietly took its message with it: a failure to find a
    // window started reading as the catch-all below again.
    if ["FirebaseManager", "PresentationAnchor", "AppleSignIn"].contains(nsError.domain) {
        return nsError.localizedDescription
    }

    // Google's own failures are not Firebase Auth codes, so they fell through
    // to the catch-all below. That is how a sign-in sheet that never opened
    // reached the user as "Something went wrong" with nothing to act on, and
    // nothing in Crashlytics to find it by either.
    if nsError.domain == googleSignInErrorDomain {
        recordUnclassifiedAuthError(nsError)
        return "Google sign-in could not be opened. Please try again."
    }

    // Firebase Auth error codes — stable across SDK versions
    switch nsError.code {
    case 17009, 17004: return "Incorrect email or password."
    case 17011:        return "No account found with that email."
    case 17007:        return "That email is already registered. Try signing in."
    case 17026:        return "Password must be at least 6 characters."
    case 17008:        return "Please enter a valid email address."
    case 17020:        return "Connection error. Check your internet and try again."
    case 17010:        return "Too many attempts. Please wait a moment and try again."
    case 17005:        return "This account has been disabled. Contact support."
    case 17014:        return "For security, please sign in again to continue."
    default:
        // Anything landing here is unclassified, so keep a copy. Without this
        // the only trace of a failure is a sentence the user cannot act on.
        recordUnclassifiedAuthError(nsError)
        return "Something went wrong. Please try again."
    }
}

/// A non-fatal: its domain and code, never its message.
private func recordUnclassifiedAuthError(_ error: NSError) {
    FirebaseManager.shared.monitoring.error(error, where: "auth.unclassified")
}

// MARK: - Social callables

extension FirebaseManager {
    @discardableResult
    func claimUsername(_ username: String) async throws -> String {
        let r = try await callFunction("claimUsername", data: ["username": username])
        return r["username"] as? String ?? username
    }

    /// Friends of your friends, most shared friends first.
    func suggestFriends() async throws -> [PersonSuggestion] {
        let r = try await callFunction("suggestFriends", data: [:])
        return (r["results"] as? [[String: Any]] ?? []).compactMap { row in
            guard let profile = Self.friendProfile(row) else { return nil }
            let count = (row["mutual_count"] as? NSNumber)?.intValue ?? 1
            return PersonSuggestion(
                profile: profile,
                reason: .mutualFriends(count: count, via: row["mutual_username"] as? String)
            )
        }
    }

    /// Which of these contact numbers (E.164) belong to people on TrackSip. The
    /// server matches and discards them; nothing is stored there. `profiles` are
    /// the matches with a Social profile; `onTrackSip` is every matched number,
    /// so the Invite list can leave those people out. Each call spends one of the
    /// account's two checks a day (`isContactCheckLimit` once they are used).
    func matchContacts(phones: [String]) async throws -> ContactMatchResult {
        let r = try await callFunction("matchContacts", data: ["phones": phones])
        let profiles = (r["results"] as? [[String: Any]] ?? []).compactMap { row in
            Self.friendProfile(row).map { profile in FriendProfileSnapshot(profile) }
        }
        let onTrackSip = Set(r["on_tracksip"] as? [String] ?? [])
        return ContactMatchResult(profiles: profiles, onTrackSip: onTrackSip)
    }

    /// True when `matchContacts` said this account has used its checks for the
    /// day (`resource-exhausted`). Its message is not for showing.
    nonisolated static func isContactCheckLimit(_ error: Error) -> Bool {
        ((error as NSError).userInfo[callableStatusKey] as? String) == "RESOURCE_EXHAUSTED"
    }

    /// One profile card from `searchUsers`, `suggestFriends` or `matchContacts`.
    nonisolated static func friendProfile(_ row: [String: Any]) -> FriendProfile? {
        FriendProfile.parse(row)
    }

    func searchUsers(query: String) async throws -> [FriendProfile] {
        let r = try await callFunction("searchUsers", data: ["query": query])
        let rows = r["results"] as? [[String: Any]] ?? []
        return rows.compactMap { Self.friendProfile($0) }
    }

    /// Sets my display name, or clears it when `name` is blank. The server trims
    /// and checks it; a rejected name throws with its message for the user
    /// ("Names can be up to 30 characters.", "Try a different name."). Returns
    /// the name as saved, nil when cleared.
    func setDisplayName(_ name: String) async throws -> String? {
        let r = try await callFunction("setDisplayName", data: ["name": name])
        return FriendProfile.displayName(r["name"])
    }

    /// Returns "requested" or "friends" (when they had already asked me).
    @discardableResult
    func sendFriendRequest(toUid: String) async throws -> String {
        let r = try await callFunction("sendFriendRequest", data: ["toUid": toUid])
        monitoring.event(.friendRequestSent)
        return r["status"] as? String ?? "requested"
    }

    func respondToFriendRequest(fromUid: String, accept: Bool) async throws {
        _ = try await callFunction("respondToFriendRequest", data: ["fromUid": fromUid, "accept": accept])
        if accept { monitoring.event(.friendRequestAccepted) }
    }

    /// What this app can do with a push beyond friend requests. "threads": it opens
    /// night reaction/comment pushes and has the switches for them. "nights": it has
    /// the switch for pushes about friends starting a night. "activity": it sets the
    /// app badge itself (0 at sign-out), so its pushes may carry `badge`, and it opens
    /// the activity row a push names. The server sends each kind only to tokens that
    /// registered it, so older builds get none.
    static let pushFeatures = ["threads", "nights", "photos", "activity"]

    /// This phone's APNs token, once iOS has handed it over this launch. Sent with
    /// `unregisterPushToken` so sign-out removes only this phone's token.
    private(set) static var lastPushToken: String?

    /// Best effort: a failed registration only means no request pushes until the next launch.
    func registerPushToken(_ token: String) async {
        Self.lastPushToken = token
        guard offlineUid == nil, auth.currentUser != nil else { return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        do {
            _ = try await callFunction("registerPushToken", data: [
                "token": token, "environment": environment, "features": Self.pushFeatures
            ])
        } catch {
            #if DEBUG
            print("[Push] token registration failed: \(error.localizedDescription)")
            #endif
        }
    }

    /// Best effort, before sign-out: the server forgets this phone's push token (only
    /// if the account still holds it), so a signed-out or handed-over phone stops
    /// getting its pushes. Waits at most `timeout`: the call runs in its own task and
    /// is left to finish (or fail) on its own, since the ID token and App Check
    /// fetches ignore cancellation.
    func unregisterPushToken(timeout: Duration = .seconds(2)) async {
        guard offlineUid == nil, auth.currentUser != nil, let token = Self.lastPushToken else { return }
        let call = Task { @MainActor in
            do {
                _ = try await self.callFunction("unregisterPushToken", data: ["token": token])
            } catch {
                #if DEBUG
                print("[Push] unregister failed: \(error.localizedDescription)")
                #endif
            }
        }
        await Self.waitAtMost(timeout) { await call.value }
    }

    /// Runs `work` and returns when it finishes or after `timeout`, whichever is first.
    /// Never waits for `work` past the timeout: it keeps running unattended.
    nonisolated static func waitAtMost(_ timeout: Duration, _ work: @escaping @Sendable () async -> Void) async {
        let gate = ResumeOnce()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            gate.set(continuation)
            Task {
                await work()
                gate.resume()
            }
            Task {
                try? await Task.sleep(for: timeout)
                gate.resume()
            }
        }
    }

    func cancelFriendRequest(toUid: String) async throws {
        _ = try await callFunction("cancelFriendRequest", data: ["toUid": toUid])
    }

    func removeFriend(friendUid: String) async throws {
        _ = try await callFunction("removeFriend", data: ["friendUid": friendUid])
    }

    func blockUser(targetUid: String) async throws {
        _ = try await callFunction("blockUser", data: ["targetUid": targetUid])
    }

    func unblockUser(targetUid: String) async throws {
        _ = try await callFunction("unblockUser", data: ["targetUid": targetUid])
    }

    func reportUser(targetUid: String, kind: String) async throws {
        _ = try await callFunction("reportUser", data: ["targetUid": targetUid, "kind": kind])
    }

    /// Reports one comment on a night; the server stores a copy of its text.
    func reportComment(_ key: NightKey, commentId: String, authorUid: String) async throws {
        _ = try await callFunction("reportUser", data: key.threadData([
            "targetUid": authorUid, "kind": "comment", "commentId": commentId
        ]))
    }

    /// `jpegBase64` is a base64 String, or NSNull to remove the photo.
    func setAvatar(jpegBase64: Any) async throws {
        _ = try await callFunction("setAvatar", data: ["jpegBase64": jpegBase64])
    }
}

// MARK: - Night thread callables

private extension NightKey {
    /// Callable payload for this thread: owner and startedAt, plus `photoId` only
    /// when the thread is one photo's.
    nonisolated func threadData(_ extra: [String: Any]) -> [String: Any] {
        var data: [String: Any] = ["owner": owner, "startedAt": startedAt]
        if let photoId { data["photoId"] = photoId }
        for (k, v) in extra { data[k] = v }
        return data
    }
}

extension FirebaseManager {
    /// nil removes my reaction. Returns my reaction as the server now has it.
    @discardableResult
    func reactToNight(_ key: NightKey, reaction: Reaction?) async throws -> Reaction? {
        let emoji: Any
        if let reaction { emoji = reaction.rawValue } else { emoji = NSNull() }
        let r = try await callFunction("reactToNight", data: key.threadData(["emoji": emoji]))
        return (r["emoji"] as? String).flatMap { Reaction(rawValue: $0) }
    }

    /// The returned comment is mine; the server does not echo uid or username,
    /// so uid is filled in here and username is left empty for the caller.
    func addComment(_ key: NightKey, text: String) async throws -> ThreadComment {
        let r = try await callFunction("addComment", data: key.threadData(["text": text]))
        guard let comment = ThreadComment.parse(r, uid: currentUserId() ?? "") else {
            throw NSError(domain: "FirebaseManager", code: 500,
                          userInfo: [NSLocalizedDescriptionKey: "Please try again."])
        }
        return comment
    }

    func deleteComment(_ key: NightKey, id: String) async throws {
        _ = try await callFunction("deleteComment", data: key.threadData(["commentId": id]))
    }

    /// Reactions and comments, oldest first, block-filtered by the server.
    func nightThread(_ key: NightKey) async throws
        -> (reactions: [(uid: String, username: String, reaction: Reaction)], comments: [ThreadComment]) {
        let r = try await callFunction("getNightThread", data: key.threadData([:]))
        let reactions = (r["reactions"] as? [[String: Any]] ?? []).compactMap {
            row -> (uid: String, username: String, reaction: Reaction)? in
            guard let uid = row["uid"] as? String,
                  let username = row["username"] as? String,
                  let reaction = (row["emoji"] as? String).flatMap({ Reaction(rawValue: $0) })
            else { return nil }
            return (uid: uid, username: username, reaction: reaction)
        }
        let comments = (r["comments"] as? [[String: Any]] ?? []).compactMap { ThreadComment.parse($0) }
        return (reactions: reactions, comments: comments)
    }
}

// MARK: - Night photo callables

extension FirebaseManager {
    /// Posts one photo to my shared night. Idempotent by `photoId`: a retry with the same
    /// id returns the post already stored. nil when the call succeeded but its answer
    /// couldn't be read: the post is stored, so this must not throw (a throw would send
    /// the photo again and again).
    func postNightPhoto(_ payload: PostPayload) async throws -> PhotoPost? {
        let r = try await callFunction("postNightPhoto", data: payload.callableData)
        return PhotoPost.parse(r, id: payload.photoId, owner: currentUserId() ?? "", startedAt: payload.startedAt)
    }

    /// Wakes `postNightPhoto` (a cold instance took about 4 s to answer a post), at most
    /// once a minute. Fire and forget: every answer and error is ignored. A server that
    /// doesn't know `warm` refuses the call, which still starts the instance.
    func warmPostNightPhoto(now: Date = Date()) {
        guard offlineUid == nil, PostWarmUp.isDue(last: lastPostWarmUp, now: now), isSignedIn else { return }
        lastPostWarmUp = now
        Task { _ = try? await self.callFunction("postNightPhoto", data: ["warm": true]) }
    }

    /// One of my posts as stored, straight from the server (never the cache), or nil while
    /// it isn't there. The owner may always read their own photos.
    func storedNightPhoto(startedAt: Int64, photoId: String) async throws -> PhotoPost? {
        guard let uid = currentUserId() else { return nil }
        let snapshot = try await db.collection("night_photos").document(uid)
            .collection("nights").document(String(startedAt))
            .collection("photos").document(photoId)
            .getDocument(source: .server)
        guard let data = snapshot.data() else { return nil }
        return PhotoPost.parse(FirestoreValues.decoded(data), id: photoId, owner: uid, startedAt: startedAt)
    }

    /// Deletes one of my posts. Deleting one that is already gone is fine.
    func deleteNightPhoto(startedAt: Int64, photoId: String) async throws {
        _ = try await callFunction("deleteNightPhoto", data: ["startedAt": startedAt, "photoId": photoId])
    }

    /// Reports a friend's photo; the server keeps a copy for review.
    func reportPost(_ post: PhotoPost) async throws {
        _ = try await callFunction("reportUser", data: [
            "targetUid": post.owner, "kind": "post", "startedAt": post.startedAt, "photoId": post.id
        ])
    }
}

/// Resumes a continuation exactly once, from whichever caller gets there first.
/// `resume()` before `set` is remembered and resumes as soon as it is set.
nonisolated final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var done = false

    func set(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if done {
            lock.unlock()
            continuation.resume()
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func resume() {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume()
    }
}
