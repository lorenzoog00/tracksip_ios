import Foundation
import SipTrackActivityKit
import UserNotifications

/// What the Live Activity shows for the running night, sent on every tick and after every log.
struct LockScreenNight {
    let bac: Double
    let drinkCount: Int
    let stage: IntoxicationStage
    let elapsedMinutes: Int
    let safeToDriveAt: Date?
    let soberAt: Date?
    let startedAt: Date
    /// Glasses of water minus drinks.
    let hydrationBalance: Int
    let currentDrink: (name: String, symbol: String, startedAt: Date, minutes: Int)?
    let quickDrinks: [SipTrackActivityAttributes.QuickDrink]
    let photoNudgeUntil: Date?
    /// The projected curve for the push server; nil when it has not changed since the last update.
    let pushSamples: [[String: Any]]?
}

/// Everything the running night reaches outside the app's memory: the clock, the lock screen,
/// the reminders, the ceiling haptic and its latch, and the server. `SystemLiveNight` is the
/// phone's; a test hands in its own and moves the clock itself.
@MainActor
protocol LiveNightSystem: AnyObject {
    var now: Date { get }
    /// Waits between two ticks. Returns early, without throwing, when the task is cancelled.
    func pause(for duration: Duration) async
    func playCeilingCrossed()
    /// The nights whose ceiling haptic has played. On the phone only: never synced.
    var ceilingCrossedEventIds: Set<String> { get set }

    func startLiveActivity(eventName: String, eventId: String, quickDrinks: [SipTrackActivityAttributes.QuickDrink])
    func updateLiveActivity(_ night: LockScreenNight)
    func endLiveActivity()

    func scheduleWaterReminder(eventId: String, intervalMinutes: Int?, lastWaterEntryId: String?)
    func cancelWaterReminder()

    /// Queues "Still out?" in `delay`, taking down one already delivered.
    func askStillOut(eventId: String, after delay: TimeInterval)
    /// Takes "Still out?" off the phone, queued or delivered.
    func withdrawStillOut()
    /// When "I'm still out" was last answered for the night.
    func stillOutAnswer(eventId: String) -> Date?
    func recordStillOutAnswer(eventId: String, at date: Date)
    /// Tells the server when the night was last active, so it can end a quiet night itself.
    func touchNight(_ eventId: String, lastActivity: Date)
}

/// The phone's own: the system clock, ActivityKit, the notification center, the haptic engine,
/// the app's files and Firebase.
final class SystemLiveNight: LiveNightSystem {
    var now: Date { Date() }

    func pause(for duration: Duration) async {
        // A cancelled sleep throws: the tick reads that as "stop", not as an error.
        try? await Task.sleep(for: duration)
    }

    func playCeilingCrossed() { Haptics.shared.play(.ceilingCrossed) }

    var ceilingCrossedEventIds: Set<String> {
        get { DataStore.shared.loadCeilingCrossedEventIds() }
        set { DataStore.shared.saveCeilingCrossedEventIds(newValue) }
    }

    func startLiveActivity(eventName: String, eventId: String, quickDrinks: [SipTrackActivityAttributes.QuickDrink]) {
        LiveActivityManager.shared.start(eventName: eventName, eventId: eventId, quickDrinks: quickDrinks)
    }

    func updateLiveActivity(_ night: LockScreenNight) {
        LiveActivityManager.shared.update(
            bac: night.bac, drinkCount: night.drinkCount, stageName: night.stage.name,
            stageColorHex: night.stage.colorHex, elapsedMinutes: night.elapsedMinutes,
            safeToDriveAt: night.safeToDriveAt, soberAt: night.soberAt, startedAt: night.startedAt,
            hydrationBalance: night.hydrationBalance, currentDrink: night.currentDrink,
            quickDrinks: night.quickDrinks, photoNudgeUntil: night.photoNudgeUntil, pushSamples: night.pushSamples
        )
    }

    func endLiveActivity() { LiveActivityManager.shared.end() }

    func scheduleWaterReminder(eventId: String, intervalMinutes: Int?, lastWaterEntryId: String?) {
        WaterReminderManager.shared.schedule(eventId: eventId, intervalMinutes: intervalMinutes,
                                             lastWaterEntryId: lastWaterEntryId)
    }

    func cancelWaterReminder() { WaterReminderManager.shared.cancel() }

    func askStillOut(eventId: String, after delay: TimeInterval) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [IdleNight.notificationId])
        center.add(IdleNight.notificationRequest(eventId: eventId, delay: delay))
    }

    func withdrawStillOut() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [IdleNight.notificationId])
        center.removeDeliveredNotifications(withIdentifiers: [IdleNight.notificationId])
    }

    func stillOutAnswer(eventId: String) -> Date? { IdleNight.answered(eventId: eventId) }

    func recordStillOutAnswer(eventId: String, at date: Date) { IdleNight.recordAnswer(eventId: eventId, at: date) }

    func touchNight(_ eventId: String, lastActivity: Date) {
        Task {
            do {
                try await FirebaseManager.shared.touchNight(eventId, lastActivity: lastActivity)
            } catch {
                // Ignored on purpose (`FirebaseManager.touchNight`): it is a write of its own,
                // which a server whose rules predate `active_at` refuses, and the next log
                // sends a newer time anyway.
            }
        }
    }
}
