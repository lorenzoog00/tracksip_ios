import Foundation
import Observation
import UIKit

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
    @ObservationIgnored var showNotice: (Notice) -> Void = { _ in }
    @ObservationIgnored var showToast: (Toast) -> Void = { _ in }
    /// Logs a drink into a night, at a size (nil: its usual serving).
    @ObservationIgnored var addDrink: (_ eventId: String, DrinkType, ServingSizeOption?) -> Void = { _, _, _ in }
    /// A glass of water, of so many milliliters; nil is the person's usual glass.
    @ObservationIgnored var addWater: (_ eventId: String, _ volumeMl: Double?) -> Void = { _, _ in }
    @ObservationIgnored var addFood: (_ eventId: String, StomachState) -> Void = { _, _ in }
    @ObservationIgnored var updateDrink: (DrinkEntry) -> Void = { _ in }
    /// Takes back the drink or the glass of water the night screen's toast offers.
    @ObservationIgnored var undoDrink: () -> Void = {}
    @ObservationIgnored var undoWater: () -> Void = {}
    /// Ends the night; "Night over" (`NightOverHost`) plays over the screen as it does.
    @ObservationIgnored var endNight: (_ eventId: String) -> Void = { _ in }
    /// True while "Night over" plays.
    @ObservationIgnored var isNightEnding: () -> Bool = { false }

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

extension NightActions {
    /// "How many milliliters?", for a pour that isn't one of the drink's sizes.
    func askCustomVolume(for drink: DrinkType, log: @escaping (ServingSizeOption) -> Void) {
        showNotice(Notice(
            icon: "drop.fill",
            title: "How many milliliters?",
            message: "Enter 1–2,000 mL for \(drink.name).",
            field: NoticeField(placeholder: "Milliliters (mL)", isSecure: false, keyboardType: .decimalPad) {
                Self.customVolume(from: $0) != nil
            },
            actions: [
                NoticeAction("Log Drink") { input in
                    guard let volume = Self.customVolume(from: input) else { return }
                    log(ServingSizeOption(label: "Custom", volumeMl: volume))
                },
                NoticeAction("Cancel", kind: .quiet)
            ]
        ))
    }

    /// "Delete this night?", from the Nights list and the Summary: the night goes only when
    /// Delete is tapped, then `after` runs.
    func confirmDelete(_ eventId: String, after: @escaping () -> Void = {}) -> Notice {
        Notice(icon: "trash.fill", tone: .danger, title: "Delete this night?",
               message: "Every drink, water and snack logged that night goes with it. This can't be undone.",
               actions: [NoticeAction("Delete", kind: .destructive) { [delete] in
                   delete(eventId)
                   after()
               }, NoticeAction("Cancel", kind: .quiet)])
    }

    /// The milliliters typed, with a comma or a point, when they are 1 to 2,000.
    nonisolated static func customVolume(from input: String) -> Double? {
        let decimal = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let volume = Double(decimal), (1...2_000).contains(volume) else { return nil }
        return volume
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
