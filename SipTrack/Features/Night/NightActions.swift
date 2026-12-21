import Foundation
import Observation

/// What a night screen asks of the app beyond `NightStore`: starting, editing and deleting a
/// night also reach the cloud, the Watch, the Live Activity and what friends see, which the
/// store alone does not. `AppContainer` builds the real one; a test or a picture of a page
/// passes `inert`.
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
