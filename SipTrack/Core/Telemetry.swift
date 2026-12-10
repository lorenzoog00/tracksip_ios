import FirebaseAnalytics
import FirebaseCore
import Foundation

/// Every analytics event the app sends. Nothing about what or how much someone drank,
/// their BAC, their phone, their names or their own words ever goes in one (docs/analytics.md).
nonisolated enum TelemetryEvent: Equatable {
    case nightStarted, drinkLogged
    case photoUploadStarted, photoUploadOK
    case photoUploadFailed(step: String, code: String)
    case smsCodeRequested, smsCodeSent, smsVerified
    case smsFailed(step: String, code: String)
    case friendRequestSent, friendRequestAccepted
    case reportRequested(kind: String)
    case backendCallFailed(function: String, code: String, status: Int)

    var name: String {
        switch self {
        case .nightStarted: return "night_started"
        case .drinkLogged: return "drink_logged"
        case .photoUploadStarted: return "photo_upload_started"
        case .photoUploadOK: return "photo_upload_ok"
        case .photoUploadFailed: return "photo_upload_failed"
        case .smsCodeRequested: return "sms_code_requested"
        case .smsCodeSent: return "sms_code_sent"
        case .smsVerified: return "sms_verified"
        case .smsFailed: return "sms_failed"
        case .friendRequestSent: return "friend_request_sent"
        case .friendRequestAccepted: return "friend_request_accepted"
        case .reportRequested: return "report_requested"
        case .backendCallFailed: return "backend_call_failed"
        }
    }

    var parameters: [String: Any] {
        switch self {
        case let .photoUploadFailed(step, code), let .smsFailed(step, code):
            return ["step": step, "code": code]
        case let .reportRequested(kind):
            return ["kind": kind]
        case let .backendCallFailed(function, code, status):
            return ["function": function, "code": code, "status": status]
        default:
            return [:]
        }
    }
}

/// The only place that talks to Firebase Analytics. Does nothing where Firebase was never
/// configured, as in the test target.
nonisolated enum Telemetry {
    static func log(_ event: TelemetryEvent) {
        guard FirebaseApp.app() != nil else { return }
        let parameters = event.parameters
        Analytics.logEvent(event.name, parameters: parameters.isEmpty ? nil : parameters)
    }

    static func setUser(_ uid: String?) {
        guard FirebaseApp.app() != nil else { return }
        Analytics.setUserID(uid)
    }

    /// Domain and number only: a message can carry a phone number or someone's words.
    static func code(of error: Error) -> String {
        let error = error as NSError
        return "\(error.domain):\(error.code)"
    }
}
