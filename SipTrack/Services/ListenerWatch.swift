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

/// The listeners a store runs, by key. Setting one under a key stops the one it replaces,
/// and whatever still runs stops when the bag goes (with its store), so a store dropped
/// with its view never leaves a listener running.
nonisolated final class ListenerBag<Key: Hashable> {
    private var watches: [Key: ListenerWatch] = [:]

    var keys: [Key] { Array(watches.keys) }

    func contains(_ key: Key) -> Bool { watches[key] != nil }

    func set(_ watch: ListenerWatch, for key: Key) {
        watches[key]?.cancel()
        watches[key] = watch
    }

    func remove(_ key: Key) {
        watches[key]?.cancel()
        watches[key] = nil
    }

    func removeAll() {
        watches.values.forEach { $0.cancel() }
        watches = [:]
    }

    deinit {
        watches.values.forEach { $0.cancel() }
    }
}
