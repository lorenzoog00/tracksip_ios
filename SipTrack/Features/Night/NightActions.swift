import Foundation
import Observation

/// What a night screen asks of the app beyond `NightStore`: starting, editing and deleting a
/// night, and each change to the live night, also reach the cloud, the Watch, the Live
/// Activity and what friends see, which the store alone does not; and the toasts over the
/// screen. `AppContainer` builds the real one; a test or a picture of a page passes `inert`.
@MainActor
@Observable
final class NightActions {
    /// Starts a night now and returns it.
    let start: (NightStart) -> NightEvent
    /// Deletes a night with everything logged on it, here and in the cloud.
    let delete: (String) -> Void
    /// Saves a night's note.
    let saveNotes: (_ eventId: String, _ notes: String) -> Void
    /// Sends everything again after a failed sync.
    let retrySync: () -> Void

    // The live night's changes. They do nothing until `AppContainer` sets them, as in a
    // picture of a page.

    /// Takes a log out of its night.
    @ObservationIgnored var deleteLog: (NightLogItem) -> Void = { _ in }
    /// Puts a removed log back as it was.
    @ObservationIgnored var restoreLog: (NightLogItem) -> Void = { _ in }
    @ObservationIgnored var showToast: (Toast) -> Void = { _ in }

    init(start: @escaping (NightStart) -> NightEvent, delete: @escaping (String) -> Void,
         saveNotes: @escaping (String, String) -> Void, retrySync: @escaping () -> Void) {
        self.start = start
        self.delete = delete
        self.saveNotes = saveNotes
        self.retrySync = retrySync
    }

    /// Does nothing, for drawing a page.
    static var inert: NightActions {
        NightActions(start: { NightEvent(id: "inert", startTime: .now, drivingMode: $0.drivingMode, createdAt: .now) },
                     delete: { _ in }, saveNotes: { _, _ in }, retrySync: {})
    }

    /// Takes one thing out of the night, with "Undo" on a toast for a few seconds: the night
    /// screen's swipe and "How am I going?" both remove through here.
    func remove(_ item: NightLogItem, drinkTypes: [DrinkType], playHaptic: (HapticPattern) -> Void) {
        let name = item.name(among: drinkTypes)
        deleteLog(item)
        playHaptic(.light)
        showToast(Toast(icon: "trash", tone: .danger, message: "\(name) removed",
                        action: ToastAction("Undo") { [restoreLog] in restoreLog(item) }))
    }
}

/// A new night as the New Night sheet sets it up.
struct NightStart: Equatable {
    var name: String?
    var drivingMode = false
    /// The drink-drive limit, on a driving night only.
    var bacLimit: Double?
    /// The ceiling the person chose for the night, nil for none.
    var targetBAC: Double?
    var stomachState: StomachState = .empty
    var incognito = false
}
