import Foundation
import Testing
@testable import siptrack

/// What the app may send about itself (docs/monitoring.md): the events and their names, the
/// guard that keeps a forbidden parameter out, errors stripped to domain and code, the
/// Crashlytics keys, and analytics off until the owner turns it on.
struct MonitoringTests {
    /// One of every event. `coverage` below stops compiling when a case is added, so a new
    /// event cannot skip the checks on its parameters.
    static let everyEvent: [MonitoringEvent] = [
        .nightStarted,
        .drinkLogged,
        .photoUploadStarted,
        .photoUploadOK,
        .photoUploadFailed(step: "call", code: "INTERNAL"),
        .smsCodeRequested,
        .smsCodeSent,
        .smsVerified,
        .smsFailed(step: "send", code: "FIRAuthErrorDomain:17010"),
        .friendRequestSent,
        .friendRequestAccepted,
        .reportRequested(kind: "weekly"),
        .backendCallFailed(function: "claimUsername", code: "INTERNAL", status: 500),
    ]

    /// Never called: it fails to compile when an event is added without being listed here
    /// and in `everyEvent`.
    private func coverage(_ event: MonitoringEvent) {
        switch event {
        case .nightStarted, .drinkLogged, .photoUploadStarted, .photoUploadOK, .photoUploadFailed,
             .smsCodeRequested, .smsCodeSent, .smsVerified, .smsFailed, .friendRequestSent,
             .friendRequestAccepted, .reportRequested, .backendCallFailed:
            break
        }
    }

    // MARK: - Events

