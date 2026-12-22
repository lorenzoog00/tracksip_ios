import Foundation

/// Everything outside the process that the app's stores reach: the phone's files, the
/// account, the server, the lock screen, notifications and friends. `live()` is the app's;
/// a test hands in its own folder and fakes (`TestApp` in the tests), so it never reads or
/// writes this simulator's files, the real account or its notifications.
@MainActor
struct AppServices {
    var storage: DataStore
    var auth: any AuthService
    var reports: any ReportsService
    var liveNight: any LiveNightSystem
    var friendsPublishing: any FriendsPublishing
    var cloud: any CloudSyncService
    var coach: any CoachService
    var coachReminders: any CoachReminders
    var drinkLookup: any DrinkLookupService

    /// The app's own: its Documents folder, Firebase, ActivityKit and the notification center.
    static func live() -> AppServices {
        AppServices(storage: .shared, auth: FirebaseAuthService(), reports: FirebaseReportsService(),
                    liveNight: SystemLiveNight(), friendsPublishing: FirebaseFriendsPublishing(),
                    cloud: FirebaseCloudSync(), coach: FirebaseManager.shared,
                    coachReminders: SystemCoachReminders(), drinkLookup: FirebaseManager.shared)
    }
}
