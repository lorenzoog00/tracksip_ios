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
    // What `AppContainer` builds the friends, the feed, threads, profiles and Crashlytics on.
    var monitoring: any Monitoring
    var friends: any FriendsService
    var social: any SocialService
    var activity: any ActivityService
    var threads: any ThreadService
    var photos: any PhotoService
    var profileReads: FriendProfileReads

    /// The app's own: its Documents folder, Firebase, ActivityKit and the notification center.
    static func live() -> AppServices {
        let firebase = FirebaseManager.shared
        return AppServices(
            storage: .shared, auth: FirebaseAuthService(), reports: FirebaseReportsService(),
            liveNight: SystemLiveNight(), friendsPublishing: FirebaseFriendsPublishing(), cloud: FirebaseCloudSync(),
            coach: firebase, coachReminders: SystemCoachReminders(), drinkLookup: firebase,
            monitoring: FirebaseMonitoring(analytics: MonitoringSwitch.analytics), friends: FirebaseFriendsService(),
            social: FirebaseSocialService(), activity: FirebaseActivityService(), threads: FirebaseThreadService(),
            photos: FirebasePhotoService(), profileReads: FriendProfileReads(
                publicProfile: { try await FirebaseManager.shared.fetchPublicProfile(uid: $0) },
                stats: { try await FirebaseManager.shared.fetchProfileStats(uid: $0) }))
    }

    /// `live()`, or the demo's world (`Demo/`) when a debug build is launched with `-TracksipDemo YES`.
    static func launch() -> AppServices {
        #if DEBUG
        if let demo = DemoWorld.services() { return demo }
        #endif
        return live()
    }
}