    @Test func eventNames() {
        #expect(Self.everyEvent.map(\.name) == [
            "night_started", "drink_logged", "photo_upload_started", "photo_upload_ok",
            "photo_upload_failed", "sms_code_requested", "sms_code_sent", "sms_verified",
            "sms_failed", "friend_request_sent", "friend_request_accepted", "report_requested",
            "backend_call_failed",
        ])
    }

    @Test func parametersCarryOnlyStepsAndCodes() {
        #expect(MonitoringEvent.drinkLogged.parameters.isEmpty)
        #expect(MonitoringEvent.smsFailed(step: "send", code: "x:1").parameters as? [String: String]
            == ["step": "send", "code": "x:1"])
        let failed = MonitoringEvent.backendCallFailed(function: "requestReport", code: "INTERNAL", status: 500)
        #expect(failed.parameters["function"] as? String == "requestReport")
        #expect(failed.parameters["status"] as? Int == 500)
    }

    /// The test that keeps BAC, drinks, amounts, phones, names and people's words out of
    /// Analytics: every parameter of every event is on the allowed list, and no key names
    /// anything forbidden.
    @Test func noEventParameterCarriesAForbiddenKey() {
        for event in Self.everyEvent {
            for key in event.parameters.keys {
                #expect(MonitoringPrivacy.allowedParameterKeys.contains(key), "\(event.name) sends \(key)")
                #expect(!MonitoringPrivacy.isForbidden(key), "\(event.name) sends \(key)")
            }
        }
    }

    @Test func theAllowedKeysAreNotForbidden() {
        for key in MonitoringPrivacy.allowedParameterKeys {
            #expect(!MonitoringPrivacy.isForbidden(key), "\(key)")
        }
    }

    @Test func forbiddenKeysAreRecognizedInAnyCase() {
        for key in ["bac", "BAC_peak", "drink_type", "drinks", "amount", "quantity", "phone",
                    "phoneNumber", "name", "display_name", "username", "email", "text", "message",
                    "comment", "caption", "query"] {
            #expect(MonitoringPrivacy.isForbidden(key), "\(key)")
        }
    }

    /// Whatever an event says, only allowed keys leave the phone.
    @Test func sendingDropsAnyKeyNotAllowed() {
        let sent = MonitoringPrivacy.sendable(["code": "x:1", "bac": 0.08, "phone": "+5215512345678"])
        #expect(sent.keys.sorted() == ["code"])
    }

    // MARK: - Errors

    @Test func anErrorCodeNeverCarriesTheMessage() {
        let error = NSError(domain: "FIRAuthErrorDomain", code: 17010,
                            userInfo: [NSLocalizedDescriptionKey: "+5215512345678"])
        #expect(MonitoringPrivacy.code(of: error) == "FIRAuthErrorDomain:17010")
    }

    @Test func aRecordedErrorKeepsDomainCodeAndPlaceOnly() {
        let error = NSError(domain: "FirebaseManager", code: 400, userInfo: [
            NSLocalizedDescriptionKey: "Someone typed: see you at Maria's",
            FirebaseManager.callableStatusKey: "INVALID_ARGUMENT",
            "phone": "+5215512345678",
        ])
        let sent = MonitoringPrivacy.scrubbed(error, where: "backend.postComment")
        #expect(sent.domain == "FirebaseManager")
        #expect(sent.code == 400)
        #expect(sent.userInfo["where"] as? String == "backend.postComment")
        #expect(sent.userInfo["callable_status"] as? String == "INVALID_ARGUMENT")
        #expect(sent.userInfo.keys.sorted() == ["callable_status", "where"])
    }

    @Test func theCallableStatusKeyIsTheOneTheBackendCallWrites() {
        #expect(MonitoringPrivacy.callableStatusKey == FirebaseManager.callableStatusKey)
    }

    // MARK: - Which backend failures are reported

    @Test func aFailedCallIsReportedButAWarmUpACancelOrBeingOfflineIsNot() {
        let failure = NSError(domain: "FirebaseManager", code: 500)
        #expect(FirebaseManager.shouldReportCallFailure(function: "claimUsername", data: [:], error: failure))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "postNightPhoto", data: ["warm": true], error: failure))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "claimUsername", data: [:], error: CancellationError()))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "claimUsername", data: [:], error: URLError(.cancelled)))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "claimUsername", data: [:], error: URLError(.notConnectedToInternet)))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "syncLiveActivity", data: [:], error: URLError(.timedOut)))
        #expect(FirebaseManager.shouldReportCallFailure(
            function: "claimUsername", data: [:], error: URLError(.timedOut)))
    }

    @Test func theCallFailureEventCarriesTheCallableCodeAndTheStatus() {
        let error = NSError(domain: "FirebaseManager", code: 403,
                            userInfo: [FirebaseManager.callableStatusKey: "PERMISSION_DENIED",
                                       NSLocalizedDescriptionKey: "not yours"])
        #expect(FirebaseManager.callFailedEvent(function: "getNight", error: error)
            == .backendCallFailed(function: "getNight", code: "PERMISSION_DENIED", status: 403))
        let offline = URLError(.timedOut)
        #expect(FirebaseManager.callFailedEvent(function: "getNight", error: offline)
            == .backendCallFailed(function: "getNight", code: "NSURLErrorDomain:-1001", status: 0))
    }

    // MARK: - Crashlytics keys

    @Test func theCrashlyticsKeysAreTabNightAndVersionOnly() {
        #expect(MonitoringContext.tab(.home).key == "tab")
        #expect(MonitoringContext.tab(.home).value == "nights")
        #expect(MonitoringContext.tab(.social).value == "social")
        #expect(MonitoringContext.nightActive(true).key == "night_active")
        #expect(MonitoringContext.nightActive(false).value == "no")
        #expect(MonitoringContext.nightActive(true).value == "yes")
        #expect(MonitoringContext.appVersion("1.0.31 (42)").key == "app_version")
        for key in ["tab", "night_active", "app_version"] {
            #expect(!MonitoringPrivacy.isForbidden(key), "\(key)")
        }
    }

    // MARK: - Breadcrumbs

    @Test func aBreadcrumbKeepsOnlyTheEndOfAnId() {
        #expect(Breadcrumb.short("AbCdEfGhIjKlMnOpQrSt") == "OpQrSt")
    }

    @Test func aBreadcrumbLineIsTheStepThenItsDetails() {
        #expect(Breadcrumb.line("upload", "photo=abc123 attempt=2") == "upload photo=abc123 attempt=2")
        #expect(Breadcrumb.line("active", "") == "active")
    }

    @Test func aStepWithDetailsReachesTheMonitorAsOneLine() {
        let monitor = RecordingMonitoring()
        monitor.step("upload", "photo=abc123")
        monitor.step("active")
        #expect(monitor.steps == ["upload photo=abc123", "active"])
    }

    // MARK: - The analytics switch

    /// Off until the owner has turned on Google Analytics in Firebase and updated the App
    /// Store labels and the policy (docs/monitoring.md).
    @Test func analyticsShipsOff() {
        #expect(MonitoringSwitch.analytics == false)
        #expect(Bundle.main.object(forInfoDictionaryKey: "FirebaseAnalyticsCollectionEnabled") as? Bool == false)
    }

    /// Wherever Firebase was never configured the real monitor must do nothing rather than
    /// crash. No `error` here: where the host app did configure it, that would be a real
    /// non-fatal.
    @Test func theRealMonitorIsSafeToCallAnywhere() {
        let monitor = FirebaseMonitoring(analytics: false)
        monitor.event(.nightStarted)
        monitor.step("test")
        monitor.set(.nightActive(false))
        monitor.setUser(nil)
    }
}
