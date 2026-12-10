import Foundation
import Testing
@testable import siptrack

struct TelemetryTests {
    @Test func eventNames() {
        let events: [(TelemetryEvent, String)] = [
            (.nightStarted, "night_started"),
            (.drinkLogged, "drink_logged"),
            (.photoUploadStarted, "photo_upload_started"),
            (.photoUploadOK, "photo_upload_ok"),
            (.photoUploadFailed(step: "call", code: "x:1"), "photo_upload_failed"),
            (.smsCodeRequested, "sms_code_requested"),
            (.smsCodeSent, "sms_code_sent"),
            (.smsVerified, "sms_verified"),
            (.smsFailed(step: "send", code: "x:1"), "sms_failed"),
            (.friendRequestSent, "friend_request_sent"),
            (.friendRequestAccepted, "friend_request_accepted"),
            (.reportRequested(kind: "weekly"), "report_requested"),
            (.backendCallFailed(function: "claimUsername", code: "INTERNAL", status: 500), "backend_call_failed"),
        ]
        for (event, name) in events {
            #expect(event.name == name)
        }
    }

    @Test func parametersCarryOnlyStepsAndCodes() {
        #expect(TelemetryEvent.drinkLogged.parameters.isEmpty)
        #expect(TelemetryEvent.smsFailed(step: "send", code: "x:1").parameters as? [String: String]
            == ["step": "send", "code": "x:1"])
    }

    @Test func anErrorCodeNeverCarriesTheMessage() {
        let error = NSError(domain: "FIRAuthErrorDomain", code: 17010,
                            userInfo: [NSLocalizedDescriptionKey: "+5215512345678"])
        #expect(Telemetry.code(of: error) == "FIRAuthErrorDomain:17010")
    }

    @Test func loggingWithoutFirebaseDoesNothing() {
        Telemetry.log(.nightStarted)
        Telemetry.setUser(nil)
    }

    @Test func aFailedCallIsReportedButAWarmUpOrACancelIsNot() {
        let failure = NSError(domain: "FirebaseManager", code: 500)
        #expect(FirebaseManager.shouldReportCallFailure(function: "claimUsername", data: [:], error: failure))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "postNightPhoto", data: ["warm": true], error: failure))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "claimUsername", data: [:], error: CancellationError()))
        #expect(!FirebaseManager.shouldReportCallFailure(
            function: "claimUsername", data: [:], error: URLError(.cancelled)))
    }
}
