import Foundation

/// What a backend listener delivered: a value, or that the backend ended it (the night
/// expired, we were unfriended, or a denial was transient).
nonisolated enum ListenerUpdate<Value> {
    case value(Value)
    case ended
}

/// A listener a service started. `cancel()` stops it; a second call does nothing. Not tied
/// to the main actor, so a store's `deinit` can stop what it still holds.
nonisolated final class ListenerWatch {
    private var onCancel: (() -> Void)?

    init(_ onCancel: @escaping () -> Void = {}) {
        self.onCancel = onCancel
    }

    func cancel() {
        onCancel?()
        onCancel = nil
    }
}
