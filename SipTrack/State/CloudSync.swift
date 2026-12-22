import Foundation

/// The account's copy of this phone's data: the push every store sends its changes through,
/// the merge of a pull into the stores, "Retry" after "Sync failed", and the quiet pull on
/// each foreground. Built by `AppLifecycle`.
@MainActor
final class CloudSync {
    /// Sends a change to the account; a failure lights "Sync failed".
    let push: NightOperations.Push

    private let service: any CloudSyncService
    private let nightStore: NightStore
    private let catalog: DrinkCatalogStore
    private let challenges: ChallengesStore
    private let profile: ProfileStore
    private let session: SessionStore
    private let coach: CoachStore
    private let liveNight: LiveNightController
    private let sharedNight: SharedNightSync
    private let profileStats: ProfileStatsPublisher
    private let nightOps: NightOperations
    /// False while the phone's files are unread (`AppLifecycle.localDataReady`).
    private let isReady: () -> Bool
    /// The "Retry" under way, if any.
    private var retry: Task<Void, Never>?

    init(service: any CloudSyncService, nights: NightStore, catalog: DrinkCatalogStore, challenges: ChallengesStore,
         profile: ProfileStore, session: SessionStore, coach: CoachStore, liveNight: LiveNightController,
         sharedNight: SharedNightSync, profileStats: ProfileStatsPublisher, nightOps: NightOperations,
         isReady: @escaping () -> Bool) {
        self.service = service
        push = Self.push(service) { [session] in session.syncFailed = true }
        nightStore = nights
        self.catalog = catalog
        self.challenges = challenges
        self.profile = profile
        self.session = session
        self.coach = coach
        self.liveNight = liveNight
        self.sharedNight = sharedNight
        self.profileStats = profileStats
        self.nightOps = nightOps
        self.isReady = isReady
        catalog.onSave = { [weak self] type in self?.send { try await $0.pushDrinkType(type) } }
        catalog.onDelete = { [weak self] id in self?.send { try await $0.deleteDrinkType(id) } }
        challenges.onAdd = { [weak self] goal in self?.send { try await $0.pushChallenge(goal) } }
        challenges.onDelete = { [weak self] id in self?.send { try await $0.deleteChallenge(id) } }
    }

    /// The push every store uses: a change that still fails after the retries lights "Sync failed".
    /// The changes go out one at a time, in the order they were made, so a delete and its
    /// undo, or two quick edits of one night, reach the account as they happened.
    static func push(_ service: any CloudSyncService, failed: @escaping @MainActor () -> Void) -> NightOperations.Push {
        let queue = CloudWriteQueue()
        return { operation in
            queue.enqueue {
                let ok = await service.attempt(operation)
                if !ok { failed() }
            }
        }
    }

    /// One write to the account through `push`.
    func send(_ write: @escaping (any CloudSyncService) async throws -> Void) {
        push { [service] in try await write(service) }
    }

    /// Called on every foreground once the phone's files are read. A suspended device may have
    /// missed incognito being turned on elsewhere, so shared-night writes are held again until
    /// a fresh pull succeeds (deletes still go out).
    func refreshOnForeground() {
        guard session.currentUserId != nil else { return }
        sharedNight.hasAppliedCloudData = false
        profileStats.foregrounded()
        session.refreshQuietly()
    }

    /// "Retry": pulls the account, then sends everything on this phone again. A tap while it
    /// runs starts nothing more.
    func retrySync() {
        guard retry == nil else { return }
        session.syncFailed = false
        sharedNight.resend()
        retry = Task {
            defer { retry = nil }
            apply(await service.pullUserData())
            var failed = false
            let fb = service
            for event in nightStore.events {
                if await !resend(.night(event.id), { try await fb.pushEvent(event) }) { failed = true }
            }
            for entry in nightStore.entries {
                if await !resend(.drink(entry.id), { try await fb.pushEntry(entry) }) { failed = true }
            }
            for key in nightStore.unsentDeletes {
                switch key {
                case .night(let id): if await !resend(key, deleting: true, { try await fb.deleteEvent(id) }) { failed = true }
                case .drink(let id): if await !resend(key, deleting: true, { try await fb.deleteEntry(id) }) { failed = true }
                }
            }
            for dt in catalog.customDrinkTypes { if await !fb.attempt({ try await fb.pushDrinkType(dt) }) { failed = true } }
            for ch in challenges.challenges { if await !fb.attempt({ try await fb.pushChallenge(ch) }) { failed = true } }
            let current = profile.userProfile
            if await !fb.attempt({ try await fb.pushProfile(current, explicitShareStats: false) }) { failed = true }
            if failed { session.syncFailed = true }
        }
    }

