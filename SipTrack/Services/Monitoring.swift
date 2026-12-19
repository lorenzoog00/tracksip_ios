import FirebaseAnalytics
import FirebaseCore
import FirebaseCrashlytics
import Foundation
import os

/// What the app tells the people who run it about itself: failures, what people do, and the
/// steps leading up to a crash. Built once by `AppContainer`; a fake records it in tests.
///
/// Nothing sent ever carries BAC, drinks, amounts, a phone, a name, a username, someone's
/// own words or a full error message (`MonitoringPrivacy`, docs/monitoring.md). Another
/// backend, Sentry say, is one more type that conforms, and one line in `AppContainer`.
nonisolated protocol Monitoring: AnyObject, Sendable {
    /// A failure worth fixing, as a non-fatal: its domain and code, and `place`, where it
    /// happened ("backend.requestReport", "sms.send", "photo.upload").
    func error(_ error: Error, where place: String)
    /// Something someone did, for Analytics. Dropped while `MonitoringSwitch.analytics` is off.
    func event(_ event: MonitoringEvent)
    /// A breadcrumb: kept with the next crash or non-fatal, and in the phone's log.
    func step(_ breadcrumb: String)
    /// One of the few keys kept with every crash.
    func set(_ context: MonitoringContext)
    /// The signed-in account's uid, nil once signed out.
    func setUser(_ uid: String?)
}

extension Monitoring {
    /// A breadcrumb as the step's name and what it found: `step("upload", "photo=ab12cd")`.
    nonisolated func step(_ name: String, _ details: String) {
        step(Breadcrumb.line(name, details))
    }
}

/// Analytics stays off until the owner has turned on Google Analytics in Firebase and
/// updated the App Store privacy labels and tracksip.online/policy. Then this is the one line
/// to change: on, the monitor turns collection on at launch, which overrides
/// `FirebaseAnalyticsCollectionEnabled` (false in Info.plist, so nothing is collected before).
/// Crashlytics is not behind it: it runs as it always has.
nonisolated enum MonitoringSwitch {
    static let analytics = false
}

// MARK: - Events

/// Every analytics event the app sends. Parameters are steps, codes, function names and
/// kinds only; `MonitoringTests` fails if one carries a forbidden key.
nonisolated enum MonitoringEvent: Equatable {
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

// MARK: - Crashlytics keys

/// The keys kept with every crash: the tab on screen, whether a night is running, and the
/// app's version. Nothing else is ever set.
nonisolated enum MonitoringContext: Equatable {
    case tab(AppTab)
    case nightActive(Bool)
    case appVersion(String)

    static let allKeys = ["tab", "night_active", "app_version"]

    var key: String {
        switch self {
        case .tab: return "tab"
        case .nightActive: return "night_active"
        case .appVersion: return "app_version"
        }
    }

    var value: String {
        switch self {
        case .tab(let tab):
            switch tab {
            case .home: return "nights"
            case .social: return "social"
            case .search: return "search"
            case .settings: return "settings"
            }
        case .nightActive(let active): return active ? "yes" : "no"
        case .appVersion(let version): return version
        }
    }
}

// MARK: - Privacy

/// What may leave the phone, in one place.
nonisolated enum MonitoringPrivacy {
    /// The only event parameters ever sent.
    static let allowedParameterKeys: Set<String> = ["step", "code", "function", "status", "kind"]
    /// A key naming any of these is never sent, whatever list it is added to.
    static let forbiddenWords = ["bac", "drink", "amount", "quantity", "volume", "phone", "name",
                                 "email", "text", "message", "comment", "caption", "query"]
    /// Where the backend call keeps the callable's own code ("INTERNAL", "NOT_FOUND"):
    /// `FirebaseManager.callableStatusKey`.
    static let callableStatusKey = "FirebaseCallableStatus"

    static func isForbidden(_ key: String) -> Bool {
        let key = key.lowercased()
        return forbiddenWords.contains { key.contains($0) }
    }

    /// The parameters an event may send: allowed keys only.
    static func sendable(_ parameters: [String: Any]) -> [String: Any] {
        parameters.filter { allowedParameterKeys.contains($0.key) && !isForbidden($0.key) }
    }

    /// Domain and number only: a message can carry a phone number or someone's words.
    static func code(of error: Error) -> String {
        let error = error as NSError
        return "\(error.domain):\(error.code)"
    }

    /// The error as it is recorded: its domain and code, where it happened, and the
    /// callable's code when the backend gave one. Never its message.
    static func scrubbed(_ error: Error, where place: String) -> NSError {
        let error = error as NSError
        var info: [String: Any] = ["where": place]
        if let status = error.userInfo[callableStatusKey] as? String { info["callable_status"] = status }
        return NSError(domain: error.domain, code: error.code, userInfo: info)
    }
}

/// How a step reads in a breadcrumb.
nonisolated enum Breadcrumb {
    /// The short form of an id or key: its last characters.
    static func short(_ id: String) -> String {
        String(id.suffix(6))
    }

    static func line(_ name: String, _ details: String) -> String {
        details.isEmpty ? name : "\(name) \(details)"
    }
}

// MARK: - Implementations

/// Monitoring over Crashlytics (errors, breadcrumbs, keys), Firebase Analytics (events, while
/// `analytics` is on) and the phone's log. Does nothing where Firebase was never configured.
nonisolated final class FirebaseMonitoring: Monitoring {
    private let analytics: Bool
    private let log = Logger(subsystem: "online.tracksip", category: "monitoring")

    init(analytics: Bool) {
        self.analytics = analytics
        guard FirebaseApp.app() != nil else { return }
        Analytics.setAnalyticsCollectionEnabled(analytics)
    }

    func error(_ error: Error, where place: String) {
        let sent = MonitoringPrivacy.scrubbed(error, where: place)
        log.error("\(place, privacy: .public) \(sent.domain, privacy: .public):\(sent.code, privacy: .public)")
        guard FirebaseApp.app() != nil else { return }
        Crashlytics.crashlytics().record(error: sent)
    }

    func event(_ event: MonitoringEvent) {
        guard analytics, FirebaseApp.app() != nil else { return }
        let parameters = MonitoringPrivacy.sendable(event.parameters)
        Analytics.logEvent(event.name, parameters: parameters.isEmpty ? nil : parameters)
    }

    func step(_ breadcrumb: String) {
        log.info("\(breadcrumb, privacy: .public)")
        guard FirebaseApp.app() != nil else { return }
        Crashlytics.crashlytics().log(breadcrumb)
    }

    func set(_ context: MonitoringContext) {
        guard FirebaseApp.app() != nil else { return }
        Crashlytics.crashlytics().setCustomValue(context.value, forKey: context.key)
    }

    func setUser(_ uid: String?) {
        guard FirebaseApp.app() != nil else { return }
        Crashlytics.crashlytics().setUserID(uid ?? "")
        if analytics { Analytics.setUserID(uid) }
    }

    /// The post trace an earlier build kept on the phone (off since 2026-12-02), now
    /// breadcrumbs: its folder goes.
    static func removeOldPostTrace() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PostTrace", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Monitoring that sends nothing: what a legacy object holds until `AppContainer` gives it
/// the real one, and what tests and previews get by default.
nonisolated final class SilentMonitoring: Monitoring {
    func error(_ error: Error, where place: String) {}
    func event(_ event: MonitoringEvent) {}
    func step(_ breadcrumb: String) {}
    func set(_ context: MonitoringContext) {}
    func setUser(_ uid: String?) {}
}
