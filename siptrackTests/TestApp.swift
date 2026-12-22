import Foundation
@testable import siptrack

/// The app's stores for a test: over a folder of its own and fakes for the account, the
/// server, the lock screen, notifications and friends. Nothing it does reaches this
/// simulator's files, the real account or its notifications, and nothing needs cleaning up.
@MainActor
struct TestApp {
    let state: AppLifecycle
    let storage: DataStore
    let auth: FakeAuthService
    let reports: FakeReportsService
    let liveNight: FakeLiveNightSystem
    let friends: FakeFriendsPublishing
    let cloud: FakeCloudSync
    let coach: FakeCoachService
    let coachReminders: FakeCoachReminders

    /// A new, empty folder under the simulator's temporary directory.
    static func folder() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("siptrack-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Optional parameters, not default values: a default value is built off the main actor.
    init(now: Date = Date(), storage: DataStore? = nil, cloud: FakeCloudSync? = nil,
         liveNight: FakeLiveNightSystem? = nil) {
        let storage = storage ?? DataStore(directory: Self.folder())
        self.storage = storage
        auth = FakeAuthService()
        reports = FakeReportsService()
        self.liveNight = liveNight ?? FakeLiveNightSystem(now: now)
        friends = FakeFriendsPublishing()
        let cloud = cloud ?? FakeCloudSync()
        self.cloud = cloud
        coach = FakeCoachService()
        coachReminders = FakeCoachReminders()
        state = AppLifecycle(services: AppServices(
            storage: storage, auth: auth, reports: reports, liveNight: self.liveNight,
            friendsPublishing: friends, cloud: cloud, coach: coach, coachReminders: coachReminders,
            drinkLookup: FakeDrinkLookup(), monitoring: SilentMonitoring(), friends: FakeFriendsService(),
            social: FakeSocialService(), activity: FakeActivityService(), threads: FakeThreadService(),
            photos: FakePhotoService(), profileReads: FriendProfileReads(publicProfile: { _ in nil }, stats: { _ in nil })))
    }
}