    /// One write of "Retry", marked in the ledger like every other (`NightOperations.send`).
    private func resend(_ key: CloudLedger.Key, deleting: Bool = false,
                        _ write: @escaping () async throws -> Void) async -> Bool {
        let number = nightStore.beginCloudWrite(key)
        guard await service.attempt(write) else { return false }
        nightStore.finishCloudWrite(key, write: number, deleted: deleting)
        return true
    }

    // Called after sign-in: merges cloud data into local storage without wiping local records.
    // `full`: after sign-in or launch, the profile stats are published once the account's
    // nights are merged (the merge releases the hold).
    func apply(_ data: FirebaseManager.PulledData, full: Bool = false) {
        if full { profileStats.held = true }
        guard isReady() else { return }
        let nights = nightStore.mergeCloudEvents(data.events, allIds: data.eventIds)
        let drinks = nightStore.mergeCloudEntries(data.entries, allIds: data.entryIds)
        for id in nights.deletedElsewhere { nightOps.nightDeletedElsewhere(id) }
        for event in nights.needsSending { nightOps.send(event) }
        for entry in drinks.needsSending { nightOps.send(entry) }
        // Nights added, edited or deleted on another device change the stats too.
        if nights.changed || drinks.changed || !nights.deletedElsewhere.isEmpty { profileStats.held = true }
        let incognitoChanged = nights.incognitoChanged

        catalog.mergeCloud(data.drinkTypes)
        challenges.mergeCloud(data.challenges)

        let sharedStatsBefore = profile.userProfile.shareStatsWithFriends
        if let cloud = data.profile {
            profile.mergeAccountCopy(cloud)
        } else if data.profileMissing {
            // Only when the server says the account has no profile yet. A read that
            // failed (offline right after a restart, say) proves nothing, and pushing
            // then would merge this phone's values over the account's real ones.
            send { [profile] in try await $0.pushProfile(profile.userProfile, explicitShareStats: false) }
        }
        // The switch changed on another phone: the doc follows it here too, once the
        // publish below runs.
        if profile.userProfile.shareStatsWithFriends != sharedStatsBefore { profileStats.held = true }

        coach.mergeCloud(data.coachReports)
        liveNight.refreshWaterReminder()
        // Releases any shared-night write held back until now, and deletes the shared
        // night if the merge just made it incognito. A failed or cache-only pull keeps writes
        // held (deletes still go out); refreshOnForeground/retrySync try again.
        if data.succeeded { sharedNight.hasAppliedCloudData = true }
        sharedNight.sync()
        if data.succeeded, let end = liveNight.idleEnd(cloudEvents: data.events, idleEndedIds: data.idleEndedIds) {
            nightOps.endEvent(end.eventId, at: end.at, how: end.how)
        }
        // A night another phone just made incognito comes out of the stats too.
        if incognitoChanged { profileStats.held = true }
        // A stats publish held for this merge (sign-in, launch, a stale foreground, or a
        // night ended before it) goes now. A failed pull keeps it held.
        if profileStats.held { profileStats.publish() }
    }
}

/// Runs the account writes one after another, each after the one before it has finished,
/// retries included.
@MainActor
final class CloudWriteQueue {
    private var last: Task<Void, Never>?

    func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = last
        last = Task {
            await previous?.value
            await work()
        }
    }

    /// Waits for every write enqueued so far. For tests.
    func drain() async {
        await last?.value
    }
}
