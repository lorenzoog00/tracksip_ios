import Foundation
import Observation

/// The numbers on Notifications: drinks per hour, calories per night and the water
/// reminders' interval. Each shows at once and saves a moment after the last change, so
/// holding a stepper or dragging the slider doesn't send a save for every step.
@MainActor
@Observable
final class NotificationNumbers {
    enum Number: Hashable { case drinksPerHour, caloriesPerNight, waterInterval }

    private(set) var drinksPerHour = 2
    private(set) var caloriesPerNight = 800
    private(set) var waterInterval = 25

    /// The numbers moved since the last save. Only those are written, so this page's copy of
    /// the others (older, if they were changed on the other tab) is never written back.
    @ObservationIgnored private var moved: Set<Number> = []
    /// The save, waiting for the numbers to settle.
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private weak var profileStore: ProfileStore?
    private let settle: Duration

    init(settle: Duration = .milliseconds(600)) {
        self.settle = settle
    }

    /// Reads the saved numbers. The interval shows 25 minutes while reminders are off.
    func load(from profileStore: ProfileStore) {
        self.profileStore = profileStore
        let p = profileStore.userProfile
        drinksPerHour = p.notifications.drinksPerHour
        caloriesPerNight = p.notifications.caloriesPerNight
        waterInterval = min(p.waterReminderIntervalMinutes ?? 25, 60)
    }

    /// Shows a number saved elsewhere, unless this page has its own change waiting. Push
    /// reminders off leave the slider where it was, for turning them back on.
    func reload() {
        guard pending == nil, let p = profileStore?.userProfile else { return }
        drinksPerHour = p.notifications.drinksPerHour
        caloriesPerNight = p.notifications.caloriesPerNight
        if let minutes = p.waterReminderIntervalMinutes {
            waterInterval = min(minutes, 60)
        }
    }

    func set(_ number: Number, to value: Int) {
        switch number {
        case .drinksPerHour: drinksPerHour = value
        case .caloriesPerNight: caloriesPerNight = value
        case .waterInterval: waterInterval = value
        }
        moved.insert(number)
        pending?.cancel()
        pending = Task { [weak self, settle] in
            try? await Task.sleep(for: settle)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Leaving the page saves a change still waiting.
    func flush() {
        guard let pending else { return }
        pending.cancel()
        save()
    }

    private func save() {
        pending = nil
        let moved = self.moved
        self.moved = []
        guard let profileStore else { return }
        let p = profileStore.userProfile
        let drinks = drinksPerHour
        let calories = caloriesPerNight
        let interval = waterInterval
        let savesDrinks = moved.contains(.drinksPerHour) && p.notifications.drinksPerHour != drinks
        let savesCalories = moved.contains(.caloriesPerNight) && p.notifications.caloriesPerNight != calories
        // The interval is only kept while push reminders are on.
        let savesInterval = moved.contains(.waterInterval)
            && p.waterReminderIntervalMinutes != nil && p.waterReminderIntervalMinutes != interval
        guard savesDrinks || savesCalories || savesInterval else { return }
        profileStore.updateSetting { profile in
            if savesDrinks { profile.notifications.drinksPerHour = drinks }
            if savesCalories { profile.notifications.caloriesPerNight = calories }
            if savesInterval { profile.waterReminderIntervalMinutes = interval }
        }
    }
}
