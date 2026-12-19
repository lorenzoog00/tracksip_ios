import Foundation
@testable import siptrack

/// A `Monitoring` that keeps everything it is told, so a test can read back what a store or
/// the photo queue reported. Errors are kept as `MonitoringPrivacy.scrubbed` would send them.
nonisolated final class RecordingMonitoring: Monitoring, @unchecked Sendable {
    struct RecordedError: Equatable {
        let domain: String
        let code: Int
        let place: String
    }

    private let lock = NSLock()
    private var _errors: [RecordedError] = []
    private var _events: [MonitoringEvent] = []
    private var _steps: [String] = []
    private var _contexts: [MonitoringContext] = []
    private var _users: [String?] = []

    var errors: [RecordedError] { locked { _errors } }
    var events: [MonitoringEvent] { locked { _events } }
    var steps: [String] { locked { _steps } }
    var contexts: [MonitoringContext] { locked { _contexts } }
    var users: [String?] { locked { _users } }

    func error(_ error: Error, where place: String) {
        let sent = MonitoringPrivacy.scrubbed(error, where: place)
        locked { _errors.append(RecordedError(domain: sent.domain, code: sent.code, place: place)) }
    }

    func event(_ event: MonitoringEvent) {
        locked { _events.append(event) }
    }

    func step(_ breadcrumb: String) {
        locked { _steps.append(breadcrumb) }
    }

    func set(_ context: MonitoringContext) {
        locked { _contexts.append(context) }
    }

    func setUser(_ uid: String?) {
        locked { _users.append(uid) }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
